import Foundation

struct JellyfinAuthResponse: Decodable {
    struct User: Decodable {
        let id: String?
        let name: String?

        enum CodingKeys: String, CodingKey {
            case id = "Id"
            case name = "Name"
        }
    }

    struct SessionInfo: Decodable {
        let userId: String?

        enum CodingKeys: String, CodingKey {
            case userId = "UserId"
        }
    }

    let accessToken: String?
    let user: User?
    let sessionInfo: SessionInfo?

    enum CodingKeys: String, CodingKey {
        case accessToken = "AccessToken"
        case user = "User"
        case sessionInfo = "SessionInfo"
    }
}

struct JellyfinPublicSystemInfoDTO: Decodable {
    let serverName: String?
    let version: String?
    let productName: String?

    enum CodingKeys: String, CodingKey {
        case serverName = "ServerName"
        case version = "Version"
        case productName = "ProductName"
    }
}

struct JellyfinItemsResponse: Decodable {
    let items: [JellyfinItemDTO]
    let totalRecordCount: Int?

    enum CodingKeys: String, CodingKey {
        case items = "Items"
        case totalRecordCount = "TotalRecordCount"
    }
}

struct JellyfinItemLinkDTO: Decodable {
    let name: String?
    let id: String?

    enum CodingKeys: String, CodingKey {
        case name = "Name"
        case id = "Id"
    }
}

struct JellyfinUserItemDataDTO: Decodable {
    let isFavorite: Bool?
    /// Оценка по шкале 0–10; без оценки Navidrome поле не присылает.
    let rating: Double?
    let playCount: Int?

    enum CodingKeys: String, CodingKey {
        case isFavorite = "IsFavorite"
        case rating = "Rating"
        case playCount = "PlayCount"
    }
}

enum ArtistListMerge {
    /// `/Artists` у Navidrome — только исполнители треков; артисты альбомов (Various Artists) — в `/Artists/AlbumArtists`.
    /// Объединяем по id, порядок — по `SortName`, без него — по имени.
    static func merge(_ trackArtists: [JellyfinItemDTO], _ albumArtists: [JellyfinItemDTO]) -> [JellyfinItemDTO] {
        var seen = Set<String>()
        let unique = (trackArtists + albumArtists).filter { item in
            guard let id = item.id else { return false }
            return seen.insert(id).inserted
        }
        return unique.sorted { sortKey($0).localizedStandardCompare(sortKey($1)) == .orderedAscending }
    }

    private static func sortKey(_ item: JellyfinItemDTO) -> String {
        item.sortName ?? item.name ?? ""
    }
}

enum ArtistTopTracks {
    static let limit = 5

    /// Свой топ по Jellyfin API: только прослушанные треки, ответ уже отсортирован сервером по `PlayCount`.
    /// Без прослушиваний топа нет — иначе вышел бы алфавит.
    static func played(_ items: [JellyfinItemDTO]) -> [JellyfinItemDTO] {
        Array(items.filter { ($0.userData?.playCount ?? 0) > 0 }.prefix(limit))
    }
}

struct JellyfinItemDTO: Decodable {
    let id: String?
    let parentID: String?
    let name: String?
    let type: String?
    let album: String?
    let albumID: String?
    let albumArtist: String?
    let artists: [String]?
    let albumArtists: [JellyfinItemLinkDTO]?
    let artistItems: [JellyfinItemLinkDTO]?
    let productionYear: Int?
    let premiereDate: String?
    let dateCreated: String?
    let overview: String?
    let genres: [String]?
    let indexNumber: Int?
    let parentIndexNumber: Int?
    let runTimeTicks: Int64?
    let userData: JellyfinUserItemDataDTO?
    let rootIsFavorite: Bool?
    let childCount: Int?
    let songCount: Int?
    let albumCount: Int?
    let mediaSources: [JellyfinMediaSourceDTO]?
    let imageTags: [String: String]?
    let sortName: String?

    enum CodingKeys: String, CodingKey {
        case id = "Id"
        case parentID = "ParentId"
        case imageTags = "ImageTags"
        case name = "Name"
        case sortName = "SortName"
        case type = "Type"
        case album = "Album"
        case albumID = "AlbumId"
        case albumArtist = "AlbumArtist"
        case artists = "Artists"
        case albumArtists = "AlbumArtists"
        case artistItems = "ArtistItems"
        case productionYear = "ProductionYear"
        case premiereDate = "PremiereDate"
        case dateCreated = "DateCreated"
        case overview = "Overview"
        case genres = "Genres"
        case indexNumber = "IndexNumber"
        case parentIndexNumber = "ParentIndexNumber"
        case runTimeTicks = "RunTimeTicks"
        case userData = "UserData"
        case rootIsFavorite = "IsFavorite"
        case childCount = "ChildCount"
        case songCount = "SongCount"
        case albumCount = "AlbumCount"
        case mediaSources = "MediaSources"
    }

    /// Признак избранного приходит в `UserData` (`UserItemDataDto`); корневой `IsFavorite` — запасной вариант.
    var isFavorite: Bool? { userData?.isFavorite ?? rootIsFavorite }

    /// Артист трека для показа: исполнители трека (`Artists`), а артист альбома — только запасной.
    /// В сборнике артист альбома — Various Artists, у треков свои исполнители.
    var trackArtistName: String? {
        if let names = artists?.filter({ !$0.isEmpty }), !names.isEmpty {
            return names.joined(separator: ", ")
        }
        return albumArtist
    }

    /// Артист трека для перехода: первый из `ArtistItems`, затем артист альбома.
    var trackArtistID: String? { artistItems?.first?.id ?? albumArtists?.first?.id }

    /// Оценка в звёздах из `UserData.Rating`.
    var ratingStars: Int { TrackRating.stars(fromServerRating: userData?.rating) }

    /// Хэш основной картинки: меняется, когда сервер её перерисовал (например, коллаж плейлиста).
    var primaryImageTag: String? { imageTags?["Primary"] }
}

struct JellyfinMediaSourceDTO: Decodable {
    let id: String?
    let container: String?
    let transcodingUrl: String?
    let supportsDirectPlay: Bool?
    let supportsDirectStream: Bool?
    let requiredHttpHeaders: [String: String?]?
    let mediaSourceId: String?

    enum CodingKeys: String, CodingKey {
        case id = "Id"
        case container = "Container"
        case transcodingUrl = "TranscodingUrl"
        case supportsDirectPlay = "SupportsDirectPlay"
        case supportsDirectStream = "SupportsDirectStream"
        case requiredHttpHeaders = "RequiredHttpHeaders"
        case mediaSourceId = "MediaSourceId"
    }
}

struct JellyfinPlaybackInfoResponse: Decodable {
    let mediaSources: [JellyfinMediaSourceDTO]?
    let playSessionID: String?

    enum CodingKeys: String, CodingKey {
        case mediaSources = "MediaSources"
        case playSessionID = "PlaySessionId"
    }
}

struct JellyfinPlaybackInfoRequest: Encodable {
    let userID: String
    let enableDirectPlay: Bool
    let enableDirectStream: Bool
    let enableTranscoding: Bool

    enum CodingKeys: String, CodingKey {
        case userID = "UserId"
        case enableDirectPlay = "EnableDirectPlay"
        case enableDirectStream = "EnableDirectStream"
        case enableTranscoding = "EnableTranscoding"
    }
}

struct JellyfinPlaybackReportStart: Encodable {
    let itemID: String
    let playSessionID: String?
    let mediaSourceID: String?
    let positionTicks: Int64
    let isPaused: Bool
    let playMethod: String

    enum CodingKeys: String, CodingKey {
        case itemID = "ItemId"
        case playSessionID = "PlaySessionId"
        case mediaSourceID = "MediaSourceId"
        case positionTicks = "PositionTicks"
        case isPaused = "IsPaused"
        case playMethod = "PlayMethod"
    }
}

struct JellyfinPlaybackReportProgress: Encodable {
    let itemID: String
    let playSessionID: String?
    let mediaSourceID: String?
    let positionTicks: Int64
    let isPaused: Bool
    let canSeek: Bool

    enum CodingKeys: String, CodingKey {
        case itemID = "ItemId"
        case playSessionID = "PlaySessionId"
        case mediaSourceID = "MediaSourceId"
        case positionTicks = "PositionTicks"
        case isPaused = "IsPaused"
        case canSeek = "CanSeek"
    }
}

struct JellyfinPlaybackReportStop: Encodable {
    let itemID: String
    let playSessionID: String?
    let mediaSourceID: String?
    let positionTicks: Int64
    let failed: Bool

    enum CodingKeys: String, CodingKey {
        case itemID = "ItemId"
        case playSessionID = "PlaySessionId"
        case mediaSourceID = "MediaSourceId"
        case positionTicks = "PositionTicks"
        case failed = "Failed"
    }
}

struct EmptyBody: Encodable {}

/// Тело `POST /UserItems/{id}/UserData`: меняется только оценка, остальные поля `UserData` не трогаем.
struct JellyfinUserRatingUpdate: Encodable {
    let rating: Int

    enum CodingKeys: String, CodingKey {
        case rating = "Rating"
    }
}
