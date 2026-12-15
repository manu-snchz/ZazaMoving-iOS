// Port a Swift de es.zazamoving.core.Outcome (ZazaMoving, GPL-3.0-or-later).
import Foundation

public enum NoLiveTimesReason: String, Sendable, Equatable {
    /// Avanza no da tiempos para el poste ahora mismo.
    case notPublished
    /// Bus de barrio rural: no hay tiempos en directo.
    case ruralBus
}

public enum DataError: Error, Equatable, Sendable {
    case offline
    case timeout
    /// El servidor respondió con un código HTTP de error.
    case serverRefused(Int)
    /// El portal respondió, pero no pudo hablar con su propio origen (Avanza).
    case upstreamUnavailable(String)
    /// La respuesta no tiene la forma esperada. El detalle es para depurar.
    case malformedResponse(String)
    case localStorageFailure(String)
    /// El servidor contestó 200 pero sin cuerpo.
    case emptyResponse
    /// La parada existe pero su fuente no publica tiempos.
    case noLiveTimes(NoLiveTimesReason)

    /// Fallo rápido y pasajero que merece repetir la petición al momento.
    public var isTransient: Bool {
        switch self {
        case .offline, .emptyResponse: return true
        case .serverRefused(let code): return code >= 502
        default: return false
        }
    }
}

/// Resultado de una operación que puede fallar; los fallos son un valor más.
public typealias Outcome<T> = Result<T, DataError>

extension Result where Failure == DataError {
    public var value: Success? { if case .success(let v) = self { return v } else { return nil } }
    public var error: DataError? { if case .failure(let e) = self { return e } else { return nil } }
}
