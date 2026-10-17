import Foundation

nonisolated enum QSWorkflowStep: String, Codable, CaseIterable, Sendable {
    case trim, lowercase, uppercase, lineEndings, formatJSON, validateJSON, ocr, redact, resize, save, copy, copyPath, open, reviewScript
    var title: String { switch self {
    case .trim, .lowercase, .uppercase, .lineEndings, .formatJSON, .validateJSON: return QSTextTransform(rawValue: rawValue)!.title
    case .ocr: return "Extract text from image"; case .redact: return "Redact sensitive text"; case .resize: return "Resize image"; case .save: return "Save to folder"; case .copy: return "Copy result"; case .copyPath: return "Copy saved path"; case .open: return "Open result"; case .reviewScript: return "Open script review"
    } }
    var isEffect: Bool { [.save, .copy, .copyPath, .open, .reviewScript].contains(self) }
}
nonisolated struct QSWorkflow: Codable, Identifiable, Sendable, Equatable {
    var id = UUID()
    var name: String
    var input: QSKind
    var steps: [QSWorkflowStep]
    var inPrompt = true
    var maximumDimension = 1200
    var folderBookmark: Data?
    var redactionCategories = QSRedactionCategory.allCases
    init(name: String, input: QSKind, steps: [QSWorkflowStep]) { self.name = name; self.input = input; self.steps = steps }
    enum CodingKeys: String, CodingKey { case id, name, input, steps, inPrompt, maximumDimension, folderBookmark, redactionCategories }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = c.decode(.id, or: UUID()); name = c.decode(.name, or: "Workflow"); input = c.decode(.input, or: .text)
        // Unknown operations must invalidate the workflow, never silently vanish.
        steps = try c.decode([QSWorkflowStep].self, forKey: .steps)
        redactionCategories = try c.decodeIfPresent([QSRedactionCategory].self, forKey: .redactionCategories) ?? QSRedactionCategory.allCases
        inPrompt = c.decode(.inPrompt, or: true); maximumDimension = min(8192, max(1, c.decode(.maximumDimension, or: 1200))); folderBookmark = c.decodeOptional(.folderBookmark)
    }
    static let presets = [QSWorkflow(name: "Share a clean capture", input: .image, steps: [.redact, .resize, .copy]), QSWorkflow(name: "Keep a useful script", input: .script, steps: [.save, .copyPath]), QSWorkflow(name: "Clean up JSON", input: .json, steps: [.validateJSON, .formatJSON, .copy])]
}
nonisolated enum QSWorkflowValidator {
    static func validate(_ workflow: QSWorkflow) throws {
        guard !workflow.name.trimmingCharacters(in: .whitespaces).isEmpty, !workflow.steps.isEmpty else { throw QSError.message("A workflow needs a name and at least one step.") }
        if workflow.steps.contains(.redact), workflow.redactionCategories.isEmpty { throw QSError.message("Choose at least one redaction category.") }
        var kind = workflow.input; var saved = false
        for (index, step) in workflow.steps.enumerated() {
            let isText = [.text, .script, .json, .url].contains(kind)
            var valid = true
            switch step {
            case .trim, .lowercase, .uppercase, .lineEndings, .formatJSON, .validateJSON: valid = isText
            case .ocr: valid = kind == .image; kind = .text
            case .resize, .redact: valid = kind == .image
            case .save: valid = kind != .file; saved = true
            case .copy: break
            case .copyPath: valid = saved; kind = .text
            case .open: valid = saved || kind == .url || kind == .file
            case .reviewScript: valid = isText && index == workflow.steps.count - 1
            }
            guard valid else { throw QSError.message("Step \(index + 1), \(step.title), cannot accept \(kind.rawValue).") }
        }
    }
}
nonisolated struct QSWorkflowPreview: Sendable {
    var text: String?
    var image: Data?
    var effects: [QSWorkflowStep] = []
}
nonisolated enum QSWorkflowExecutor {
    static func preview(_ workflow: QSWorkflow, item: QSClipboardItem) async throws -> QSWorkflowPreview {
        try QSWorkflowValidator.validate(workflow)
        guard workflow.input == item.kind || workflow.input == .text && item.text != nil else { throw QSError.message("This workflow expects \(workflow.input.rawValue).") }
        return try await Task.detached(priority: .userInitiated) {
            var result = QSWorkflowPreview(text: item.text, image: item.imageData)
            for step in workflow.steps {
                try Task.checkCancellation()
                if step.isEffect {
                    if step == .copyPath, workflow.steps.drop(while: { $0 != .copyPath }).dropFirst().contains(where: { !$0.isEffect }) { throw QSError.message("Preview cannot compute transformations of a saved path. Run the workflow to produce the actual path.") }
                    result.effects.append(step); continue
                }
                if let transform = QSTextTransform(rawValue: step.rawValue), let text = result.text { result.text = try QSTransforms.text(transform, text) }
                else if let data = result.image {
                    switch step {
                    case .ocr: result.text = try QSTransforms.recognize(data); result.image = nil
                    case .redact: result.image = try QSTransforms.redact(data, categories: workflow.redactionCategories)
                    case .resize: result.image = try QSTransforms.resize(data, maximum: CGFloat(workflow.maximumDimension))
                    default: throw QSError.message("Unsupported transformation.")
                    }
                }
            }
            return result
        }.value
    }
}

nonisolated struct QSWorkflowDraftState {
    private var saved: QSWorkflow
    init(saved: QSWorkflow) { self.saved = saved }
    func isDirty(_ current: QSWorkflow) -> Bool { current != saved }
    mutating func didSave(_ definition: QSWorkflow) { saved = definition }
}
