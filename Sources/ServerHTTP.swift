import Foundation

/// Чистые функции для адресов и заголовков сервера; покрыты тестами ядра.
enum ServerURL {
    /// Склеивает адрес из ответа сервера (например, `TranscodingUrl`) с адресом сервера.
    /// Путь от корня дописывается к пути базы, а не заменяет его, — так делают jellyfin-web и Finamp.
    /// Разрешение по RFC 3986 теряет путь базы: `…:4533/jellyfin` + `/Audio/…` дало бы `…:4533/Audio/…`.
    static func resolve(_ value: String, against baseURL: URL) -> URL? {
        if let url = URL(string: value), url.scheme != nil {
            return url
        }
        guard var components = URLComponents(url: baseURL, resolvingAgainstBaseURL: false),
              let relative = URLComponents(string: value)
        else {
            return nil
        }
        var basePath = components.percentEncodedPath
        while basePath.hasSuffix("/") {
            basePath.removeLast()
        }
        let path = relative.percentEncodedPath
        components.percentEncodedPath = basePath + (path.hasPrefix("/") ? path : "/" + path)
        components.percentEncodedQuery = relative.percentEncodedQuery
        components.percentEncodedFragment = nil
        return components.url
    }

    /// Хвосты веб-интерфейса: `/app` у Navidrome, `/web` у Jellyfin. Их приносит адрес, скопированный из браузера.
    private static let webUISegments: Set<String> = ["app", "web"]
    /// Путь, по которому Navidrome отдаёт Jellyfin API.
    private static let navidromeAPISegment = "jellyfin"

    /// Адреса, по которым ищем Jellyfin API, в порядке проверки.
    ///
    /// От введённого адреса отрезаются запрос, `#…` и хвост веб-интерфейса, затем пробуются
    /// сам адрес и он же с `/jellyfin`. Тип сервера не определяется — только перебор адресов.
    static func candidates(for input: String) -> [URL] {
        guard let typed = normalized(input),
              var components = URLComponents(url: typed, resolvingAgainstBaseURL: false)
        else {
            return []
        }
        components.percentEncodedQuery = nil
        components.percentEncodedFragment = nil

        var segments = components.percentEncodedPath.split(separator: "/").map(String.init)
        if segments.last?.lowercased() == "index.html" {
            segments.removeLast()
        }
        if let last = segments.last?.lowercased(), webUISegments.contains(last) {
            segments.removeLast()
        }

        var variants = [segments]
        if segments.last?.lowercased() != navidromeAPISegment {
            variants.append(segments + [navidromeAPISegment])
        }
        return variants.compactMap { path in
            components.percentEncodedPath = path.isEmpty ? "" : "/" + path.joined(separator: "/")
            return components.url
        }
    }

    /// Адрес сервера из ввода пользователя. Без схемы — `http` для локальной сети, иначе `https`.
    static func normalized(_ value: String) -> URL? {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if let components = URLComponents(string: trimmed),
           let scheme = components.scheme,
           scheme == "http" || scheme == "https" {
            return components.url
        }

        let hostCandidate = trimmed
            .split(separator: "/", maxSplits: 1, omittingEmptySubsequences: true)
            .first?
            .split(separator: ":", maxSplits: 1, omittingEmptySubsequences: true)
            .first
            .map(String.init) ?? trimmed
        let scheme = isLocalHost(hostCandidate) ? "http" : "https"
        return URLComponents(string: "\(scheme)://\(trimmed)")?.url
    }

    static func isLocalHost(_ host: String) -> Bool {
        if host == "localhost" || host.hasSuffix(".local") { return true }
        if host.hasPrefix("127.") || host.hasPrefix("10.") || host.hasPrefix("192.168.") { return true }

        let octets = host.split(separator: ".").compactMap { Int($0) }
        return octets.count == 4 && octets[0] == 172 && (16...31).contains(octets[1])
    }
}

/// macOS не пустила приложение в локальную сеть: запрос к локальному адресу падает с `notConnectedToInternet`.
enum LocalNetworkAccess {
    static let settingsURL = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_LocalNetwork")!

    static func isBlocked(code: URLError.Code, host: String?) -> Bool {
        guard code == .notConnectedToInternet, let host else { return false }
        return ServerURL.isLocalHost(host)
    }
}

enum AuthorizationField {
    private static let unreserved = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")

    /// Значение поля в заголовке `MediaBrowser …` в percent-encoding, как у jellyfin-web.
    /// Jellyfin и Navidrome его раскодируют, а кавычки и не-ASCII в имени не ломают заголовок.
    static func encode(_ value: String) -> String {
        value.addingPercentEncoding(withAllowedCharacters: unreserved) ?? value
    }
}

enum HTTPRetry {
    /// Пауза перед повтором по заголовку `Retry-After` в секундах; без него или с датой — `fallback`.
    static func delay(retryAfter value: String?, fallback: TimeInterval = 2, limit: TimeInterval = 30) -> TimeInterval {
        guard let value,
              let seconds = TimeInterval(value.trimmingCharacters(in: .whitespaces)),
              seconds.isFinite
        else {
            return fallback
        }
        return min(max(seconds, 1), limit)
    }
}
