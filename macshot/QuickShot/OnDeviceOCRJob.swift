import Foundation
import Vision

/// Owns one local Vision request. Only cancel() crosses threads; Vision supports
/// cancellation while perform is in flight. Result access stays on its worker.
nonisolated final class QSOnDeviceOCRJob: @unchecked Sendable {
    private let request = VNRecognizeTextRequest()
    private let lock = NSLock()
    private var cancelled = false
    init(recognitionLevel: VNRequestTextRecognitionLevel = .fast) {
        // Indexing must not wait for the accurate model's first-use compilation.
        // Explicit extraction can request accurate recognition independently.
        request.recognitionLevel = recognitionLevel
    }
    func cancel() {
        lock.lock(); cancelled = true; lock.unlock()
        request.cancel()
    }
    private func checkCancellation() throws {
        lock.lock(); let value = cancelled; lock.unlock()
        if value { throw CancellationError() }
    }
    func recognize(_ data: Data) throws -> String {
        try checkCancellation(); try Task.checkCancellation()
        try VNImageRequestHandler(data: data).perform([request])
        try checkCancellation(); try Task.checkCancellation()
        return (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n")
    }
}
