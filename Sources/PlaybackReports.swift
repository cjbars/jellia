import Foundation

/// Отчёт серверу о воспроизведении — один из запросов `Sessions/Playing*`.
enum PlaybackReport: Sendable {
    case started(track: Track, context: PlaybackContext)
    case progress(track: Track, context: PlaybackContext, position: TimeInterval, isPaused: Bool)
    case stopped(track: Track, context: PlaybackContext, position: TimeInterval)
}

/// Решает, какие отчёты о воспроизведении слать серверу.
///
/// На каждый `started` приходится ровно один `stopped`: при переходе к другому
/// треку, в конце трека, по остановке и при выходе. Прослушивание сервер
/// засчитывает только по `stopped` (Navidrome — при позиции не меньше половины
/// трека или 4 минут), а старт следующего трека прежний не закрывает.
struct PlaybackReportLedger {
    private var current: (track: Track, context: PlaybackContext)?
    private var lastPosition: TimeInterval = 0

    /// Начать трек. Незакрытый прежний закрывается последней известной позицией.
    mutating func start(track: Track, context: PlaybackContext) -> [PlaybackReport] {
        let closing = finish(at: lastPosition)
        current = (track, context)
        lastPosition = 0
        return closing + [.started(track: track, context: context)]
    }

    /// Позиция и пауза текущего трека; после закрытия — ничего.
    mutating func progress(at position: TimeInterval, isPaused: Bool) -> [PlaybackReport] {
        guard let current else { return [] }
        lastPosition = position
        return [.progress(track: current.track, context: current.context, position: position, isPaused: isPaused)]
    }

    /// Закрыть текущий трек; повторный вызов ничего не шлёт.
    mutating func finish(at position: TimeInterval) -> [PlaybackReport] {
        guard let current else { return [] }
        self.current = nil
        return [.stopped(track: current.track, context: current.context, position: position)]
    }
}
