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
    func testScriptReviewMustBeTerminal() {
        XCTAssertThrowsError(try QSWorkflowValidator.validate(QSWorkflow(name: "bad", input: .script, steps: [.reviewScript, .save, .copy])))
        XCTAssertNoThrow(try QSWorkflowValidator.validate(QSWorkflow(name: "review", input: .script, steps: [.trim, .reviewScript])))
    }
    func testDraftChangesRemainDirtyUntilSuccessfulSave() {
        let original = QSWorkflow(name: "Original", input: .text, steps: [.copy])
        var state = QSWorkflowDraftState(saved: original)
        var edited = original; edited.name = "Changed"; edited.steps = [.trim, .copy]
        XCTAssertTrue(state.isDirty(edited)); XCTAssertFalse(state.isDirty(original))
        state.didSave(edited); XCTAssertFalse(state.isDirty(edited))
        edited.folderBookmark = Data([1]); XCTAssertTrue(state.isDirty(edited))
    }
    func testSelectedRedactionCategoriesSurviveSaveAndAffectDirtyState() throws {
        var workflow = QSWorkflow(name: "Email only", input: .image, steps: [.redact, .copy])
        workflow.redactionCategories = [.email]
        let restored = try JSONDecoder().decode(QSWorkflow.self, from: JSONEncoder().encode(workflow))
        XCTAssertEqual(restored.redactionCategories, [.email])
        let state = QSWorkflowDraftState(saved: workflow)
        workflow.redactionCategories = [.ssn]; XCTAssertTrue(state.isDirty(workflow))
    }
}
