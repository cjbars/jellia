import Foundation

/// Поверхность API Jellyfin, которой пользуется приложение.
///
/// Отделяет UI и состояние от конкретной реализации клиента: разные версии
/// сервера могут поддерживаться разными реализациями этого протокола.
/// Адрес, по которому нашёлся Jellyfin API, и сведения о сервере с него.
struct ResolvedServer: Sendable, Equatable {
    let baseURL: URL
    let info: JellyfinServerInfo
}

protocol JellyfinAPI: Sendable {
    /// Ищет Jellyfin API по введённому адресу: как есть и с `/jellyfin`.
    func resolveServer(serverURL: String) async throws -> ResolvedServer

    func authenticate(server: ResolvedServer, username: String, password: String) async throws -> JellyfinSession

    /// Публичные сведения о сервере — доступны без авторизации.
    func loadServerInfo(serverURL: URL) async throws -> JellyfinServerInfo
    /// То же для сохранённой сессии; по умолчанию — по её адресу (см. расширение ниже).
    func loadServerInfo(for session: JellyfinSession) async throws -> JellyfinServerInfo

    func loadLibrary(
        for session: JellyfinSession,
        progress: @escaping @MainActor @Sendable (Double, String) -> Void
    ) async throws -> LibrarySnapshot

    func loadPlaylistTracks(playlistID: String, session: JellyfinSession) async throws -> [Track]
    func loadArtistTracks(artistID: String, session: JellyfinSession) async throws -> [Track]
    /// Топ треков артиста. `artistName` — только параметр запроса для Subsonic `getTopSongs`,
    /// результат отбирается по `artistID`.
    func loadArtistTopTracks(artistID: String, artistName: String, session: JellyfinSession) async throws -> [Track]
    func loadArtistSongCount(artistID: String, session: JellyfinSession) async throws -> Int
    func loadArtistAppearances(artistID: String, session: JellyfinSession) async throws -> [Track]
    func loadArtistAlbums(artistID: String, session: JellyfinSession) async throws -> [Album]
    func loadAlbumTracks(albumID: String, session: JellyfinSession) async throws -> [Track]

    func search(term: String, session: JellyfinSession) async throws -> SearchResults

    func loadInstantMixForTrack(itemID: String, session: JellyfinSession) async throws -> [Track]
    func loadInstantMixForArtist(artistID: String, session: JellyfinSession) async throws -> [Track]
    func loadInstantMixForAlbum(albumID: String, session: JellyfinSession) async throws -> [Track]
    func loadInstantMixForPlaylist(playlistID: String, session: JellyfinSession) async throws -> [Track]

    /// Похожие артисты и альбомы: блоки «Similar» на экранах. Пустой список — блок скрыт.
    func loadSimilarArtists(artistID: String, session: JellyfinSession) async throws -> [Artist]
    func loadSimilarAlbums(albumID: String, session: JellyfinSession) async throws -> [Album]

    func playbackContext(for track: Track, session: JellyfinSession) async throws -> PlaybackContext
    func httpHeaders(for session: JellyfinSession) -> [String: String]
    func artworkURL(itemID: String, maxWidth: Int, imageTag: String?, session: JellyfinSession) -> URL

    func reportPlaybackStart(track: Track, context: PlaybackContext, session: JellyfinSession) async
    func reportPlaybackProgress(
        track: Track,
        context: PlaybackContext,
        session: JellyfinSession,
        position: TimeInterval,
        isPaused: Bool
    ) async
    func reportPlaybackStopped(
        track: Track,
        context: PlaybackContext,
        session: JellyfinSession,
        position: TimeInterval,
        failed: Bool
    ) async

    func setFavorite(itemID: String, isFavorite: Bool, session: JellyfinSession) async throws
    /// Оценка в звёздах 0–5; 0 снимает оценку.
    func setRating(itemID: String, stars: Int, session: JellyfinSession) async throws
}

extension JellyfinAPI {
    /// Сведения о сервере для сохранённой сессии. Jellyfin отдаёт их без авторизации, по одному адресу;
    /// Subsonic без пароля из сессии не ответит, поэтому переопределяет метод.
    func loadServerInfo(for session: JellyfinSession) async throws -> JellyfinServerInfo {
        try await loadServerInfo(serverURL: session.serverURL)
    }

    func artworkURL(itemID: String, session: JellyfinSession) -> URL {
        artworkURL(itemID: itemID, maxWidth: 1_024, imageTag: nil, session: session)
    }

    func artworkURL(itemID: String, maxWidth: Int, session: JellyfinSession) -> URL {
        artworkURL(itemID: itemID, maxWidth: maxWidth, imageTag: nil, session: session)
    }

    func reportPlaybackStopped(
        track: Track,
        context: PlaybackContext,
        session: JellyfinSession,
        position: TimeInterval
    ) async {
        await reportPlaybackStopped(
            track: track,
            context: context,
            session: session,
            position: position,
            failed: false
        )
    }
}
