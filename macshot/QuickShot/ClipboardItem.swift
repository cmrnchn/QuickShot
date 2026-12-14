import Foundation
import CryptoKit

nonisolated enum QSKind: String, Codable, CaseIterable, Sendable {
    case text, script, json, url, image, file
    /// The word shown on a history card. Pictures, text, scripts, and the other kinds stay distinct.
    var shelfTitle: String {
        switch self {
        case .text: return "Text"
        case .script: return "Script"
        case .json: return "JSON"
        case .url: return "Link"
        case .image: return "Picture"
        case .file: return "File"
        }
    }
}

nonisolated enum QSError: LocalizedError {
    case message(String)
    var errorDescription: String? { if case .message(let s) = self { return s }; return nil }
}

nonisolated struct QSClipboardItem: Codable, Identifiable, Sendable {
    var id: UUID
    var kind: QSKind
    var text: String?
    var imageData: Data?
    var richData: Data?
    var htmlData: Data?
    var files: [URL]
    var date: Date
    var source: String
    var pinned: Bool
    var captureID: String?
    var hash: String
    var imageFile: String?
    var textFile: String?
    var richFile: String?
    var htmlFile: String?
    var ocrText: String?
    var ocrFile: String?
    /// Shared by the vertical snaps of one scrolling capture. Older indexes leave this empty.
    var groupID: String?
    /// Size of the image file when its bytes are still on disk. Keeps the retention cap honest without reading every picture at launch.
    var fileBytes = 0
    var byteCount: Int {
        let live = (text?.utf8.count ?? 0) + (imageData?.count ?? 0) + (richData?.count ?? 0) + (htmlData?.count ?? 0) + (ocrText?.utf8.count ?? 0)
        return imageData == nil ? live + fileBytes : live
    }
    var title: String { kind == .image ? "Screenshot / image" : String((text ?? files.first?.lastPathComponent ?? "Copied item").split(separator: "\n").first.map(String.init)?.prefix(65) ?? "Copied item") }

    init(text: String, source: String = "Clipboard", richData: Data? = nil, htmlData: Data? = nil) throws {
        guard text.utf8.count <= 1_048_576, (richData?.count ?? 0) <= 1_048_576, (htmlData?.count ?? 0) <= 1_048_576 else { throw QSError.message("Text exceeds the 1 MiB clipboard history limit.") }
        id = UUID(); kind = QSClassifier.classify(text); self.text = text; imageData = nil; self.richData = richData; self.htmlData = htmlData; files = []; date = Date(); self.source = source; pinned = false
        hash = Self.digest(Data(text.utf8) + (richData ?? Data()) + (htmlData ?? Data())); imageFile = nil; htmlFile = nil
    }
    init(image: Data, source: String = "Clipboard", captureID: String? = nil) throws {
        guard image.count <= 33_554_432 else { throw QSError.message("Image exceeds the 32 MiB clipboard history limit.") }
        try QSImagePolicy.validate(image)
        let png = try QSImagePolicy.png(image)
        guard png.count <= 33_554_432 else { throw QSError.message("PNG image exceeds the 32 MiB clipboard history limit.") }
        id = UUID(); kind = .image; text = nil; imageData = png; richData = nil; htmlData = nil; files = []; date = Date(); self.source = source; pinned = false; self.captureID = captureID
        hash = Self.digest(png); imageFile = id.uuidString + ".png"; htmlFile = nil
    }
    init(files: [URL], source: String) {
        id = UUID(); kind = .file; text = nil; imageData = nil; richData = nil; htmlData = nil; self.files = files; date = Date(); self.source = source; pinned = false; imageFile = nil; htmlFile = nil
        hash = Self.digest(Data(files.map(\.absoluteString).joined(separator: "\n").utf8))
    }
    func matchesHistory(type: QSKind?, query: String, pinnedOnly: Bool) -> Bool {
        guard type == nil || type == kind, !pinnedOnly || pinned else { return false }
        return query.isEmpty || (title + " " + (text ?? "") + " " + (ocrText ?? "") + " " + source).localizedCaseInsensitiveContains(query)
    }
    static func digest(_ data: Data) -> String { SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined() }
    enum CodingKeys: String, CodingKey { case id, kind, text, richData, htmlData, files, date, source, pinned, captureID, groupID, hash, imageFile, textFile, richFile, htmlFile, ocrText, ocrFile }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id); text = c.decodeOptional(.text)
        kind = c.decode(.kind, or: .text); richData = c.decodeOptional(.richData); htmlData = c.decodeOptional(.htmlData); files = c.decode(.files, or: [])
        date = c.decode(.date, or: Date(timeIntervalSince1970: 0)); source = c.decode(.source, or: "Clipboard"); pinned = c.decode(.pinned, or: false)
        captureID = c.decodeOptional(.captureID); groupID = c.decodeOptional(.groupID); imageFile = c.decodeOptional(.imageFile); textFile = c.decodeOptional(.textFile); richFile = c.decodeOptional(.richFile); htmlFile = c.decodeOptional(.htmlFile); imageData = nil; fileBytes = 0
        ocrText = c.decodeOptional(.ocrText); ocrFile = c.decodeOptional(.ocrFile)
        if let ocrFile { guard ocrFile == id.uuidString + ".ocr.txt" else { throw QSError.message("Invalid OCR history path.") } }
        hash = c.decode(.hash, or: Self.digest(Data((text ?? "").utf8)))
        guard (text?.utf8.count ?? 0) <= 1_048_576, (richData?.count ?? 0) <= 1_048_576, (htmlData?.count ?? 0) <= 1_048_576 else { throw QSError.message("Invalid clipboard history text size.") }
        if let imageFile { guard imageFile == id.uuidString + ".png" else { throw QSError.message("Invalid history image path.") } }
        if let textFile { guard textFile == id.uuidString + ".txt" else { throw QSError.message("Invalid history text path.") } }
        if let richFile { guard richFile == id.uuidString + ".rtf" else { throw QSError.message("Invalid history rich-text path.") } }
        if let htmlFile { guard htmlFile == id.uuidString + ".html" else { throw QSError.message("Invalid history HTML path.") } }
    }
}
