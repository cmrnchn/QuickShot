import Foundation
import XCTest

@MainActor
final class TranslationJobTests: XCTestCase {
    func testTimeoutConsumesOwnershipBeforeLateSuccess() {
        let gate = TranslationJobGate()
        var calls = 0
        let id = gate.begin { _ in calls += 1 }
        XCTAssertTrue(gate.claimSession(id))
        gate.takeCompletion(id)?(.failure(URLError(.timedOut)))
        XCTAssertFalse(gate.isCurrent(id))
        gate.takeCompletion(id)?(.success(["late result"]))
        XCTAssertEqual(calls, 1)
    }

    func testDuplicateSessionAndCompletionCannotDeliverTwice() {
        let gate = TranslationJobGate()
        var calls = 0
        let id = gate.begin { _ in calls += 1 }
        XCTAssertTrue(gate.claimSession(id))
        XCTAssertFalse(gate.claimSession(id))
        gate.takeCompletion(id)?(.success(["first result"]))
        XCTAssertFalse(gate.claimSession(id))
        gate.takeCompletion(id)?(.success(["duplicate result"]))
        XCTAssertEqual(calls, 1)
    }

    func testSupersessionCancelsOldCallerAndRejectsOldSession() {
        let gate = TranslationJobGate()
        var oldCancelled = false
        var newCalls = 0
        let old = gate.begin { result in
            if case .failure(let error) = result { oldCancelled = error is CancellationError }
        }
        let current = gate.begin { _ in newCalls += 1 }
        XCTAssertTrue(oldCancelled)
        XCTAssertFalse(gate.claimSession(old))
        XCTAssertNil(gate.takeCompletion(old))
        XCTAssertTrue(gate.claimSession(current))
        gate.takeCompletion(current)?(.success(["current result"]))
        XCTAssertEqual(newCalls, 1)
    }

    func testSupersededCallbackCanReenterWithoutOverwritingNewerJob() {
        let gate = TranslationJobGate()
        var reentrant: UUID?
        _ = gate.begin { _ in reentrant = gate.begin { _ in } }
        let superseded = gate.begin { _ in }
        XCTAssertFalse(gate.isCurrent(superseded))
        XCTAssertNotNil(reentrant)
        XCTAssertTrue(reentrant.map(gate.isCurrent) == true)
    }
}
