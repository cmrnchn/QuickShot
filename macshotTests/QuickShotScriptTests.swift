import Foundation
import XCTest
final class QuickShotScriptTests: XCTestCase {
    func testAllExecutionInputChangesInvalidateReview() {
        var document = QSScriptDocument(text: "echo hello")
        document.review(); XCTAssertTrue(document.isReviewed)
        document.text += "!"; XCTAssertFalse(document.isReviewed)
        document.review(); document.arguments = ["hello"]; XCTAssertFalse(document.isReviewed)
        document.review(); document.directory = "/tmp"; XCTAssertFalse(document.isReviewed)
        document.review(); document.interpreter = "/bin/bash"; XCTAssertFalse(document.isReviewed)
    }
    func testRestoreOriginalInvalidatesReview() { var d = QSScriptDocument(text: "echo a"); d.text = "echo b"; d.review(); d.restore(); XCTAssertFalse(d.isReviewed); XCTAssertEqual(d.text, "echo a") }
    func testArgumentsAreLiteralIncludingDollarBackticksQuotesAndNewlines() {
        XCTAssertEqual(QSTerminalLauncher.quote("a'b"), "'a'\\''b'")
        XCTAssertEqual(QSTerminalLauncher.quote("$(touch /tmp/no)`x`\n--flag"), "'$(touch /tmp/no)`x`\n--flag'")
    }
    func testUnknownInterpreterNeedsSelection() { XCTAssertFalse(QSTerminalLauncher.knownInterpreter("/tmp/copied-executable")); XCTAssertTrue(QSTerminalLauncher.knownInterpreter("/bin/zsh")) }
    func testEveryRunNeedsFreshReview() { var d = QSScriptDocument(text: "echo hi"); d.review(); d.consumeReview(); XCTAssertFalse(d.isReviewed) }
    func testLauncherSetsWorkingFolderAndReportsExitCode() {
        let code = QSTerminalLauncher.launcher(script: URL(fileURLWithPath: "/tmp/a b.sh"), interpreter: "/bin/zsh", arguments: ["--help"], directory: "/tmp/a b")
        XCTAssertTrue(code.contains("cd -- '/tmp/a b'")); XCTAssertTrue(code.contains("'/bin/zsh' '/tmp/a b.sh' '--help'")); XCTAssertTrue(code.contains("status=$?"))
    }
    func testShebangSelectsExactKnownInterpreterAndGatesUnknown() {
        XCTAssertEqual(QSScriptDocument(text: "#!/bin/sh\necho hi").interpreter, "/bin/sh")
        XCTAssertEqual(QSScriptDocument(text: "#!/usr/bin/env bash\necho hi").interpreter, "/bin/bash")
        XCTAssertEqual(QSScriptDocument(text: "#!/usr/bin/env python3\nprint(1)").interpreter, "/usr/bin/python3")
        XCTAssertEqual(QSScriptDocument(text: "#!/usr/bin/ruby\nputs 1").interpreter, "")
        XCTAssertEqual(QSScriptDocument(text: "#!/custom/python-helper\nx").interpreter, "")
    }
    func testArgumentEditorPreservesNewlinesEmptyAndLiteralValues() throws {
        let values = ["a\nb", "", "$(whoami)`x`'", "--flag"]
        let json = String(decoding: try JSONEncoder().encode(values), as: UTF8.self)
        XCTAssertEqual(try QSScriptArguments.parse(json), values)
        XCTAssertThrowsError(try QSScriptArguments.parse("one\ntwo"))
    }
}

@MainActor
final class QuickShotScriptResourceAccessTests: XCTestCase {
    func testSelectedFoldersRemainAccessibleUntilAsyncTerminalCompletion() {
        let working = URL(fileURLWithPath: "/generated/working")
        let export = URL(fileURLWithPath: "/generated/export")
        var active = Set<URL>()
        var released: [URL] = []
        let access = QSScriptResourceAccess(begin: { active.insert($0); return true },
                                          end: { active.remove($0); released.append($0) })
        var completeHandoff: (() -> Void)?
        func prepareHandoff() {
            access.include(working)
            access.include(export)
            // Model the escaping Launch Services completion: returning from
            // the Run action must not release either location.
            completeHandoff = { access.finish() }
        }
        prepareHandoff()
        XCTAssertEqual(active, [working, export])
        XCTAssertTrue(released.isEmpty)
        completeHandoff?()
        XCTAssertTrue(active.isEmpty)
        XCTAssertEqual(released, [export, working])
        access.finish()
        XCTAssertEqual(released.count, 2, "Each successful access is balanced once")
    }

    func testFailedPreparationBalancesOnlySuccessfulScopes() {
        let working = URL(fileURLWithPath: "/generated/working")
        let unscoped = URL(fileURLWithPath: "/generated/unscoped")
        var released: [URL] = []
        let access = QSScriptResourceAccess(begin: { $0 == working }, end: { released.append($0) })
        access.include(working)
        access.include(working)
        access.include(unscoped)
        access.finish()
        XCTAssertEqual(released, [working])
    }
}
