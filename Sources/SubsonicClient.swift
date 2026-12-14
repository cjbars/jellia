import Foundation

private enum SubsonicLimit {
    static let albumPage = 500
    static let artistTracks = 50
    static let searchPerKind = 20
    static let similarSongs = 100
}

/// Клиент Subsonic API за тем же протоколом, что и `JellyfinClient`.
/// Авторизация токеном в query каждого запроса, в том числе в адресах потока и обложек.
final class SubsonicClient: JellyfinAPI {
    private let session = JellyfinNetworking.shared.session
    private let clientName = AppConfiguration.name

    // MARK: Вход

    /// Адрес без авторизации: `ping` без токена отвечает ошибкой Subsonic в обёртке `subsonic-response` —
    /// по ней и понятно, что по адресу Subsonic API. Вариант с `/jellyfin` не пробуем.
    func resolveServer(serverURL: String) async throws -> ResolvedServer {
        guard let baseURL = ServerURL.candidates(for: serverURL).first else {
            throw JellyfinError.invalidServerURL
        }
        let info = try await probePing(baseURL: baseURL)
        return ResolvedServer(baseURL: baseURL, info: info)
    }

    func authenticate(server: ResolvedServer, username: String, password: String) async throws -> JellyfinSession {
        let credentials = Credentials(username: username, password: password)
        let response = try await call("ping", baseURL: server.baseURL, credentials: credentials)
        return JellyfinSession(
            serverURL: server.baseURL,
            userID: username,
            userName: username,
            // У Subsonic нет токена доступа; в сессии он отличает один вход от другого.
            accessToken: UUID().uuidString,
            deviceID: UserDefaults.standard.string(forKey: AppConfiguration.DefaultsKey.deviceID) ?? "",
            server: SubsonicMapper.serverInfo(from: response),
            apiKind: .subsonic,
            password: password
        )
    }

    func loadServerInfo(serverURL: URL) async throws -> JellyfinServerInfo {
        try await probePing(baseURL: serverURL)
    }

    func loadServerInfo(for session: JellyfinSession) async throws -> JellyfinServerInfo {
        SubsonicMapper.serverInfo(from: try await call("ping", session: session))
    }

    // MARK: Библиотека

    func loadLibrary(
        for session: JellyfinSession,
        progress: @escaping @MainActor @Sendable (Double, String) -> Void
    ) async throws -> LibrarySnapshot {
        await progress(0.05, "Syncing playlists...")
        let playlistsResponse = try await call("getPlaylists", session: session)
        let playlists = (playlistsResponse.playlists?.playlist ?? [])
            .compactMap(SubsonicMapper.playlist(from:))
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }

        await progress(0.15, "Syncing artists...")
        var artists = SubsonicMapper.artists(from: try await call("getArtists", session: session).artists)

        // Число треков артиста — сумма по его альбомам: без запроса на каждого артиста, как у Jellyfin.
        var albums: [SubsonicAlbumDTO] = []
        while true {
            let page = try await call("getAlbumList2", [
                URLQueryItem(name: "type", value: "alphabeticalByName"),
                URLQueryItem(name: "size", value: String(SubsonicLimit.albumPage)),
                URLQueryItem(name: "offset", value: String(albums.count))
            ], session: session).albumList2?.album ?? []
            albums.append(contentsOf: page)
            await progress(0.15 + min(Double(albums.count) / 20_000, 1) * 0.70, "Syncing albums \(albums.count)...")
            if page.count < SubsonicLimit.albumPage { break }
        }
        let counts = SubsonicMapper.songCounts(byArtistIn: albums)
        for index in artists.indices {
            if let itemID = artists[index].itemID {
                artists[index].songCount = counts[itemID] ?? 0
            }
        }

        await progress(0.90, "Syncing favorites...")
        let starred = try await call("getStarred2", session: session).starred2?.song ?? []
        let favorites = starred
            .compactMap { SubsonicMapper.track(from: $0) }
            .sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        await progress(1, "Library synced")
        return LibrarySnapshot(playlists: playlists, artists: artists, favoriteTracks: favorites)
    }

    func loadPlaylistTracks(playlistID: String, session: JellyfinSession) async throws -> [Track] {
        let response = try await call("getPlaylist", [URLQueryItem(name: "id", value: playlistID)], session: session)
        return (response.playlist?.entry ?? []).compactMap { SubsonicMapper.track(from: $0) }
    }

    /// Треки артиста: у Subsonic нет запроса «треки артиста», берём их из альбомов, пока не наберётся лимит.
    func loadArtistTracks(artistID: String, session: JellyfinSession) async throws -> [Track] {
        let albums = try await artistAlbums(artistID: artistID, session: session)
        var tracks: [Track] = []
        for album in albums {
            guard let albumID = album.id else { continue }
            tracks += try await loadAlbumTracks(albumID: albumID, session: session)
            if tracks.count >= SubsonicLimit.artistTracks { break }
        }
        return Array(tracks.prefix(SubsonicLimit.artistTracks))
    }

    /// Топ внешнего агента (Deezer, Last.fm) через `getTopSongs`. Запрос — по имени, отбор — по id.
    func loadArtistTopTracks(artistID: String, artistName: String, session: JellyfinSession) async throws -> [Track] {
        let response = try await call("getTopSongs", [
            URLQueryItem(name: "artist", value: artistName),
            URLQueryItem(name: "count", value: "20")
        ], session: session)
        return SubsonicMapper.topTracks(from: response.topSongs?.song ?? [], artistID: artistID)
    }

    func loadArtistSongCount(artistID: String, session: JellyfinSession) async throws -> Int {
        try await artistAlbums(artistID: artistID, session: session).reduce(0) { $0 + ($1.songCount ?? 0) }
    }

    /// Нет аналога: Subsonic не отдаёт треки, где артист только участник (`ContributingArtistIds` у Jellyfin).
    func loadArtistAppearances(artistID: String, session: JellyfinSession) async throws -> [Track] {
        []
    }

    func loadArtistAlbums(artistID: String, session: JellyfinSession) async throws -> [Album] {
        try await artistAlbums(artistID: artistID, session: session)
            .compactMap(SubsonicMapper.album(from:))
            .sorted { ($0.year ?? 0) > ($1.year ?? 0) }
    }

    func loadAlbumTracks(albumID: String, session: JellyfinSession) async throws -> [Track] {
        let response = try await call("getAlbum", [URLQueryItem(name: "id", value: albumID)], session: session)
        guard let album = response.album else { return [] }
        return (album.song ?? []).compactMap { SubsonicMapper.track(from: $0, albumCoverArt: album.coverArt) }
    }

    func search(term: String, session: JellyfinSession) async throws -> SearchResults {
        let response = try await call("search3", [
            URLQueryItem(name: "query", value: term),
            URLQueryItem(name: "artistCount", value: String(SubsonicLimit.searchPerKind)),
            URLQueryItem(name: "albumCount", value: String(SubsonicLimit.searchPerKind)),
            URLQueryItem(name: "songCount", value: String(SubsonicLimit.searchPerKind))
        ], session: session)
        var results = SearchResults()
        let found = response.searchResult3
        results.tracks = (found?.song ?? []).compactMap { SubsonicMapper.track(from: $0) }
        results.artists = (found?.artist ?? []).compactMap(SubsonicMapper.artist(from:))
        results.albums = (found?.album ?? []).compactMap(SubsonicMapper.album(from:))
        // `search3` плейлистов не ищет: results.playlists остаётся пустым.
        return results
    }

    // MARK: Микс

    func loadInstantMixForTrack(itemID: String, session: JellyfinSession) async throws -> [Track] {
        try await similarSongs(method: "getSimilarSongs", id: itemID, session: session)
    }

    func loadInstantMixForArtist(artistID: String, session: JellyfinSession) async throws -> [Track] {
        try await similarSongs(method: "getSimilarSongs2", id: artistID, session: session)
    }

    /// `getSimilarSongs` принимает id песни, альбома или артиста.
    func loadInstantMixForAlbum(albumID: String, session: JellyfinSession) async throws -> [Track] {
        try await similarSongs(method: "getSimilarSongs", id: albumID, session: session)
    }

    /// У Subsonic нет похожих для плейлиста: станция — треки самого плейлиста вперемешку.
    func loadInstantMixForPlaylist(playlistID: String, session: JellyfinSession) async throws -> [Track] {
        let tracks = try await loadPlaylistTracks(playlistID: playlistID, session: session).shuffled()
        guard !tracks.isEmpty else { throw JellyfinError.emptyInstantMix }
        return tracks
    }

    // MARK: Похожие

    func loadSimilarArtists(artistID: String, session: JellyfinSession) async throws -> [Artist] {
        let response = try await call("getArtistInfo2", [
            URLQueryItem(name: "id", value: artistID),
            URLQueryItem(name: "count", value: String(SimilarItems.limit))
        ], session: session)
        return SubsonicMapper.similarArtists(from: response.artistInfo2, artistID: artistID)
    }

    func loadSimilarAlbums(albumID: String, session: JellyfinSession) async throws -> [Album] {
        let response = try await call("getSimilarSongs", [
            URLQueryItem(name: "id", value: albumID),
            URLQueryItem(name: "count", value: String(SubsonicLimit.similarSongs))
        ], session: session)
        return SubsonicMapper.similarAlbums(from: response.similarSongs?.song ?? [], albumID: albumID)
    }

    // MARK: Воспроизведение

    func playbackContext(for track: Track, session: JellyfinSession) async throws -> PlaybackContext {
        guard let itemID = track.itemID else {
            throw JellyfinError.missingItemID
        }
        // `format=raw` — без перекодирования, как прямое воспроизведение у Jellyfin.
        guard let streamURL = binaryURL(
            method: "stream",
            queryItems: [URLQueryItem(name: "id", value: itemID), URLQueryItem(name: "format", value: "raw")],
            session: session
        ) else {
            throw JellyfinError.badResponse
        }
        return PlaybackContext(
            streamURL: streamURL,
            itemID: itemID,
            playSessionID: nil,
            mediaSourceID: nil,
            duration: track.duration > 0 ? track.duration : nil
        )
    }

    /// Авторизация в query, заголовки не нужны.
    func httpHeaders(for session: JellyfinSession) -> [String: String] {
        [:]
    }

    /// Для Subsonic `imageTag` — это `coverArt` сущности. Без него в `getCoverArt` уходит её id (не проверено).
    func artworkURL(itemID: String, maxWidth: Int, imageTag: String?, session: JellyfinSession) -> URL {
        let boundedWidth = min(max(maxWidth, 64), 1_024)
        let coverID = imageTag ?? itemID
        return binaryURL(
            method: "getCoverArt",
            queryItems: [
                URLQueryItem(name: "id", value: coverID),
                URLQueryItem(name: "size", value: String(boundedWidth))
            ],
            session: session
        ) ?? session.serverURL
    }

    // MARK: Отчёты о воспроизведении

    func reportPlaybackStart(track: Track, context: PlaybackContext, session: JellyfinSession) async {
        await scrobble(itemID: context.itemID, submission: false, session: session)
    }

    /// Нет аналога: у Subsonic нет отчёта о позиции и паузе.
    func reportPlaybackProgress(
        track: Track,
        context: PlaybackContext,
        session: JellyfinSession,
        position: TimeInterval,
        isPaused: Bool
    ) async {}

    /// Прослушивание засчитывает клиент: Subsonic считает любой `submission=true`, поэтому порог — здесь.
    func reportPlaybackStopped(
        track: Track,
        context: PlaybackContext,
        session: JellyfinSession,
        position: TimeInterval,
        failed: Bool
    ) async {
        let duration = context.duration ?? (track.duration > 0 ? track.duration : nil)
        guard SubsonicScrobble.shouldSubmit(position: position, duration: duration, failed: failed) else { return }
        await scrobble(itemID: context.itemID, submission: true, session: session)
    }

    // MARK: Избранное и оценки

    func setFavorite(itemID: String, isFavorite: Bool, session: JellyfinSession) async throws {
        _ = try await call(isFavorite ? "star" : "unstar", [URLQueryItem(name: "id", value: itemID)], session: session)
    }

    func setRating(itemID: String, stars: Int, session: JellyfinSession) async throws {
        _ = try await call("setRating", [
            URLQueryItem(name: "id", value: itemID),
            URLQueryItem(name: "rating", value: String(min(max(stars, 0), TrackRating.maxStars)))
        ], session: session)
    }

    // MARK: Внутреннее

    private struct Credentials {
        let username: String
        let password: String
    }

    private func credentials(for session: JellyfinSession) -> Credentials {
        Credentials(username: session.userName, password: session.password ?? "")
    }

    private func artistAlbums(artistID: String, session: JellyfinSession) async throws -> [SubsonicAlbumDTO] {
        let response = try await call("getArtist", [URLQueryItem(name: "id", value: artistID)], session: session)
        return response.artist?.album ?? []
    }

    private func similarSongs(method: String, id: String, session: JellyfinSession) async throws -> [Track] {
        let response = try await call(method, [
            URLQueryItem(name: "id", value: id),
            URLQueryItem(name: "count", value: String(SubsonicLimit.similarSongs))
        ], session: session)
        let songs = response.similarSongs2?.song ?? response.similarSongs?.song ?? []
        let tracks = songs.compactMap { SubsonicMapper.track(from: $0) }
        guard !tracks.isEmpty else { throw JellyfinError.emptyInstantMix }
        return tracks
    }

    private func scrobble(itemID: String, submission: Bool, session: JellyfinSession) async {
        // Отчёт не критичен: ошибки сети и сервера не показываем.
        _ = try? await call("scrobble", [
            URLQueryItem(name: "id", value: itemID),
            URLQueryItem(name: "submission", value: submission ? "true" : "false")
        ], session: session)
    }

    /// Адрес для потока и обложек: токен со свежей солью, без `f=json`.
    private func binaryURL(method: String, queryItems: [URLQueryItem], session: JellyfinSession) -> URL? {
        let credentials = credentials(for: session)
        let auth = SubsonicAuth.queryItems(
            username: credentials.username,
            password: credentials.password,
            salt: SubsonicAuth.makeSalt(),
            client: clientName,
            json: false
        )
        return SubsonicRequest.url(baseURL: session.serverURL, method: method, queryItems: auth + queryItems)
    }

    /// `ping` без авторизации. Ответ `failed` годится: он доказывает, что по адресу Subsonic.
    private func probePing(baseURL: URL) async throws -> JellyfinServerInfo {
        let items = [
            URLQueryItem(name: "v", value: SubsonicAuth.apiVersion),
            URLQueryItem(name: "c", value: clientName),
            URLQueryItem(name: "f", value: "json")
        ]
        guard let url = SubsonicRequest.url(baseURL: baseURL, method: "ping", queryItems: items) else {
            throw JellyfinError.invalidServerURL
        }
        let (data, _) = try await fetch(url)
        guard let response = try? SubsonicResponse.parse(data) else {
            throw SubsonicError.noServerAPI(baseURL)
        }
        return SubsonicMapper.serverInfo(from: response)
    }

    private func call(
        _ method: String,
        _ queryItems: [URLQueryItem] = [],
        session: JellyfinSession
    ) async throws -> SubsonicResponse {
        try await call(
            method,
            queryItems,
            baseURL: session.serverURL,
            credentials: credentials(for: session)
        )
    }

    private func call(
        _ method: String,
        _ queryItems: [URLQueryItem] = [],
        baseURL: URL,
        credentials: Credentials
    ) async throws -> SubsonicResponse {
        let auth = SubsonicAuth.queryItems(
            username: credentials.username,
            password: credentials.password,
            salt: SubsonicAuth.makeSalt(),
            client: clientName,
            json: true
        )
        guard let url = SubsonicRequest.url(baseURL: baseURL, method: method, queryItems: auth + queryItems) else {
            throw JellyfinError.invalidServerURL
        }
        let (data, response) = try await fetch(url)
        // Ошибки Subsonic приходят с HTTP 200 и `status: failed`; не-2xx — прокси или не тот сервер.
        guard let http = response as? HTTPURLResponse else { throw JellyfinError.badResponse }
        let parsed: SubsonicResponse
        do {
            parsed = try SubsonicResponse.parse(data)
        } catch {
            guard (200..<300).contains(http.statusCode) else {
                throw JellyfinError.httpStatus(http.statusCode, summary(of: data))
            }
            throw JellyfinError.badResponse
        }
        return try parsed.checked()
    }

    private func fetch(_ url: URL) async throws -> (Data, URLResponse) {
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        do {
            return try await JellyfinNetworking.shared.data(for: request)
        } catch let error as URLError {
            // В сообщение об ошибке — адрес без query: там токен и соль.
            var components = URLComponents(url: url, resolvingAgainstBaseURL: false)
            components?.query = nil
            throw JellyfinError.network(components?.url ?? url, error)
        }
    }

    private func summary(of data: Data) -> String {
        let text = String(decoding: data.prefix(300), as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? "empty response" : text
    }
}
