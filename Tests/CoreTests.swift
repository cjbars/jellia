import Foundation

@main
private enum CoreTestRunner {
    static func main() {
        var results = TestResults()

        check(PlaybackTime.ticks(from: .nan) == 0, "NaN is rejected", results: &results)
        check(PlaybackTime.ticks(from: .infinity) == 0, "infinity is rejected", results: &results)
        check(PlaybackTime.ticks(from: -.infinity) == 0, "negative infinity is rejected", results: &results)
        check(PlaybackTime.ticks(from: -1) == 0, "negative time is rejected", results: &results)
        check(PlaybackTime.ticks(from: 1) == 10_000_000, "seconds convert to ticks", results: &results)
        check(PlaybackTime.ticks(from: 1.5) == 15_000_000, "fractional seconds convert to ticks", results: &results)

        let first = track(id: "local-a", itemID: "remote")
        let sameRemote = track(id: "local-b", itemID: "remote")
        check(first.matches(sameRemote), "track identity prefers Jellyfin item ID", results: &results)

        let localFirst = track(id: "local-a", itemID: nil)
        let localSecond = track(id: "local-b", itemID: nil)
        check(!localFirst.matches(localSecond), "track identity requires Jellyfin IDs", results: &results)

        let differentRemote = track(id: "local-c", itemID: "other-remote")
        check(!first.matches(differentRemote), "different Jellyfin IDs are different tracks", results: &results)

        let queue = [
            track(id: "queue-a", itemID: "remote-a"),
            track(id: "queue-b", itemID: "remote-b")
        ]
        check(PlaybackQueueState.currentIndex(in: queue, for: queue[1]) == 1, "queue finds current track by ID", results: &results)
        check(PlaybackQueueState.currentIndex(in: queue, for: track(id: "outside", itemID: "outside-remote")) == nil, "queue ignores external current track", results: &results)
        check(PlaybackQueueState.nextIndex(in: queue, from: 0, wrapping: false) == 1, "queue advances to next track", results: &results)
        check(PlaybackQueueState.nextIndex(in: queue, from: 1, wrapping: false) == nil, "queue stops at end without repeat", results: &results)
        check(PlaybackQueueState.previousIndex(in: queue, from: 0, wrapping: true) == 1, "queue wraps to previous track", results: &results)

        let artworkTrack = track(id: "track-local", itemID: "track-remote")
        check(ArtworkReference.itemID(for: artworkTrack) == "track-remote", "artwork uses track Jellyfin ID", results: &results)
        var albumArtworkTrack = artworkTrack
        albumArtworkTrack.albumID = "album-remote"
        check(ArtworkReference.itemID(for: albumArtworkTrack) == "album-remote", "artwork prefers album Jellyfin ID", results: &results)
        check(ArtworkReference.cacheKey(itemID: "album-remote", maxWidth: 2) == "album-remote-w64", "artwork cache width has a lower bound", results: &results)

        let session = JellyfinSession(serverURL: URL(string: "https://jellyfin.local")!, userID: "user-id", userName: "user", accessToken: "token", deviceID: "device")
        let encodedSession = try? SessionCodec.encode(session)
        check(encodedSession.flatMap(SessionCodec.decode)?.accessToken == "token", "session codec round-trips auth data", results: &results)
        check(SessionCodec.decode("not-json") == nil, "session codec rejects invalid data", results: &results)

        check(ServerVersion("12.0.0")?.major == 12, "server version parses major", results: &results)
        check(ServerVersion("10.9")?.patch == 0, "server version fills missing components", results: &results)
        check(ServerVersion("10.10.0-rc1")?.minor == 10, "server version ignores prerelease suffix", results: &results)
        check(ServerVersion("")  == nil, "server version rejects empty string", results: &results)
        check(ServerVersion("dev") == nil, "server version rejects non-numeric string", results: &results)

        let prefixedServer = URL(string: "http://10.0.0.5:4533/jellyfin")!
        check(
            ServerURL.resolve("/Audio/x/universal?static=true&api_key=a%2Bb", against: prefixedServer)?.absoluteString
                == "http://10.0.0.5:4533/jellyfin/Audio/x/universal?static=true&api_key=a%2Bb",
            "server-relative path keeps server base path",
            results: &results
        )
        check(
            ServerURL.resolve("/Audio/x/universal", against: URL(string: "http://host:8096/")!)?.absoluteString == "http://host:8096/Audio/x/universal",
            "server-relative path joins root server without double slash",
            results: &results
        )
        check(
            ServerURL.resolve("Audio/x/stream", against: URL(string: "https://host/jf/")!)?.absoluteString == "https://host/jf/Audio/x/stream",
            "relative path joins server base path",
            results: &results
        )
        check(
            ServerURL.resolve("https://cdn.example/a.mp3", against: prefixedServer)?.absoluteString == "https://cdn.example/a.mp3",
            "absolute stream URL is used as is",
            results: &results
        )
        func candidates(_ input: String) -> [String] {
            ServerURL.candidates(for: input).map(\.absoluteString)
        }
        check(
            candidates("10.0.0.5:4533") == ["http://10.0.0.5:4533", "http://10.0.0.5:4533/jellyfin"],
            "bare local address tries root, then /jellyfin over http",
            results: &results
        )
        check(
            candidates("http://10.0.0.5:4533/app/#/album/x/show") == ["http://10.0.0.5:4533", "http://10.0.0.5:4533/jellyfin"],
            "Navidrome web UI address drops /app and fragment",
            results: &results
        )
        check(
            candidates("http://host:8096/web/index.html#!/home.html") == ["http://host:8096", "http://host:8096/jellyfin"],
            "Jellyfin web UI address drops /web/index.html and fragment",
            results: &results
        )
        check(
            candidates("https://music.example.com/jellyfin/") == ["https://music.example.com/jellyfin"],
            "explicit /jellyfin is the only candidate",
            results: &results
        )
        check(
            candidates("https://example.com/music/app?x=1") == ["https://example.com/music", "https://example.com/music/jellyfin"],
            "base path survives, query and /app are dropped",
            results: &results
        )
        check(
            candidates("music.example.com").first == "https://music.example.com",
            "public host without scheme uses https",
            results: &results
        )
        check(candidates("  ").isEmpty, "blank address has no candidates", results: &results)
        check(AuthorizationField.encode("Денис's \"Mac\" mini") == "%D0%94%D0%B5%D0%BD%D0%B8%D1%81%27s%20%22Mac%22%20mini", "device name is percent-encoded", results: &results)
        check(AuthorizationField.encode("a+b") == "a%2Bb", "plus in device name survives form decoding", results: &results)
        check(HTTPRetry.delay(retryAfter: "5") == 5, "retry delay uses Retry-After seconds", results: &results)
        check(HTTPRetry.delay(retryAfter: nil) == 2, "retry delay falls back without header", results: &results)
        check(HTTPRetry.delay(retryAfter: "Wed, 21 Oct 2026 07:28:00 GMT") == 2, "retry delay falls back on HTTP date", results: &results)
        check(HTTPRetry.delay(retryAfter: "3600") == 30, "retry delay is capped", results: &results)
        check(HTTPRetry.delay(retryAfter: "0") == 1, "retry delay has a lower bound", results: &results)
        if let older = ServerVersion("10.11.11"), let newer = ServerVersion("12.0.0") {
            check(older < newer, "server versions compare numerically", results: &results)
            check(ServerVersion("10.9.0")! < older, "server versions compare by minor", results: &results)
        } else {
            check(false, "server versions parse for comparison", results: &results)
        }

        var sessionWithServer = session
        sessionWithServer.server = JellyfinServerInfo(
            name: "media",
            productName: "Jellyfin Server",
            version: ServerVersion("12.0.0"),
            rawVersion: "12.0.0"
        )
        let restoredServer = (try? SessionCodec.encode(sessionWithServer)).flatMap(SessionCodec.decode)?.server
        check(restoredServer?.version == ServerVersion("12.0.0"), "session codec round-trips server version", results: &results)
        check(restoredServer?.displayText == "media — Jellyfin Server 12.0.0", "server info renders display text", results: &results)

        check(sessionWithServer.server?.isVerifiedVersion == true, "12.0.0 is a verified server version", results: &results)
        var oldServer = sessionWithServer.server
        oldServer?.version = ServerVersion("10.9.0")
        check(oldServer?.isVerifiedVersion == false, "10.9.0 is below the verified range", results: &results)
        check(JellyfinServerInfo(name: nil, productName: nil, version: nil, rawVersion: "dev").isVerifiedVersion == nil, "unparsed version has no verdict", results: &results)

        let legacySessionJSON = #"{"serverURL":"https://jellyfin.local","userID":"user-id","userName":"user","accessToken":"token","deviceID":"device"}"#
        check(SessionCodec.decode(legacySessionJSON)?.server == nil, "session codec reads sessions saved without server info", results: &results)

        let artists = [
            Artist(id: "artist-a", itemID: "artist-remote-a", name: "A", genre: "Music", songCount: 0),
            Artist(id: "artist-b", itemID: "artist-remote-b", name: "B", genre: "Music", songCount: 0)
        ]
        let projectedArtists = LibraryProjection.artists(artists, applying: ["artist-remote-b": 12])
        check(projectedArtists[1].songCount == 12 && projectedArtists[0].songCount == 0, "library projection applies counts by ID", results: &results)
        check(LibraryProjection.artistIndexByID(projectedArtists)["artist-remote-b"] == 1, "library projection indexes artists by ID", results: &results)

        let legacyArtistJSON = Data(#"{"id":"artist","itemID":"remote","name":"Artist","genre":"Music","trackCount":4}"#.utf8)
        let legacyArtist = try? JSONDecoder().decode(Artist.self, from: legacyArtistJSON)
        check(legacyArtist?.songCount == 4, "legacy artist cache preserves song count", results: &results)

        let album = Album(
            id: "album-local",
            itemID: "album-remote",
            title: "Album",
            artist: "Artist",
            year: 2023,
            releaseDate: "2023-12-24T00:00:00Z",
            trackCount: 10,
            durationText: "40m"
        )
        check(album.itemID == "album-remote", "album keeps Jellyfin item ID", results: &results)
        let albumRoute = LibraryRoute.album(album)
        check(albumRoute.itemID == "album-remote", "album navigation keeps Jellyfin item ID", results: &results)

        let artist = Artist(id: "artist-local", itemID: "artist-remote", name: "Artist", genre: "Music", songCount: 10)
        check(LibraryRoute.artist(artist).itemID == "artist-remote", "artist navigation keeps Jellyfin item ID", results: &results)

        let playlist = Playlist(id: "playlist-local", itemID: "playlist-remote", name: "Playlist", trackCount: 10, durationText: "40m")
        check(LibraryRoute.playlist(playlist).itemID == "playlist-remote", "playlist navigation keeps Jellyfin item ID", results: &results)
        check(album.releaseText(format: .year) == "2023", "year date format", results: &results)
        check(album.releaseText(format: .monthAndYear) != "2023", "month and year date format", results: &results)
        check(album.releaseText(format: .fullDate) != "2023", "full date format", results: &results)
        check(DateDisplayFormat.allCases.count == 3, "three date formats are available", results: &results)

        let itemWithUserData = Data(#"{"Id":"track","Name":"Track","UserData":{"IsFavorite":true}}"#.utf8)
        let decodedUserData = try? JSONDecoder().decode(JellyfinItemDTO.self, from: itemWithUserData)
        check(decodedUserData?.isFavorite == true, "item DTO reads favorite flag from UserData", results: &results)

        let itemWithoutFavorite = Data(#"{"Id":"track","Name":"Track","UserData":{"PlayCount":2}}"#.utf8)
        let decodedNoFavorite = try? JSONDecoder().decode(JellyfinItemDTO.self, from: itemWithoutFavorite)
        check(decodedNoFavorite?.isFavorite == nil, "item DTO keeps favorite flag empty without UserData value", results: &results)
        check(decodedNoFavorite?.ratingStars == 0, "item DTO without Rating has no stars", results: &results)

        let ratedItem = Data(#"{"Id":"track","Name":"Track","UserData":{"Rating":8,"IsFavorite":false}}"#.utf8)
        check((try? JSONDecoder().decode(JellyfinItemDTO.self, from: ratedItem))?.ratingStars == 4, "item DTO reads stars from UserData.Rating", results: &results)

        check(TrackRating.stars(fromServerRating: 10) == 5, "rating 10 is five stars", results: &results)
        check(TrackRating.stars(fromServerRating: 7) == 4, "odd rating rounds to nearest star", results: &results)
        check(TrackRating.stars(fromServerRating: 0.5) == 1, "non-zero rating keeps at least one star", results: &results)
        check(TrackRating.stars(fromServerRating: 0) == 0 && TrackRating.stars(fromServerRating: nil) == 0, "missing rating is zero stars", results: &results)
        check(TrackRating.stars(fromServerRating: 100) == 5, "out-of-range rating is capped", results: &results)
        check(TrackRating.serverRating(stars: 3) == 6, "stars convert to server rating", results: &results)
        check(TrackRating.stars(afterClicking: 3, current: 3) == 0, "clicking current rating clears it", results: &results)
        check(TrackRating.stars(afterClicking: 5, current: 3) == 5, "clicking another star sets it", results: &results)

        let taggedPlaylistItem = Data(#"{"Id":"pl","Name":"P","ImageTags":{"Primary":"0a1b2c3d4e5f6789"}}"#.utf8)
        check((try? JSONDecoder().decode(JellyfinItemDTO.self, from: taggedPlaylistItem))?.primaryImageTag == "0a1b2c3d4e5f6789", "item DTO reads primary image tag", results: &results)

        let taggedPlaylist = Playlist(id: "pl", itemID: "pl-remote", name: "P", trackCount: 1, durationText: "1:00", imageTag: "0a1b2c3d4e5f6789")
        check(taggedPlaylist.artworkKey == "pl-remote-t0a1b2c3d4e5f6789", "playlist artwork key includes image tag", results: &results)
        var retaggedPlaylist = taggedPlaylist
        retaggedPlaylist.imageTag = "ffff"
        check(retaggedPlaylist.artworkKey != taggedPlaylist.artworkKey, "new image tag gives new artwork key", results: &results)
        check(Playlist(id: "pl", itemID: "pl-remote", name: "P", trackCount: 1, durationText: "1:00").artworkKey == nil, "playlist without image tag has no artwork", results: &results)
        check(ArtworkReference.taggedID(itemID: "pl", imageTag: "../a b") == "pl-tab", "image tag is sanitized for file names", results: &results)

        let legacyPlaylistJSON = Data(#"{"id":"pl","itemID":"pl","name":"P","trackCount":1,"durationText":"1:00"}"#.utf8)
        check((try? JSONDecoder().decode(Playlist.self, from: legacyPlaylistJSON))?.imageTag == nil, "cached playlist without image tag still decodes", results: &results)

        let legacyTrackJSON = Data(#"{"id":"t","title":"T","artist":"A","album":"B","duration":1,"isFavorite":false}"#.utf8)
        check((try? JSONDecoder().decode(Track.self, from: legacyTrackJSON))?.rating == nil, "cached track without rating still decodes", results: &results)

        let itemWithRootFavorite = Data(#"{"Id":"track","Name":"Track","IsFavorite":true}"#.utf8)
        let decodedRootFavorite = try? JSONDecoder().decode(JellyfinItemDTO.self, from: itemWithRootFavorite)
        check(decodedRootFavorite?.isFavorite == true, "item DTO falls back to root favorite flag", results: &results)

        let itemFavoriteConflict = Data(#"{"Id":"track","Name":"Track","IsFavorite":true,"UserData":{"IsFavorite":false}}"#.utf8)
        let decodedConflict = try? JSONDecoder().decode(JellyfinItemDTO.self, from: itemFavoriteConflict)
        check(decodedConflict?.isFavorite == false, "item DTO prefers UserData over root favorite flag", results: &results)

        let compilationTrack = Data(#"{"Id":"t","Name":"T","AlbumArtist":"Various Artists","AlbumArtists":[{"Name":"Various Artists","Id":"va"}],"Artists":["Chronos","Pulsarum"],"ArtistItems":[{"Name":"Chronos","Id":"chronos"},{"Name":"Pulsarum","Id":"pulsarum"}]}"#.utf8)
        let decodedCompilation = try? JSONDecoder().decode(JellyfinItemDTO.self, from: compilationTrack)
        check(decodedCompilation?.trackArtistName == "Chronos, Pulsarum", "compilation track shows its own artists", results: &results)
        check(decodedCompilation?.trackArtistID == "chronos", "compilation track links to its own artist", results: &results)

        let albumArtistOnlyTrack = Data(#"{"Id":"t","Name":"T","AlbumArtist":"Band","AlbumArtists":[{"Name":"Band","Id":"band"}],"Artists":[]}"#.utf8)
        let decodedAlbumArtistOnly = try? JSONDecoder().decode(JellyfinItemDTO.self, from: albumArtistOnlyTrack)
        check(decodedAlbumArtistOnly?.trackArtistName == "Band", "track without artists falls back to album artist", results: &results)
        check(decodedAlbumArtistOnly?.trackArtistID == "band", "track without artist items links to album artist", results: &results)

        subsonicChecks(results: &results)

        let topItems = Data(#"{"Items":[{"Id":"a","Name":"A","UserData":{"PlayCount":7}},{"Id":"b","Name":"B","UserData":{"PlayCount":2}},{"Id":"c","Name":"C","UserData":{"PlayCount":0}},{"Id":"d","Name":"D"}]}"#.utf8)
        let decodedTop = (try? JSONDecoder().decode(JellyfinItemsResponse.self, from: topItems))?.items ?? []
        check(ArtistTopTracks.played(decodedTop).compactMap(\.id) == ["a", "b"], "jellyfin top keeps only played tracks", results: &results)

        let topSongs = Data(#"{"subsonic-response":{"status":"ok","topSongs":{"song":[{"id":"s1","title":"One","artistId":"ar1"},{"id":"s2","title":"Namesake","artistId":"ar2"},{"id":"s3","title":"Two","artistId":"ar1"}]}}}"#.utf8)
        let decodedTopSongs = (try? SubsonicResponse.decodeChecked(topSongs))?.topSongs?.song ?? []
        check(SubsonicMapper.topTracks(from: decodedTopSongs, artistID: "ar1").map(\.id) == ["s1", "s3"], "subsonic top drops namesake artists by id", results: &results)

        check(LocalNetworkAccess.isBlocked(code: .notConnectedToInternet, host: "10.0.0.5"), "local network block is recognised for a LAN host", results: &results)
        check(!LocalNetworkAccess.isBlocked(code: .notConnectedToInternet, host: "music.example.com"), "offline public host is not a local network block", results: &results)
        check(!LocalNetworkAccess.isBlocked(code: .timedOut, host: "10.0.0.5"), "timeout to a LAN host is not a local network block", results: &results)

        let manyIDs = (0..<20).map { "x\($0)" }
        check(
            SimilarItems.distinct(["self", "a", "a", "", "b"] + manyIDs, excluding: "self", id: { $0 }).prefix(3) == ["a", "b", "x0"],
            "similar drops self, duplicates and empty ids in server order",
            results: &results
        )
        check(SimilarItems.distinct(manyIDs, excluding: "self", id: { $0 }).count == SimilarItems.limit, "similar is capped at limit", results: &results)

        let artistInfo = Data(#"{"subsonic-response":{"status":"ok","artistInfo2":{"similarArtist":[{"id":"ar2","name":"In Library"},{"name":"Not In Library"},{"id":"ar1","name":"Self"}]}}}"#.utf8)
        let decodedInfo = (try? SubsonicResponse.decodeChecked(artistInfo))?.artistInfo2
        check(SubsonicMapper.similarArtists(from: decodedInfo, artistID: "ar1").map(\.id) == ["ar2"], "subsonic similar artists keep only library artists by id", results: &results)

        let similarSongs = Data(#"{"subsonic-response":{"status":"ok","similarSongs":{"song":[{"id":"s1","title":"Own","album":"Self","albumId":"al1"},{"id":"s2","title":"A","album":"Other","albumId":"al2","artist":"B","artistId":"ar2"},{"id":"s3","title":"A2","album":"Other","albumId":"al2"},{"id":"s4","title":"C","album":"Third","albumId":"al3"}]}}}"#.utf8)
        let decodedSimilar = (try? SubsonicResponse.decodeChecked(similarSongs))?.similarSongs?.song ?? []
        let similarAlbums = SubsonicMapper.similarAlbums(from: decodedSimilar, albumID: "al1")
        check(similarAlbums.map(\.id) == ["al2", "al3"], "subsonic similar albums come from similar songs, once each, without self", results: &results)
        check(similarAlbums.first?.artistID == "ar2", "subsonic similar album links artist by id", results: &results)

        let trackArtistsJSON = Data(#"{"Items":[{"Id":"abba","Name":"ABBA"},{"Id":"beatles","Name":"The Beatles","SortName":"Beatles"}]}"#.utf8)
        let albumArtistsJSON = Data(#"{"Items":[{"Id":"abba","Name":"ABBA"},{"Id":"va","Name":"Various Artists"}]}"#.utf8)
        let trackArtists = (try? JSONDecoder().decode(JellyfinItemsResponse.self, from: trackArtistsJSON))?.items ?? []
        let albumOnlyArtists = (try? JSONDecoder().decode(JellyfinItemsResponse.self, from: albumArtistsJSON))?.items ?? []
        check(
            ArtistListMerge.merge(trackArtists, albumOnlyArtists).compactMap(\.id) == ["abba", "beatles", "va"],
            "artist list adds album artists once, sorted by SortName",
            results: &results
        )

        let ratedAlbumJSON = Data(#"{"subsonic-response":{"status":"ok","album":{"id":"al1","name":"A","userRating":4,"songCount":1}}}"#.utf8)
        let ratedAlbum = (try? SubsonicResponse.decodeChecked(ratedAlbumJSON))?.album.flatMap(SubsonicMapper.album(from:))
        check(ratedAlbum?.rating == 4, "subsonic album reads userRating", results: &results)

        let legacyAlbumJSON = Data(#"{"id":"al","title":"A","artist":"B","trackCount":1,"durationText":"1:00"}"#.utf8)
        check((try? JSONDecoder().decode(Album.self, from: legacyAlbumJSON))?.rating == nil, "cached album without rating still decodes", results: &results)

        let reportLog = playbackReportScenario()
        let expectedReportLog = [
            "start a", "progress a 15", "progress a 70 paused",
            "stop a 130", "start b",
            "stop b 200", "start c",
            "stop c 40",
            "start d", "progress d 30", "stop d 30", "start e"
        ]
        check(reportLog == expectedReportLog, "every playback start gets exactly one stop report", results: &results)
        if reportLog != expectedReportLog {
            print("  got: \(reportLog)")
        }

        guard results.failures == 0 else {
            print("Core tests failed: \(results.failures)")
            exit(EXIT_FAILURE)
        }
        print("Core tests passed: \(results.total)")
    }

    private struct TestResults {
        var total = 0
        var failures = 0
    }

    private static func check(_ condition: Bool, _ name: String, results: inout TestResults) {
        results.total += 1
        if !condition {
            results.failures += 1
            print("FAIL: \(name)")
        }
    }

    /// Subsonic: токен, адреса, разбор ответов и маппинг в модели.
    private static func subsonicChecks(results: inout TestResults) {
        check(SubsonicAuth.token(password: "sesame", salt: "c19b2d") == "26719a1196d2a940705a59634eb18eab", "subsonic token matches the spec example", results: &results)
        check(SubsonicAuth.makeSalt().count == 16, "subsonic salt is 16 hex characters", results: &results)

        let items = SubsonicAuth.queryItems(username: "joe", password: "sesame", salt: "c19b2d", client: "Jellia", json: true)
        check(items.map(\.name) == ["u", "t", "s", "v", "c", "f"], "subsonic auth query has all parameters", results: &results)
        check(items.first { $0.name == "v" }?.value == "1.16.1", "subsonic auth query uses API 1.16.1", results: &results)
        check(!SubsonicAuth.queryItems(username: "joe", password: "p", salt: "s", client: "Jellia", json: false).contains { $0.name == "f" }, "binary subsonic URLs have no format parameter", results: &results)

        let requestURL = SubsonicRequest.url(
            baseURL: URL(string: "http://host:4533/base")!,
            method: "search3",
            queryItems: [URLQueryItem(name: "query", value: "a+b &c")]
        )
        check(requestURL?.absoluteString == "http://host:4533/base/rest/search3?query=a%2Bb%20%26c", "subsonic URL encodes query values fully", results: &results)

        check(SubsonicScrobble.shouldSubmit(position: 100, duration: 200, failed: false), "scrobble counts half of the track", results: &results)
        check(!SubsonicScrobble.shouldSubmit(position: 99, duration: 200, failed: false), "scrobble ignores less than half", results: &results)
        check(SubsonicScrobble.shouldSubmit(position: 240, duration: 1_000, failed: false), "scrobble counts four minutes of a long track", results: &results)
        check(!SubsonicScrobble.shouldSubmit(position: 200, duration: 200, failed: true), "scrobble ignores failed playback", results: &results)

        let ok = Data(#"{"subsonic-response":{"status":"ok","version":"1.16.1","type":"navidrome","serverVersion":"0.64.2 (abc)","openSubsonic":true}}"#.utf8)
        let okResponse = try? SubsonicResponse.decodeChecked(ok)
        check(okResponse?.status == "ok", "subsonic ok response decodes", results: &results)
        let info = okResponse.map(SubsonicMapper.serverInfo(from:))
        check(info?.productName == "Navidrome" && info?.rawVersion == "0.64.2 (abc)" && info?.version == nil, "subsonic server info skips Jellyfin version check", results: &results)

        let failed = Data(#"{"subsonic-response":{"status":"failed","version":"1.16.1","error":{"code":40,"message":"Wrong username or password"}}}"#.utf8)
        do {
            _ = try SubsonicResponse.decodeChecked(failed)
            check(false, "subsonic failed response throws", results: &results)
        } catch let error as SubsonicError {
            check(error.errorDescription == "The server rejected the login. Check username and password.", "subsonic code 40 gives a login message", results: &results)
            if case let .api(code, message) = error {
                check(code == 40 && message == "Wrong username or password", "subsonic failed response keeps code and message", results: &results)
            }
        } catch {
            check(false, "subsonic failed response throws SubsonicError", results: &results)
        }
        check((try? SubsonicResponse.parse(failed))?.status == "failed", "subsonic failed response still parses without check", results: &results)
        check((try? SubsonicResponse.parse(Data("<html></html>".utf8))) == nil, "non-subsonic body is rejected", results: &results)

        let songJSON = Data(#"{"subsonic-response":{"status":"ok","version":"1.16.1","album":{"id":"al1","name":"Album","artist":"Band","artistId":"ar1","coverArt":"al-al1","songCount":2,"duration":3700,"year":2020,"genre":"Rock","created":"2020-01-02T03:04:05Z","song":[{"id":"s1","parent":"al1","title":"One","album":"Album","artist":"Guest","albumId":"al1","artistId":"ar2","track":1,"discNumber":2,"duration":185,"coverArt":"mf-s1","starred":"2024-05-01T10:00:00Z","userRating":4},{"id":"s2","title":"Two","duration":60}]}}}"#.utf8)
        let albumResponse = try? SubsonicResponse.decodeChecked(songJSON)
        let songs = (albumResponse?.album?.song ?? []).compactMap { SubsonicMapper.track(from: $0, albumCoverArt: albumResponse?.album?.coverArt) }
        check(songs.count == 2, "subsonic album decodes its songs", results: &results)
        check(songs.first?.isFavorite == true && songs.first?.rating == 4, "subsonic song takes favorite from starred and stars from userRating", results: &results)
        check(songs.first?.coverArt == "al-al1", "subsonic album tracks share the album cover art", results: &results)
        check(songs.first?.artist == "Guest" && songs.first?.artistID == "ar2" && songs.first?.albumID == "al1", "subsonic song keeps its own artist and IDs", results: &results)
        check(songs.first?.trackNumber == 1 && songs.first?.discNumber == 2 && songs.first?.duration == 185, "subsonic song keeps position and duration", results: &results)
        check(songs.last?.isFavorite == false && songs.last?.rating == 0, "subsonic song without starred and userRating is plain", results: &results)
        let standaloneSong = albumResponse?.album?.song?.first.flatMap { SubsonicMapper.track(from: $0) }
        check(standaloneSong?.coverArt == "mf-s1", "subsonic song uses its own coverArt outside an album", results: &results)
        let mappedAlbum = albumResponse?.album.flatMap(SubsonicMapper.album(from:))
        check(mappedAlbum?.itemID == "al1" && mappedAlbum?.artistID == "ar1" && mappedAlbum?.coverArt == "al-al1", "subsonic album maps IDs and cover art", results: &results)
        check(mappedAlbum?.year == 2020 && mappedAlbum?.genres == ["Rock"] && mappedAlbum?.trackCount == 2 && mappedAlbum?.durationText == "1h 1m", "subsonic album maps year, genre, count and duration", results: &results)

        let artistsJSON = Data(#"{"subsonic-response":{"status":"ok","version":"1.16.1","artists":{"ignoredArticles":"The","index":[{"name":"A","artist":[{"id":"ar1","name":"Alpha","coverArt":"ar-ar1","albumCount":2}]},{"name":"B","artist":[{"id":"ar2","name":"Beta","albumCount":1}]}]}}}"#.utf8)
        let mappedArtists = SubsonicMapper.artists(from: (try? SubsonicResponse.decodeChecked(artistsJSON))?.artists)
        check(mappedArtists.map(\.itemID) == ["ar1", "ar2"], "subsonic artists flatten the index", results: &results)
        check(mappedArtists.first?.coverArt == "ar-ar1" && mappedArtists.first?.songCount == -1, "subsonic artist keeps cover art and unknown song count", results: &results)

        let artistJSON = Data(#"{"subsonic-response":{"status":"ok","version":"1.16.1","artist":{"id":"ar1","name":"Alpha","album":[{"id":"a","name":"A","artistId":"ar1","songCount":10},{"id":"b","name":"B","artistId":"ar1","songCount":5}]}}}"#.utf8)
        let artistAlbums = (try? SubsonicResponse.decodeChecked(artistJSON))?.artist?.album ?? []
        check(artistAlbums.count == 2, "subsonic artist decodes its albums", results: &results)
        check(SubsonicMapper.songCounts(byArtistIn: artistAlbums) == ["ar1": 15], "subsonic song count sums albums of an artist", results: &results)

        let playlistJSON = Data(#"{"subsonic-response":{"status":"ok","version":"1.16.1","playlists":{"playlist":[{"id":"pl1","name":"Mix","songCount":3,"duration":600,"coverArt":"pl-pl1"},{"id":"pl2","name":"Empty","songCount":0}]}}}"#.utf8)
        let playlists = ((try? SubsonicResponse.decodeChecked(playlistJSON))?.playlists?.playlist ?? []).compactMap(SubsonicMapper.playlist(from:))
        check(playlists.first?.imageTag == "pl-pl1" && playlists.first?.durationText == "10m", "subsonic playlist keeps cover art as image tag", results: &results)
        check(playlists.last?.artworkKey == nil, "subsonic playlist without cover art has no artwork", results: &results)

        let emptySearch = Data(#"{"subsonic-response":{"status":"ok","version":"1.16.1","searchResult3":{}}}"#.utf8)
        check((try? SubsonicResponse.decodeChecked(emptySearch))?.searchResult3?.song == nil, "empty subsonic search decodes", results: &results)

        check(ArtworkReference.cacheKey(itemID: "x", maxWidth: 512, api: .subsonic) == "sub-x-w512", "subsonic artwork key has a prefix", results: &results)
        check(ArtworkReference.cacheKey(itemID: "x", maxWidth: 512) == "x-w512", "jellyfin artwork key is unchanged", results: &results)

        let oldSession = Data(#"{"serverURL":"https://jellyfin.local","userID":"u","userName":"n","accessToken":"t","deviceID":"d"}"#.utf8)
        let decodedOld = try? JSONDecoder().decode(JellyfinSession.self, from: oldSession)
        check(decodedOld?.apiKind == .jellyfin && decodedOld?.password == nil, "session without API kind reads as Jellyfin", results: &results)
        let subsonicSession = JellyfinSession(serverURL: URL(string: "https://nd.local")!, userID: "u", userName: "u", accessToken: "t", deviceID: "d", apiKind: .subsonic, password: "pw")
        let reloaded = (try? SessionCodec.encode(subsonicSession)).flatMap(SessionCodec.decode)
        check(reloaded?.apiKind == .subsonic && reloaded?.password == "pw", "subsonic session round-trips API kind and password", results: &results)
        let jellyfinJSON = (try? SessionCodec.encode(JellyfinSession(serverURL: URL(string: "https://j.local")!, userID: "u", userName: "u", accessToken: "t", deviceID: "d"))) ?? ""
        check(!jellyfinJSON.contains("password"), "jellyfin session stores no password", results: &results)
    }

    /// Отчёты серверу на типичных переходах плеера.
    private static func playbackReportScenario() -> [String] {
        var ledger = PlaybackReportLedger()
        var log: [String] = []
        func start(_ itemID: String) {
            let context = PlaybackContext(streamURL: URL(string: "https://jellyfin.local/\(itemID)")!, itemID: itemID, playSessionID: nil, mediaSourceID: nil, duration: 200)
            log += ledger.start(track: track(id: "local-\(itemID)", itemID: itemID), context: context).map(describe)
        }
        func progress(_ position: TimeInterval, paused: Bool = false) {
            log += ledger.progress(at: position, isPaused: paused).map(describe)
        }
        func finish(_ position: TimeInterval) {
            log += ledger.finish(at: position).map(describe)
        }

        start("a")
        progress(15)
        progress(70, paused: true)
        finish(130)  // «Далее» за половиной трека
        start("b")
        finish(200)  // конец трека, автопереход
        start("c")
        finish(40)   // «Стоп»
        finish(0)    // повторная остановка — второго Stopped нет
        progress(5)  // после остановки — без отчёта
        start("d")
        progress(30)
        start("e")   // старт без явного закрытия прежнего
        return log
    }

    private static func describe(_ report: PlaybackReport) -> String {
        switch report {
        case let .started(_, context):
            "start \(context.itemID)"
        case let .progress(_, context, position, isPaused):
            "progress \(context.itemID) \(Int(position))" + (isPaused ? " paused" : "")
        case let .stopped(_, context, position):
            "stop \(context.itemID) \(Int(position))"
        }
    }

    private static func track(id: String, itemID: String?) -> Track {
        Track(
            id: id,
            itemID: itemID,
            title: "Track",
            artist: "Artist",
            album: "Album",
            duration: 120,
            isFavorite: false
        )
    }
}
