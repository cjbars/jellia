import Foundation

enum SidebarSection: String, CaseIterable, Identifiable {
    case playlists
    case artists
    case favorites

    var id: String { rawValue }

    var title: String {
        switch self {
        case .playlists: return "Playlists"
        case .artists: return "Artists"
        case .favorites: return "Favorites"
        }
    }

    var systemImage: String {
        switch self {
        case .playlists: return AppIcon.playlists
        case .artists: return AppIcon.artists
        case .favorites: return AppIcon.favoritesFilled
        }
    }
}

enum LibraryRoute: Hashable {
    case search
    case playlist(Playlist)
    case artist(Artist)
    case album(Album)

    var itemID: String? {
        switch self {
        case .search:
            return nil
        case .playlist(let playlist):
            return playlist.itemID
        case .artist(let artist):
            return artist.itemID
        case .album(let album):
            return album.itemID
        }
    }
}

enum PlaybackRepeatMode: String, Codable {
    case off
    case all
    case one
}

enum DateDisplayFormat: String, CaseIterable, Identifiable {
    case year
    case monthAndYear
    case fullDate

    var id: String { rawValue }

    var title: String {
        switch self {
        case .year: return "Year only"
        case .monthAndYear: return "Month and year"
        case .fullDate: return "Full date"
        }
    }

    func string(from iso8601: String?, fallbackYear: Int?) -> String? {
        guard let iso8601,
              let date = Self.parse(iso8601)
        else {
            return fallbackYear.map(String.init)
        }

        let formatter = DateFormatter()
        formatter.locale = .current
        formatter.calendar = Calendar.current
        formatter.dateFormat = switch self {
        case .year: "yyyy"
        case .monthAndYear: "MMM yyyy"
        case .fullDate: "d MMMM yyyy"
        }
        return formatter.string(from: date)
    }

    private static func parse(_ value: String) -> Date? {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.date(from: value)
            ?? {
                formatter.formatOptions = [.withInternetDateTime]
                return formatter.date(from: value)
            }()
    }
}

enum PlaybackQueueState {
    static func currentIndex(in queue: [Track], for currentTrack: Track) -> Int? {
        guard currentTrack.itemID != nil else { return nil }
        return queue.firstIndex { $0.matches(currentTrack) }
    }

    static func nextIndex(in queue: [Track], from index: Int, wrapping: Bool) -> Int? {
        guard !queue.isEmpty, queue.indices.contains(index) else { return nil }
        if index < queue.count - 1 { return index + 1 }
        return wrapping ? 0 : nil
    }

    static func previousIndex(in queue: [Track], from index: Int, wrapping: Bool) -> Int? {
        guard !queue.isEmpty, queue.indices.contains(index) else { return nil }
        if index > 0 { return index - 1 }
        return wrapping ? queue.count - 1 : nil
    }
}

enum ArtworkReference {
    static func itemID(for track: Track) -> String? {
        track.albumID ?? track.parentID ?? track.itemID
    }

    /// Ключ кэша обложки. У Subsonic — с префиксом: одинаковые id в разных API не обязаны совпадать.
    static func cacheKey(itemID: String, maxWidth: Int, api: ServerAPIKind = .jellyfin) -> String {
        "\(api.cacheKeyPrefix)\(itemID)-w\(min(max(maxWidth, 64), 1_024))"
    }

    /// ID с тегом картинки. Тег идёт в имя файла, поэтому из него остаются только буквы и цифры.
    static func taggedID(itemID: String, imageTag: String) -> String {
        let safeTag = String(String.UnicodeScalarView(imageTag.unicodeScalars.filter {
            CharacterSet.alphanumerics.contains($0) && $0.isASCII
        }))
        return safeTag.isEmpty ? itemID : "\(itemID)-t\(safeTag)"
    }
}

/// Оценка трека: в приложении 0–5 звёзд, в Jellyfin API поле `Rating` по шкале 0–10.
enum TrackRating {
    static let maxStars = 5

    /// Как у Navidrome: половина шкалы с округлением, ненулевая оценка — минимум одна звезда.
    static func stars(fromServerRating value: Double?) -> Int {
        guard let value, value.isFinite, value > 0 else { return 0 }
        return min(max(Int((value / 2).rounded()), 1), maxStars)
    }

    static func serverRating(stars: Int) -> Int {
        min(max(stars, 0), maxStars) * 2
    }

    /// Клик по уже стоящей оценке снимает её.
    static func stars(afterClicking clicked: Int, current: Int) -> Int {
        clicked == current ? 0 : min(max(clicked, 0), maxStars)
    }
}

struct Track: Identifiable, Codable, Hashable {
    let id: String
    var itemID: String?
    var title: String
    var artist: String
    var album: String
    var duration: TimeInterval
    var isFavorite: Bool
    var mediaSourceID: String?
    var playSessionID: String?
    var albumID: String? = nil
    var parentID: String? = nil
    var trackNumber: Int? = nil
    var discNumber: Int? = nil
    var artistID: String? = nil
    /// Оценка в звёздах на момент загрузки; поставленная в приложении живёт в `AppState`.
    var rating: Int? = nil
    /// Subsonic: `coverArt` трека, id для `getCoverArt`. У Jellyfin — `nil`.
    var coverArt: String? = nil

    var durationText: String {
        let totalSeconds = Int(duration.rounded())
        let minutes = totalSeconds / 60
        let seconds = totalSeconds % 60
        return String(format: "%d:%02d", minutes, seconds)
    }

    func albumPositionText(showDisc: Bool) -> String {
        guard let trackNumber else { return "-" }
        if showDisc, let discNumber {
            return "\(discNumber).\(trackNumber)"
        }
        return String(trackNumber)
    }

    static let empty = Track(
        id: "empty-track",
        itemID: nil,
        title: "Nothing Playing",
        artist: "",
        album: "",
        duration: 0,
        isFavorite: false
    )

    func matches(_ other: Track) -> Bool {
        guard let itemID, let otherItemID = other.itemID else { return false }
        return itemID == otherItemID
    }

    func matchesSearch(_ query: String) -> Bool {
        guard !query.isEmpty else { return true }
        let normalized = query.lowercased()
        return title.lowercased().contains(normalized)
            || artist.lowercased().contains(normalized)
            || album.lowercased().contains(normalized)
    }
}

struct Playlist: Identifiable, Codable, Hashable {
    let id: String
    var itemID: String?
    var name: String
    var trackCount: Int
    var durationText: String
    /// `ImageTags.Primary`: без него у плейлиста нет своей обложки, а Navidrome отдаёт заглушку.
    var imageTag: String? = nil

    /// Ключ картинки в памяти и на диске: с тегом, чтобы новая обложка не пряталась за старой.
    var artworkKey: String? {
        guard let itemID, let imageTag else { return nil }
        return ArtworkReference.taggedID(itemID: itemID, imageTag: imageTag)
    }

    func matchesSearch(_ query: String) -> Bool {
        guard !query.isEmpty else { return true }
        return name.lowercased().contains(query.lowercased())
    }
}

struct Artist: Identifiable, Codable, Hashable {
    let id: String
    var itemID: String?
    var name: String
    var genre: String
    var songCount: Int
    /// Subsonic: `coverArt` артиста, id для `getCoverArt`. У Jellyfin — `nil`.
    var coverArt: String? = nil

    private enum CodingKeys: String, CodingKey {
        case id
        case itemID
        case name
        case genre
        case songCount = "trackCount"
        case coverArt
    }

    func matchesSearch(_ query: String) -> Bool {
        guard !query.isEmpty else { return true }
        let normalized = query.lowercased()
        return name.lowercased().contains(normalized) || genre.lowercased().contains(normalized)
    }

    func matchesIdentity(_ other: Artist) -> Bool {
        if let itemID, let otherItemID = other.itemID {
            return itemID == otherItemID
        }
        return id == other.id
    }
}

struct Album: Identifiable, Codable, Hashable {
    let id: String
    var itemID: String?
    var title: String
    var artist: String
    var year: Int?
    var releaseDate: String? = nil
    var dateCreated: String? = nil
    var genres: [String] = []
    var overview: String? = nil
    var trackCount: Int
    var durationText: String
    var artistID: String? = nil
    /// Subsonic: `coverArt` альбома, id для `getCoverArt`. У Jellyfin — `nil`.
    var coverArt: String? = nil
    /// Оценка в звёздах 0–5; у копий из кэша прежних версий — `nil`.
    var rating: Int? = nil

    func releaseText(format: DateDisplayFormat = .year) -> String? {
        format.string(from: releaseDate, fallbackYear: year)
    }

    var releaseYearText: String? {
        releaseText(format: .year)
    }

    var subtitle: String {
        var parts = [artist]
        if let releaseText = releaseText(format: .year) {
            parts.append(releaseText)
        }
        if trackCount > 0 {
            parts.append("\(trackCount) tracks")
        }
        return parts.joined(separator: " - ")
    }

    func matchesSearch(_ query: String) -> Bool {
        guard !query.isEmpty else { return true }
        let normalized = query.lowercased()
        return title.lowercased().contains(normalized) || artist.lowercased().contains(normalized)
    }
}

struct LibrarySnapshot {
    var playlists: [Playlist]
    var artists: [Artist]
    var favoriteTracks: [Track]
}

enum LibraryProjection {
    static func artists(_ artists: [Artist], applying counts: [String: Int]) -> [Artist] {
        artists.map { artist in
            guard let itemID = artist.itemID, let count = counts[itemID] else { return artist }
            var resolved = artist
            resolved.songCount = count
            return resolved
        }
    }

    static func artistIndexByID(_ artists: [Artist]) -> [String: Int] {
        Dictionary(uniqueKeysWithValues: artists.enumerated().compactMap { index, artist in
            guard let itemID = artist.itemID else { return nil }
            return (itemID, index)
        })
    }
}

/// Похожие артисты и альбомы: блок «Similar» на экранах артиста и альбома.
enum SimilarItems {
    static let limit = 12

    /// Порядок сервера, без самого объекта, повторов и элементов без id; не больше `limit`.
    static func distinct<Item>(_ items: [Item], excluding ownID: String, id: (Item) -> String?) -> [Item] {
        var seen: Set<String> = [ownID]
        var result: [Item] = []
        for item in items {
            guard let itemID = id(item), !itemID.isEmpty, seen.insert(itemID).inserted else { continue }
            result.append(item)
            if result.count == limit { break }
        }
        return result
    }
}

struct SearchResults {
    var tracks: [Track] = []
    var artists: [Artist] = []
    var albums: [Album] = []
    var playlists: [Playlist] = []

    var isEmpty: Bool {
        tracks.isEmpty && artists.isEmpty && albums.isEmpty && playlists.isEmpty
    }
}

/// Какой API сервера использует сессия.
enum ServerAPIKind: String, Codable, CaseIterable, Identifiable, Sendable {
    case jellyfin
    case subsonic

    var id: String { rawValue }

    var title: String {
        switch self {
        case .jellyfin: return "Jellyfin"
        case .subsonic: return "Subsonic"
        }
    }

    /// Префикс ключей кэша: у Jellyfin пустой, чтобы не терять уже сохранённые обложки.
    var cacheKeyPrefix: String {
        switch self {
        case .jellyfin: return ""
        case .subsonic: return "sub-"
        }
    }
}

struct JellyfinSession: Codable, Sendable {
    var serverURL: URL
    var userID: String
    var userName: String
    var accessToken: String
    var deviceID: String
    /// Сведения о сервере; отсутствуют у сессий, сохранённых прежними версиями.
    var server: JellyfinServerInfo?
    /// Тип API; у сессий, сохранённых прежними версиями, — Jellyfin.
    var apiKind: ServerAPIKind
    /// Пароль нужен только Subsonic: токен запроса считается из него на каждый запрос. У Jellyfin — `nil`.
    var password: String?

    init(
        serverURL: URL,
        userID: String,
        userName: String,
        accessToken: String,
        deviceID: String,
        server: JellyfinServerInfo? = nil,
        apiKind: ServerAPIKind = .jellyfin,
        password: String? = nil
    ) {
        self.serverURL = serverURL
        self.userID = userID
        self.userName = userName
        self.accessToken = accessToken
        self.deviceID = deviceID
        self.server = server
        self.apiKind = apiKind
        self.password = password
    }

    private enum CodingKeys: String, CodingKey {
        case serverURL, userID, userName, accessToken, deviceID, server, apiKind, password
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        serverURL = try container.decode(URL.self, forKey: .serverURL)
        userID = try container.decode(String.self, forKey: .userID)
        userName = try container.decode(String.self, forKey: .userName)
        accessToken = try container.decode(String.self, forKey: .accessToken)
        deviceID = try container.decode(String.self, forKey: .deviceID)
        server = try container.decodeIfPresent(JellyfinServerInfo.self, forKey: .server)
        apiKind = (try? container.decodeIfPresent(ServerAPIKind.self, forKey: .apiKind)) ?? .jellyfin
        password = try container.decodeIfPresent(String.self, forKey: .password)
    }
}

struct PlaybackContext {
    var streamURL: URL
    var itemID: String
    var playSessionID: String?
    var mediaSourceID: String?
    var duration: TimeInterval?
}
