import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Cliente HTTP mínimo sobre `URLSession`: traduce los fallos a `DataError`.
public struct HttpClient: Sendable {
    private let session: URLSession
    private let userAgent = "ZazaMoving-iOS (+https://github.com/abeloris/ZazaMoving)"

    public static let defaultTimeout: TimeInterval = 30

    public init(session: URLSession = HttpClient.makeSession()) {
        self.session = session
    }

    public static func makeSession() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        #if !os(Linux)
        configuration.waitsForConnectivity = false
        #endif
        configuration.httpMaximumConnectionsPerHost = 6
        return URLSession(configuration: configuration)
    }

    /// Cuerpo como bytes. Un código HTTP ≥ 400 es `.serverRefused`.
    public func getBytes(
        _ urlString: String, accept: String = "application/json", timeout: TimeInterval = defaultTimeout
    ) async -> Outcome<Data> {
        guard let url = URL(string: urlString) else { return .failure(.malformedResponse("URL inválida")) }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: timeout)
        request.setValue(accept, forHTTPHeaderField: "Accept")
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        do {
            let (data, response) = try await session.data(for: request)
            if let http = response as? HTTPURLResponse, http.statusCode >= 400 {
                return .failure(.serverRefused(http.statusCode))
            }
            return .success(data)
        } catch let error as URLError {
            return .failure(Self.map(error))
        } catch is CancellationError {
            return .failure(.timeout)
        } catch {
            return .failure(.offline)
        }
    }

    /// Cuerpo como texto UTF-8. Un 200 sin cuerpo es `.emptyResponse`: es lo que hace el portal
    /// del Ayuntamiento cuando se le cae el origen de Bizi o del tranvía.
    public func getText(
        _ urlString: String, accept: String = "application/json", timeout: TimeInterval = defaultTimeout
    ) async -> Outcome<String> {
        switch await getBytes(urlString, accept: accept, timeout: timeout) {
        case .failure(let error):
            return .failure(error)
        case .success(let data):
            let text = String(decoding: data, as: UTF8.self)
            return text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? .failure(.emptyResponse) : .success(text)
        }
    }

    static func map(_ error: URLError) -> DataError {
        switch error.code {
        case .timedOut: return .timeout
        case .cancelled: return .timeout
        default: return .offline
        }
    }
}
