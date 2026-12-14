import CryptoKit
import Foundation

// Чистая логика Subsonic API: токен, адреса запросов, разбор ответов, маппинг в модели.
// Сеть — в `SubsonicClient`; здесь всё покрыто тестами ядра.

enum SubsonicError: LocalizedError {
    /// Адрес не ответил как Subsonic API.
    case noServerAPI(URL)
    case api(code: Int, message: String)

    var errorDescription: String? {
        switch self {
        case let .noServerAPI(url):
            return "No Subsonic API found at \(url.absoluteString). Check the server URL."
        case let .api(code, message):
            switch code {
            case 40:
                return "The server rejected the login. Check username and password."
            case 41:
                return "The server does not support token authentication for this account."
            case 50:
                return "This user is not allowed to do that."
            default:
                return message.isEmpty ? "Subsonic error \(code)" : "Subsonic error \(code): \(message)"
            }
        }
    }
}

enum SubsonicAuth {
    static let apiVersion = "1.16.1"

    /// `t = md5(пароль + соль)`, hex в нижнем регистре.
    static func token(password: String, salt: String) -> String {
        Insecure.MD5.hash(data: Data((password + salt).utf8))
            .map { String(format: "%02x", $0) }
            .joined()
    }

    static func makeSalt() -> String {
        (0..<8).map { _ in String(format: "%02x", UInt8.random(in: 0...255)) }.joined()
    }

    /// Параметры авторизации. `json: false` — для адресов потока и обложек, ответ у них не JSON.
    static func queryItems(username: String, password: String, salt: String, client: String, json: Bool) -> [URLQueryItem] {
        var items = [
            URLQueryItem(name: "u", value: username),
            URLQueryItem(name: "t", value: token(password: password, salt: salt)),
            URLQueryItem(name: "s", value: salt),
            URLQueryItem(name: "v", value: apiVersion),
            URLQueryItem(name: "c", value: client)
        ]
        if json {
            items.append(URLQueryItem(name: "f", value: "json"))
        }
        return items
    }
}

enum SubsonicRequest {
    private static let unreserved = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")

    /// `<база>/rest/<метод>?…`. Значения кодируются целиком: `+` в поисковой строке сервер иначе прочёл бы как пробел.
    static func url(baseURL: URL, method: String, queryItems: [URLQueryItem]) -> URL? {
        guard var components = URLComponents(
            url: baseURL.appendingPathComponent("rest").appendingPathComponent(method),
            resolvingAgainstBaseURL: false
        ) else {
            return nil
        }
        components.percentEncodedQuery = queryItems.map { item in
            let name = item.name.addingPercentEncoding(withAllowedCharacters: unreserved) ?? item.name
            let value = (item.value ?? "").addingPercentEncoding(withAllowedCharacters: unreserved) ?? ""
            return "\(name)=\(value)"
        }.joined(separator: "&")
        return components.url
    }
}

/// Решает, засчитывать ли прослушивание (`scrobble` с `submission=true`).
/// Правило Last.fm, как у Jellyfin и Navidrome на их стороне: половина трека или 4 минуты.
enum SubsonicScrobble {
    static func shouldSubmit(position: TimeInterval, duration: TimeInterval?, failed: Bool) -> Bool {
        guard !failed, position.isFinite else { return false }
        guard let duration, duration.isFinite, duration > 0 else { return position >= 30 }
        return position >= min(duration / 2, 240)
    }
}

// MARK: - Ответы

struct SubsonicEnvelope: Decodable {
    let response: SubsonicResponse

    enum CodingKeys: String, CodingKey {
        case response = "subsonic-response"
    }
}

struct SubsonicErrorDTO: Decodable {
    let code: Int?
    let message: String?
}

struct SubsonicResponse: Decodable {
    let status: String
    let version: String?
    let type: String?
    let serverVersion: String?
    let error: SubsonicErrorDTO?
    let artists: SubsonicArtistsDTO?
    let artist: SubsonicArtistDTO?
    let album: SubsonicAlbumDTO?
    let albumList2: SubsonicAlbumListDTO?
    let playlists: SubsonicPlaylistsDTO?
    let playlist: SubsonicPlaylistDTO?
    let searchResult3: SubsonicSearchDTO?
    let starred2: SubsonicSearchDTO?
    let similarSongs: SubsonicSongListDTO?
    let similarSongs2: SubsonicSongListDTO?
    let topSongs: SubsonicSongListDTO?
    let artistInfo2: SubsonicArtistInfoDTO?

    /// Разбор обёртки `subsonic-response` без проверки `status`.
    static func parse(_ data: Data) throws -> SubsonicResponse {
        try JSONDecoder().decode(SubsonicEnvelope.self, from: data).response
    }

    /// `status: failed` превращается в `SubsonicError.api`.
    func checked() throws -> SubsonicResponse {
        guard status == "ok" else {
            throw SubsonicError.api(code: error?.code ?? 0, message: error?.message ?? "")
        }
        return self
    }

    static func decodeChecked(_ data: Data) throws -> SubsonicResponse {
        try parse(data).checked()
    }
}

struct SubsonicSongDTO: Decodable {
    let id: String?
    let parent: String?
    let title: String?
    let album: String?
    let artist: String?
    let albumId: String?
    let artistId: String?
    let track: Int?
    let discNumber: Int?
    let duration: Int?
    let coverArt: String?
    /// Дата, когда трек отмечен избранным; без поля — не избранный.
    let starred: String?
    /// Оценка 1–5 звёзд; без поля — нет оценки.
    let userRating: Int?
}

/// `getArtistInfo2`: из него берём только похожих артистов.
struct SubsonicArtistInfoDTO: Decodable {
    let similarArtist: [SubsonicArtistDTO]?
}

struct SubsonicSongListDTO: Decodable {
    let song: [SubsonicSongDTO]?
}

struct SubsonicGenreDTO: Decodable {
    let name: String?
}

struct SubsonicAlbumDTO: Decodable {
    let id: String?
    let name: String?
    let title: String?
    let artist: String?
    let artistId: String?
    let coverArt: String?
    let songCount: Int?
    let duration: Int?
    let year: Int?
    let genre: String?
    let genres: [SubsonicGenreDTO]?
    let created: String?
    let starred: String?
    let userRating: Int?
    let song: [SubsonicSongDTO]?
}

struct SubsonicAlbumListDTO: Decodable {
    let album: [SubsonicAlbumDTO]?
}

struct SubsonicArtistDTO: Decodable {
    let id: String?
    let name: String?
    let coverArt: String?
    let albumCount: Int?
    let starred: String?
    let album: [SubsonicAlbumDTO]?
}

struct SubsonicIndexDTO: Decodable {
    let artist: [SubsonicArtistDTO]?
}

struct SubsonicArtistsDTO: Decodable {
    let index: [SubsonicIndexDTO]?
}

struct SubsonicPlaylistDTO: Decodable {
    let id: String?
    let name: String?
    let songCount: Int?
    let duration: Int?
    let coverArt: String?
    let entry: [SubsonicSongDTO]?
}

struct SubsonicPlaylistsDTO: Decodable {
    let playlist: [SubsonicPlaylistDTO]?
}

struct SubsonicSearchDTO: Decodable {
    let artist: [SubsonicArtistDTO]?
    let album: [SubsonicAlbumDTO]?
    let song: [SubsonicSongDTO]?
}

// MARK: - Маппинг в модели

enum SubsonicMapper {
    /// `getTopSongs` ищет по имени: тёзки и чужие треки отсекаются по `artistId`.
    static func topTracks(from songs: [SubsonicSongDTO], artistID: String, limit: Int = 5) -> [Track] {
        Array(songs.filter { $0.artistId == artistID }.compactMap { track(from: $0) }.prefix(limit))
    }

    /// Похожие артисты из `getArtistInfo2`. Navidrome отдаёт и артистов вне библиотеки — без `id`, они отсекаются.
    static func similarArtists(from info: SubsonicArtistInfoDTO?, artistID: String) -> [Artist] {
        SimilarItems.distinct(info?.similarArtist ?? [], excluding: artistID, id: \.id).compactMap(artist(from:))
    }

    /// Похожих альбомов в Subsonic нет: как Navidrome в Jellyfin API, берём альбомы похожих треков
    /// (`getSimilarSongs` по id альбома) в порядке первого появления. Название и артист — только для показа,
    /// связь — по `albumId`; обложка — по id альбома.
    static func similarAlbums(from songs: [SubsonicSongDTO], albumID: String) -> [Album] {
        SimilarItems.distinct(songs, excluding: albumID, id: \.albumId).compactMap { song in
            guard let id = song.albumId, let title = song.album else { return nil }
            return Album(
                id: id,
                itemID: id,
                title: title,
                artist: song.artist ?? "Unknown Artist",
                year: nil,
                trackCount: 0,
                durationText: "",
                artistID: song.artistId
            )
        }
    }

    /// `albumCoverArt` — обложка альбома, из которого загружен трек: у всех его треков один ключ кэша.
    static func track(from song: SubsonicSongDTO, albumCoverArt: String? = nil) -> Track? {
        guard let id = song.id, let title = song.title else { return nil }
        return Track(
            id: id,
            itemID: id,
            title: title,
            artist: song.artist ?? "Unknown Artist",
            album: song.album ?? "Unknown Album",
            duration: TimeInterval(song.duration ?? 0),
            isFavorite: song.starred != nil,
            mediaSourceID: nil,
            playSessionID: nil,
            albumID: song.albumId,
            parentID: song.parent,
            trackNumber: song.track,
            discNumber: song.discNumber,
            artistID: song.artistId,
            rating: min(max(song.userRating ?? 0, 0), TrackRating.maxStars),
            coverArt: albumCoverArt ?? song.coverArt
        )
    }

    static func album(from item: SubsonicAlbumDTO) -> Album? {
        guard let id = item.id, let title = item.name ?? item.title else { return nil }
        let genres = item.genres?.compactMap(\.name) ?? item.genre.map { [$0] } ?? []
        return Album(
            id: id,
            itemID: id,
            title: title,
            artist: item.artist ?? "Unknown Artist",
            year: item.year,
            releaseDate: nil,
            dateCreated: item.created,
            genres: genres,
            overview: nil,
            trackCount: item.songCount ?? 0,
            durationText: durationText(seconds: item.duration),
            artistID: item.artistId,
            coverArt: item.coverArt,
            rating: min(max(item.userRating ?? 0, 0), TrackRating.maxStars)
        )
    }

    static func artist(from item: SubsonicArtistDTO) -> Artist? {
        guard let id = item.id, let name = item.name else { return nil }
        return Artist(id: id, itemID: id, name: name, genre: "Music", songCount: -1, coverArt: item.coverArt)
    }

    static func playlist(from item: SubsonicPlaylistDTO) -> Playlist? {
        guard let id = item.id, let name = item.name else { return nil }
        return Playlist(
            id: id,
            itemID: id,
            name: name,
            trackCount: item.songCount ?? 0,
            durationText: durationText(seconds: item.duration),
            imageTag: item.coverArt
        )
    }

    /// Число треков по id артиста альбома: сумма `songCount` его альбомов.
    static func songCounts(byArtistIn albums: [SubsonicAlbumDTO]) -> [String: Int] {
        var counts: [String: Int] = [:]
        for album in albums {
            guard let artistID = album.artistId else { continue }
            counts[artistID, default: 0] += album.songCount ?? 0
        }
        return counts
    }

    /// Артисты из ответа `getArtists` одним списком, в порядке индекса.
    static func artists(from response: SubsonicArtistsDTO?) -> [Artist] {
        (response?.index ?? []).flatMap { $0.artist ?? [] }.compactMap(artist(from:))
    }

    static func durationText(seconds: Int?) -> String {
        let totalSeconds = seconds ?? 0
        guard totalSeconds > 0 else { return "—" }
        let hours = totalSeconds / 3600
        let minutes = (totalSeconds % 3600) / 60
        return hours > 0 ? "\(hours)h \(minutes)m" : "\(minutes)m"
    }

    /// Сведения о сервере из `ping`. Версия сервера не разбирается: проверка «от 10.11» относится к Jellyfin.
    static func serverInfo(from response: SubsonicResponse) -> JellyfinServerInfo {
        let product = response.type.map { $0.prefix(1).uppercased() + $0.dropFirst() } ?? "Subsonic"
        return JellyfinServerInfo(
            name: nil,
            productName: product,
            version: nil,
            rawVersion: response.serverVersion ?? response.version
        )
    }
}
