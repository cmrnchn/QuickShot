import Foundation

nonisolated struct QSCaptureLink {
    let id: String
    let hash: String
    let committed: Bool
    func editableID(for copiedHash: String) -> String? { committed && hash == copiedHash ? id : nil }
    static func canRestoreEditable(sidecarsValid: Bool, matchingRevision: Bool) -> Bool { sidecarsValid && matchingRevision }
}
