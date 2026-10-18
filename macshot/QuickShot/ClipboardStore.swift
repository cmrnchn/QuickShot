import Foundation

actor QSClipboardStore {
    private var items: [QSClipboardItem] = []
    private var loaded = false
    let directory: URL
    let maximumCount: Int
    let maximumBytes: Int
    init(directory: URL, maximumCount: Int = 500, maximumBytes: Int = 262_144_000) {
        self.directory = directory; self.maximumCount = maximumCount; self.maximumBytes = maximumBytes
    }
    func currentItems() -> [QSClipboardItem] { items }
    func load() throws -> [QSClipboardItem] {
        if loaded { return items }
        let index = directory.appendingPathComponent("index.json")
        guard FileManager.default.fileExists(atPath: index.path) else { loaded = true; return items }
        guard let size = try index.resourceValues(forKeys: [.fileSizeKey]).fileSize, size <= 300_000_000 else { throw QSError.message("Clipboard history index is too large to load safely. Existing files were preserved.") }
        let data = try Data(contentsOf: index)
        guard let values = LenientArrayDecoder.decode(QSClipboardItem.self, from: data) else { throw QSError.message("Clipboard history index is damaged. Existing files were preserved.") }
        var seen = Set<UUID>()
        items = values.filter { seen.insert($0.id).inserted }.compactMap { value in
            var result = value
            if let file = result.imageFile {
                let url = directory.appendingPathComponent(file)
                guard let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size <= 33_554_432,
                      let image = try? Data(contentsOf: url) else { return nil }
                guard (try? QSImagePolicy.validate(image)) != nil else { return nil }
                result.imageData = image
            }
            if let name = result.textFile {
                let url = directory.appendingPathComponent(name)
                guard let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size <= 1_048_576, let data = try? Data(contentsOf: url), let text = String(data: data, encoding: .utf8) else { return nil }
                result.text = text
            }
            if let name = result.ocrFile {
                let url = directory.appendingPathComponent(name)
                if let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size <= 1_048_576,
                   let data = try? Data(contentsOf: url), let text = String(data: data, encoding: .utf8) { result.ocrText = text }
            }
            if let name = result.richFile {
                let url = directory.appendingPathComponent(name)
                guard let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size <= 1_048_576, let data = try? Data(contentsOf: url) else { return nil }; result.richData = data
            }
            return result
        }.sorted { $0.date > $1.date }
        loaded = true; return items
    }
    func insert(_ item: QSClipboardItem) throws -> [QSClipboardItem] {
        _ = try load()
        var proposed = items
        if let i = proposed.firstIndex(where: { $0.hash == item.hash && $0.kind == item.kind }) {
            proposed[i].date = item.date; proposed[i].source = item.source
            if let captureID = item.captureID { proposed[i].captureID = captureID }
        } else { proposed.insert(item, at: 0) }
        proposed.sort { $0.date > $1.date }
        return try publish(retained(proposed))
    }
    private func retained(_ proposed: [QSClipboardItem]) -> [QSClipboardItem] {
        var count = 0, bytes = 0
        return proposed.filter { value in
            if value.pinned { return true }
            count += 1; bytes += value.byteCount
            return count <= maximumCount && bytes <= maximumBytes
        }
    }
    func setOCR(_ id: UUID, hash: String, text: String) throws -> [QSClipboardItem] {
        _ = try load()
        guard text.utf8.count <= 1_048_576 else { throw QSError.message("Recognized text exceeds the local OCR limit.") }
        var proposed = items
        guard let index = proposed.firstIndex(where: { $0.id == id && $0.hash == hash && $0.kind == .image }) else { return items }
        proposed[index].ocrText = text
        return try publish(retained(proposed))
    }
    func setPinned(_ id: UUID, _ value: Bool) throws -> [QSClipboardItem] {
        _ = try load(); var proposed = items
        guard let index = proposed.firstIndex(where: { $0.id == id }) else { return items }
        proposed[index].pinned = value
        return try publish(proposed)
    }
    func remove(_ id: UUID) throws -> [QSClipboardItem] { _ = try load(); return try publish(items.filter { $0.id != id }) }
    private func publish(_ proposed: [QSClipboardItem]) throws -> [QSClipboardItem] {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        var localDirectory = directory
        var backup = URLResourceValues(); backup.isExcludedFromBackup = true
        try localDirectory.setResourceValues(backup)
        var metadata: [QSClipboardItem] = []
        for item in proposed {
            var entry = item
            if let text = item.text {
                let name = item.id.uuidString + ".txt"; let file = directory.appendingPathComponent(name)
                if !FileManager.default.fileExists(atPath: file.path) { try Data(text.utf8).write(to: file, options: .atomic) }
                entry.textFile = name; entry.text = nil
            }
            if let data = item.richData {
                let name = item.id.uuidString + ".rtf"; let file = directory.appendingPathComponent(name)
                if !FileManager.default.fileExists(atPath: file.path) { try data.write(to: file, options: .atomic) }
                entry.richFile = name; entry.richData = nil
            }
            if let text = item.ocrText {
                let name = item.id.uuidString + ".ocr.txt"
                try Data(text.utf8).write(to: directory.appendingPathComponent(name), options: .atomic)
                entry.ocrFile = name; entry.ocrText = nil
            }
            metadata.append(entry)
            if let data = item.imageData, let name = item.imageFile {
                let file = directory.appendingPathComponent(name)
                if !FileManager.default.fileExists(atPath: file.path) { try data.write(to: file, options: .atomic) }
            }
        }
        try JSONEncoder().encode(metadata).write(to: directory.appendingPathComponent("index.json"), options: .atomic)
        let obsolete = items.filter { old in !proposed.contains { $0.id == old.id } }
        items = proposed
        for old in obsolete {
            for name in [old.imageFile, old.text != nil ? old.id.uuidString + ".txt" : nil, old.richData != nil ? old.id.uuidString + ".rtf" : nil, old.ocrText != nil ? old.id.uuidString + ".ocr.txt" : nil].compactMap({ $0 }) { try? FileManager.default.removeItem(at: directory.appendingPathComponent(name)) }
        }
        return items
    }
    func drain() {} // An actor operation queued after previous writes is the drain barrier.
}
