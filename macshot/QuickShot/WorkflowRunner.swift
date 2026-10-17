import Foundation

nonisolated struct QSWorkflowAwaitingReview: Error {}

nonisolated struct QSWorkflowRunError: LocalizedError {
    let completed: [String]
    let cause: String
    var errorDescription: String? { "\(cause)\nCompleted steps: \(completed.isEmpty ? "none" : completed.joined(separator: ", ")). Earlier effects remain in place." }
}
@MainActor
enum QSWorkflowRunner {
    static func run(_ definition: QSWorkflow, item: QSClipboardItem, effect: (QSWorkflowStep, QSClipboardItem) async throws -> QSClipboardItem) async throws -> QSClipboardItem {
        try QSWorkflowValidator.validate(definition)
        guard definition.input == item.kind || definition.input == .text && item.text != nil else { throw QSError.message("Workflow expects \(definition.input.rawValue).") }
        var current = item; var completed: [String] = []
        do {
            for step in definition.steps {
                try Task.checkCancellation()
                if step.isEffect { current = try await effect(step, current) }
                else {
                    var single = QSWorkflow(name: step.title, input: current.kind, steps: [step]); single.maximumDimension = definition.maximumDimension; single.redactionCategories = definition.redactionCategories
                    let result = try await QSWorkflowExecutor.preview(single, item: current)
                    if let data = result.image { current = try QSClipboardItem(image: data, source: "QuickShot workflow") }
                    else if let text = result.text { current = try QSClipboardItem(text: text, source: "QuickShot workflow") }
                }
                if step == .reviewScript { throw QSWorkflowAwaitingReview() }
                completed.append(step.title)
            }
            return current
        } catch is QSWorkflowAwaitingReview { throw QSWorkflowAwaitingReview() } catch { throw QSWorkflowRunError(completed: completed, cause: error.localizedDescription) }
    }
}
