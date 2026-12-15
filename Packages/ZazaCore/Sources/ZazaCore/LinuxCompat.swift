// Sólo para compilar y probar el núcleo en Linux (swift-corelibs-foundation). En iOS no se usa.
#if os(Linux)
import Foundation
import FoundationNetworking

extension URLSession {
    func data(for request: URLRequest) async throws -> (Data, URLResponse) {
        try await withCheckedThrowingContinuation { continuation in
            let task = dataTask(with: request) { data, response, error in
                if let error {
                    continuation.resume(throwing: error)
                } else {
                    if let response {
                    continuation.resume(returning: (data ?? Data(), response))
                } else {
                    continuation.resume(throwing: URLError(.badServerResponse))
                }
                }
            }
            task.resume()
        }
    }
}
#endif
