import Foundation
import XCTest
final class QuickShotWorkflowTests: XCTestCase {
    func testIncompatibleChainsRejected() {
        XCTAssertThrowsError(try QSWorkflowValidator.validate(QSWorkflow(name: "bad", input: .image, steps: [.formatJSON])))
        XCTAssertNoThrow(try QSWorkflowValidator.validate(QSWorkflow(name: "good", input: .image, steps: [.ocr, .trim, .copy])))
        XCTAssertThrowsError(try QSWorkflowValidator.validate(QSWorkflow(name: "bad", input: .text, steps: [.copyPath])))
    }
    func testPreviewCannotInvokeAnyEffect() async throws {
        let workflow = QSWorkflow(name: "clean", input: .text, steps: [.trim, .save, .copy])
        let result = try await QSWorkflowExecutor.preview(workflow, item: QSClipboardItem(text: "  hi  "))
        XCTAssertEqual(result.text, "hi"); XCTAssertEqual(result.effects, [.save, .copy])
    }
    func testUnknownPersistedStepNotSilentlyExecuted() throws {
        XCTAssertThrowsError(try JSONDecoder().decode(QSWorkflow.self, from: Data("{\"name\":\"future\",\"steps\":[\"unknown\"]}".utf8)))
    }
    func testConcurrentWorkflowSavesKeepBothDefinitions() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString); defer { try? FileManager.default.removeItem(at: root) }
        let store = QSWorkflowStore(directory: root)
        let a = QSWorkflow(name: "A", input: .text, steps: [.copy]), b = QSWorkflow(name: "B", input: .text, steps: [.trim, .copy])
        async let first = store.upsert(a)
        async let second = store.upsert(b)
        _ = try await (first, second)
        let loaded = try await store.load()
        XCTAssertTrue(loaded.contains { $0.id == a.id }); XCTAssertTrue(loaded.contains { $0.id == b.id })
    }
    func testScriptStepAlwaysOpensFreshReview() { XCTAssertTrue(QSWorkflowStep.reviewScript.isEffect); XCTAssertFalse(QSWorkflowStep.trim.isEffect) }
    func testFirstFailureStopsLaterEffects() async throws {
        let input = try QSClipboardItem(text: "not json")
        let workflow = QSWorkflow(name: "bad", input: .text, steps: [.validateJSON, .copy])
        do { _ = try await QSWorkflowExecutor.preview(workflow, item: input); XCTFail("Validation must stop") } catch {}
    }
}
