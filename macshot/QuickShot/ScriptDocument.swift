import Foundation

nonisolated struct QSScriptDocument {
    let original: String
    var text: String
    var interpreter = "/bin/zsh"
    var arguments: [String] = []
    var directory = ""
    private var reviewedDigest: String?
    init(text: String) { original = text; self.text = text; if text.hasPrefix("#!/bin/bash") { interpreter = "/bin/bash" }; if text.split(separator: "\n").first?.contains("python") == true { interpreter = "/usr/bin/python3" } }
    private var digest: String { QSClipboardItem.digest((try? JSONEncoder().encode([text, interpreter, directory] + arguments)) ?? Data()) }
    var isReviewed: Bool { reviewedDigest == digest }
    mutating func review() { reviewedDigest = digest }
    mutating func consumeReview() { reviewedDigest = nil }
    mutating func restore() { text = original; reviewedDigest = nil }
}
nonisolated enum QSTerminalLauncher {
    static func quote(_ s: String) -> String { "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'" }
    static func knownInterpreter(_ s: String) -> Bool { ["/bin/zsh", "/bin/bash", "/bin/sh", "/usr/bin/python3"].contains(s) }
    static func launcher(script: URL, interpreter: String, arguments: [String], directory: String) -> String {
        "#!/bin/sh\ncd -- \(quote(directory)) || exit 1\n\(quote(interpreter)) \(quote(script.path)) \(arguments.map(quote).joined(separator: " "))\nstatus=$?\nprintf '\\nExit status: %s\\n' \"$status\"\nexit \"$status\"\n"
    }
}
