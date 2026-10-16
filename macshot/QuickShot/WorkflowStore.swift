import Foundation

actor QSWorkflowStore {
    let url: URL
    init(directory: URL) { url = directory.appendingPathComponent("workflows.json") }
    func load() throws -> [QSWorkflow] {
        guard FileManager.default.fileExists(atPath: url.path) else { return QSWorkflow.presets }
        let data = try Data(contentsOf: url)
        guard data.count < 4_194_304, let values = LenientArrayDecoder.decode(QSWorkflow.self, from: data) else { throw QSError.message("Workflow definitions are damaged or contain unsupported steps. Original definitions were preserved.") }
        return values
    }
    func upsert(_ definition: QSWorkflow) throws -> [QSWorkflow] {
        var current = try load()
        if let index = current.firstIndex(where: { $0.id == definition.id }) { current[index] = definition }
        else { current.append(definition) }
        try save(current); return current
    }
    func remove(_ id: UUID) throws -> [QSWorkflow] {
        let current = try load().filter { $0.id != id }; try save(current); return current
    }
    func save(_ workflows: [QSWorkflow]) throws {
        for workflow in workflows { try QSWorkflowValidator.validate(workflow) }
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(workflows).write(to: url, options: .atomic)
    }
}
