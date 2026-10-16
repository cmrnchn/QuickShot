import XCTest
import Foundation
final class QuickShotWorkflowRunnerTests: XCTestCase {
    @MainActor func testRunTransformsBeforeCopyAndStopsOnFailure() async throws {
        let item = try QSClipboardItem(text: " hi ")
        var effects: [String] = []
        let workflow = QSWorkflow(name: "run", input: .text, steps: [.trim, .copy, .save, .copy])
        do {
            _ = try await QSWorkflowRunner.run(workflow, item: item) { step, content in
                effects.append(content.text ?? "")
                if step == .save { throw QSError.message("disk full") }
                return content
            }
            XCTFail("Save must fail")
        } catch let error as QSWorkflowRunError { XCTAssertEqual(error.completed, ["Trim whitespace", "Copy result"]); XCTAssertTrue(error.localizedDescription.contains("disk full")) }
        XCTAssertEqual(effects, ["hi", "hi"])
    }
    @MainActor func testCancellationStopsBeforeFirstEffect() async throws {
        let workflow = QSWorkflow(name: "run", input: .text, steps: [.copy])
        let task = Task { @MainActor in try await QSWorkflowRunner.run(workflow, item: QSClipboardItem(text: "hi")) { _, _ in XCTFail("Cancelled effect must not run"); return try QSClipboardItem(text: "bad") } }
        task.cancel()
        do { _ = try await task.value; XCTFail("Must cancel") } catch {}
    }
}
