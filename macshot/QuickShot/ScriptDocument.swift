import Foundation

nonisolated struct QSScriptDocument {
    let original: String
    var text: String
    var interpreter = "/bin/zsh"
    var arguments: [String] = []
    var directory = ""
    private var reviewedDigest: String?
    init(text: String) {
        original = text; self.text = text
        guard text.hasPrefix("#!") else { return }
        let tokens = text.split(separator: "\n", omittingEmptySubsequences: false)[0].dropFirst(2).split(whereSeparator: { $0 == " " || $0 == "\t" }).map(String.init)
        let names = ["zsh": "/bin/zsh", "bash": "/bin/bash", "sh": "/bin/sh", "python3": "/usr/bin/python3"]
        if tokens.count == 1, QSTerminalLauncher.knownInterpreter(tokens[0]) { interpreter = tokens[0] }
        else if tokens.count == 2, tokens[0] == "/usr/bin/env", let path = names[tokens[1]] { interpreter = path }
        else { interpreter = "" } // Unsupported flags/paths require an explicit selection.
    }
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

nonisolated enum QSScriptArguments {
    static func parse(_ text: String) throws -> [String] {
        guard let data = text.data(using: .utf8), let values = try? JSONDecoder().decode([String].self, from: data) else { throw QSError.message("Arguments must be a JSON array of strings, for example [\"--flag\", \"two words\"]. Use \\n inside a string for a literal newline.") }
        return values
    }
}
