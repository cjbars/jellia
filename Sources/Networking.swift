import Foundation
import Synchronization

final class JellyfinNetworking: Sendable {
    static let shared = JellyfinNetworking()

    let session: URLSession

    /// Меняется, когда macOS перестаёт или снова начинает пускать запросы API в локальную сеть.
    /// Слушает один `AppState`.
    let localNetworkBlocked: AsyncStream<Bool>
    private let localNetworkContinuation: AsyncStream<Bool>.Continuation
    private let lastLocalNetworkBlocked = Mutex(false)

    private init() {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 60
        configuration.timeoutIntervalForResource = 300
        session = URLSession(configuration: configuration)
        (localNetworkBlocked, localNetworkContinuation) = AsyncStream.makeStream(of: Bool.self)
    }

    /// Запрос API: как `session.data(for:)`, плюс отметка, пустила ли macOS в локальную сеть.
    func data(for request: URLRequest) async throws -> (Data, URLResponse) {
        do {
            let result = try await session.data(for: request)
            reportLocalNetwork(blocked: false)
            return result
        } catch let error as URLError {
            if LocalNetworkAccess.isBlocked(code: error.code, host: request.url?.host()) {
                reportLocalNetwork(blocked: true)
            }
            throw error
        }
    }

    private func reportLocalNetwork(blocked: Bool) {
        let changed = lastLocalNetworkBlocked.withLock { last in
            defer { last = blocked }
            return last != blocked
        }
        if changed {
            localNetworkContinuation.yield(blocked)
        }
    }
}
