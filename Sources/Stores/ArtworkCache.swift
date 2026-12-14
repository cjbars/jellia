import Foundation

actor ArtworkCache {
    /// Сколько обложек качаем одновременно. Navidrome рисует по 2 и держит очередь;
    /// без лимита сетка из сотен карточек переполняла её, и сервер отвечал 429.
    private static let maxConcurrentDownloads = 4
    /// Сколько раз повторяем запрос после 429/503 перед тем, как отложить обложку.
    private static let maxThrottledAttempts = 3
    /// После 404 не спрашиваем ту же обложку, пока не пройдёт эта пауза.
    private static let missingRetryInterval: TimeInterval = 15 * 60
    /// После прочих ошибок — короткая пауза, чтобы повторный показ карточки не дёргал сервер.
    private static let failureRetryInterval: TimeInterval = 30

    private let baseDirectory: URL
    private var limitBytes: Int
    private var activeDownloads = 0
    private var slotWaiters: [CheckedContinuation<Void, Never>] = []
    /// Ключи, которые сейчас качаются, и кто ждёт их результата.
    private var downloadWaiters: [String: [CheckedContinuation<Void, Never>]] = [:]
    private var nextAttempt: [String: Date] = [:]
    /// Общая пауза после 429/503: сервер перегружен целиком, а не одна обложка.
    private var throttledUntil = Date.distantPast

    init() {
        let baseURL = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let folderURL = baseURL.appendingPathComponent("Jellia/Artwork", isDirectory: true)
        try? FileManager.default.createDirectory(at: folderURL, withIntermediateDirectories: true)
        baseDirectory = folderURL
        let storedLimit = UserDefaults.standard.integer(forKey: AppConfiguration.DefaultsKey.cacheSizeMB)
        let limitMB = storedLimit == 0 ? AppConfiguration.defaultArtworkCacheSizeMB : storedLimit
        limitBytes = max(limitMB, 1) * 1_024 * 1_024
    }

    func cachedURL(for itemID: String) -> URL {
        baseDirectory.appendingPathComponent(itemID).appendingPathExtension("jpg")
    }

    /// Файл обложки из кэша или после загрузки; `nil` — обложки нет или сервер её не отдал.
    /// Удалённый адрес не возвращаем: иначе вид скачал бы её второй раз в обход лимита.
    func localURL(for itemID: String, remoteURL: URL) async -> URL? {
        let cached = cachedURL(for: itemID)
        while !Task.isCancelled {
            if FileManager.default.fileExists(atPath: cached.path) {
                if isImageFile(cached) {
                    touch(cached)
                    return cached
                }
                try? FileManager.default.removeItem(at: cached)
            }
            if let next = nextAttempt[itemID], next > Date() {
                return nil
            }
            if downloadWaiters[itemID] != nil {
                // Ту же обложку уже качает другая карточка: ждём её и смотрим кэш заново.
                await withCheckedContinuation { downloadWaiters[itemID, default: []].append($0) }
                continue
            }
            downloadWaiters[itemID] = []
            await download(itemID: itemID, from: remoteURL, to: cached)
            downloadWaiters.removeValue(forKey: itemID)?.forEach { $0.resume() }
        }
        return nil
    }

    /// Итог: файл записан, обложка отложена через `nextAttempt` или задача отменена.
    private func download(itemID: String, from remoteURL: URL, to destination: URL) async {
        await acquireDownloadSlot()
        defer { releaseDownloadSlot() }

        for _ in 0..<Self.maxThrottledAttempts {
            let pause = throttledUntil.timeIntervalSinceNow
            if pause > 0 {
                try? await Task.sleep(for: .seconds(pause))
            }
            guard !Task.isCancelled else { return }

            let data: Data
            let response: URLResponse
            do {
                (data, response) = try await JellyfinNetworking.shared.session.data(from: remoteURL)
            } catch {
                if !Task.isCancelled {
                    postpone(itemID, by: Self.failureRetryInterval)
                }
                return
            }

            let httpResponse = response as? HTTPURLResponse
            let status = httpResponse?.statusCode ?? 0
            if status == 429 || status == 503 {
                let delay = HTTPRetry.delay(retryAfter: httpResponse?.value(forHTTPHeaderField: "Retry-After"))
                throttledUntil = max(throttledUntil, Date().addingTimeInterval(delay))
                continue
            }
            guard (200..<300).contains(status), isImageData(data) else {
                postpone(itemID, by: status == 404 ? Self.missingRetryInterval : Self.failureRetryInterval)
                return
            }
            do {
                try data.write(to: destination, options: [.atomic])
            } catch {
                postpone(itemID, by: Self.failureRetryInterval)
                return
            }
            touch(destination)
            evictIfNeeded()
            return
        }
        postpone(itemID, by: Self.failureRetryInterval)
    }

    private func acquireDownloadSlot() async {
        if activeDownloads < Self.maxConcurrentDownloads {
            activeDownloads += 1
            return
        }
        // Слот передаёт освободивший его в releaseDownloadSlot, счётчик при этом не меняется.
        await withCheckedContinuation { slotWaiters.append($0) }
    }

    private func releaseDownloadSlot() {
        if slotWaiters.isEmpty {
            activeDownloads -= 1
        } else {
            slotWaiters.removeFirst().resume()
        }
    }

    private func postpone(_ itemID: String, by interval: TimeInterval) {
        nextAttempt[itemID] = Date().addingTimeInterval(interval)
    }

    func setLimitMB(_ limitMB: Int) {
        limitBytes = max(limitMB, 1) * 1_024 * 1_024
        evictIfNeeded()
    }

    func currentSizeBytes() -> Int {
        cachedFiles().reduce(0) { $0 + $1.size }
    }

    func clear() {
        nextAttempt.removeAll()
        try? FileManager.default.removeItem(at: baseDirectory)
        try? FileManager.default.createDirectory(at: baseDirectory, withIntermediateDirectories: true)
    }

    private func touch(_ url: URL) {
        try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: url.path)
    }

    private func isImageFile(_ url: URL) -> Bool {
        guard let data = try? Data(contentsOf: url, options: [.mappedIfSafe]) else { return false }
        return isImageData(data)
    }

    private func isImageData(_ data: Data) -> Bool {
        guard data.count >= 4 else { return false }
        let bytes = [UInt8](data.prefix(12))
        let isJPEG = bytes[0] == 0xFF && bytes[1] == 0xD8 && bytes[2] == 0xFF
        let isPNG = bytes[0] == 0x89 && bytes[1] == 0x50 && bytes[2] == 0x4E && bytes[3] == 0x47
        let isWebP = bytes.count >= 12
            && bytes[0] == 0x52 && bytes[1] == 0x49 && bytes[2] == 0x46 && bytes[3] == 0x46
            && bytes[8] == 0x57 && bytes[9] == 0x45 && bytes[10] == 0x42 && bytes[11] == 0x50
        return isJPEG || isPNG || isWebP
    }

    private func evictIfNeeded() {
        let files = cachedFiles()
        let totalSize = files.reduce(0) { $0 + $1.size }
        guard totalSize > limitBytes else { return }

        var removable = files.sorted { $0.accessDate < $1.accessDate }
        var currentSize = totalSize
        while currentSize > limitBytes, let file = removable.first {
            removable.removeFirst()
            try? FileManager.default.removeItem(at: file.url)
            currentSize -= file.size
        }
    }

    private func cachedFiles() -> [(url: URL, size: Int, accessDate: Date)] {
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .fileSizeKey, .contentAccessDateKey, .contentModificationDateKey]
        guard let urls = try? FileManager.default.contentsOfDirectory(
            at: baseDirectory,
            includingPropertiesForKeys: Array(keys),
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }

        return urls.compactMap { url in
            guard let values = try? url.resourceValues(forKeys: keys),
                  values.isRegularFile == true
            else {
                return nil
            }

            return (
                url: url,
                size: values.fileSize ?? 0,
                accessDate: values.contentAccessDate ?? values.contentModificationDate ?? .distantPast
            )
        }
    }
}
