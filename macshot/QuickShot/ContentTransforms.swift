import Cocoa
import Vision

nonisolated enum QSTextTransform: String, Codable, CaseIterable, Sendable {
    case trim, lowercase, uppercase, lineEndings, formatJSON, validateJSON
    var title: String { switch self { case .trim: return "Trim whitespace"; case .lowercase: return "Lowercase"; case .uppercase: return "Uppercase"; case .lineEndings: return "Normalize line endings"; case .formatJSON: return "Format JSON"; case .validateJSON: return "Validate JSON" } }
}
nonisolated enum QSTransforms {
    static func text(_ transform: QSTextTransform, _ value: String) throws -> String {
        switch transform {
        case .trim: return value.trimmingCharacters(in: .whitespacesAndNewlines)
        case .lowercase: return value.lowercased()
        case .uppercase: return value.uppercased()
        case .lineEndings: return value.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        case .formatJSON, .validateJSON:
            let json = try JSONSerialization.jsonObject(with: Data(value.utf8), options: [.fragmentsAllowed])
            if transform == .validateJSON { return value }
            let bytes = try JSONSerialization.data(withJSONObject: json, options: [.prettyPrinted, .sortedKeys, .fragmentsAllowed])
            return String(decoding: bytes, as: UTF8.self)
        }
    }
    static func safeURL(_ value: String) -> Bool {
        guard let url = URL(string: value.trimmingCharacters(in: .whitespacesAndNewlines)) else { return false }
        return ["http", "https"].contains(url.scheme?.lowercased() ?? "") && url.host != nil
    }
    static func fittedSize(width: CGFloat, height: CGFloat, maximum: CGFloat) -> NSSize {
        guard width > 0, height > 0, maximum > 0 else { return .zero }
        let scale = min(1, maximum / max(width, height))
        return NSSize(width: (width * scale).rounded(), height: (height * scale).rounded())
    }
    static func resize(_ data: Data, maximum: CGFloat) throws -> Data {
        guard let rep = NSBitmapImageRep(data: data) else { throw QSError.message("Image cannot be decoded.") }
        let size = fittedSize(width: CGFloat(rep.pixelsWide), height: CGFloat(rep.pixelsHigh), maximum: maximum)
        guard size.width > 0, size.height > 0, let output = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width), pixelsHigh: Int(size.height), bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0), let context = NSGraphicsContext(bitmapImageRep: output) else { throw QSError.message("Cannot resize this image.") }
        NSGraphicsContext.saveGraphicsState(); NSGraphicsContext.current = context
        rep.draw(in: NSRect(origin: .zero, size: size)); NSGraphicsContext.restoreGraphicsState()
        guard let png = output.representation(using: .png, properties: [:]) else { throw QSError.message("PNG encoding failed.") }
        return png
    }
    static func recognize(_ data: Data) throws -> String {
        // Text extraction shares the cancellable local metadata recognizer.
        // Redaction below retains accurate recognition and propagates failures.
        try QSOnDeviceOCRJob(recognitionLevel: .accurate).recognize(data)
    }
    static func hasSensitiveText(_ text: String, categories: [QSRedactionCategory]) throws -> Bool {
        let range = NSRange(text.startIndex..., in: text)
        return try categories.contains { try NSRegularExpression(pattern: $0.pattern).firstMatch(in: text, range: range) != nil }
    }
    static func redact(_ data: Data, categories: [QSRedactionCategory] = QSRedactionCategory.allCases) throws -> Data {
        let request = VNRecognizeTextRequest(); request.recognitionLevel = .accurate
        do {
            try VNImageRequestHandler(data: data).perform([request])
        } catch let error as NSError where error.domain == "TextRecognition.CRImageReaderError" {
            // Do not silently downgrade a security-sensitive operation to fast OCR.
            // Fail before decoding/drawing a derived image, preserving the original.
            throw QSError.message("Accurate on-device text recognition is unavailable on this Mac. Redaction was not applied; the original image is unchanged.")
        }
        guard let rep = NSBitmapImageRep(data: data), let cg = rep.cgImage,
              let ctx = CGContext(data: nil, width: rep.pixelsWide, height: rep.pixelsHigh, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { throw QSError.message("Cannot redact image.") }
        let width = CGFloat(rep.pixelsWide), height = CGFloat(rep.pixelsHigh)
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: width, height: height))
        let expressions = try categories.map { try NSRegularExpression(pattern: $0.pattern) }
        ctx.setFillColor(CGColor(gray: 0, alpha: 1))
        for line in request.results ?? [] {
            guard let text = line.topCandidates(1).first?.string, expressions.contains(where: { $0.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil }) else { continue }
            let box = line.boundingBox
            ctx.fill(CGRect(x: box.minX * width - 3, y: box.minY * height - 3, width: box.width * width + 6, height: box.height * height + 6))
        }
        guard let image = ctx.makeImage(), let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else { throw QSError.message("Cannot encode redacted image.") }
        return png
    }
}

nonisolated enum QSRedactionCategory: String, Codable, CaseIterable, Sendable {
    case email, ssn, card, bearer, awsKey
    var title: String { switch self {
    case .email: return "Email addresses"; case .ssn: return "Social Security numbers"
    case .card: return "Card numbers"; case .bearer: return "Bearer tokens"; case .awsKey: return "AWS access keys"
    } }
    var pattern: String { switch self {
    case .email: return #"(?i)[A-Z0-9._%+-]+@[A-Z0-9.-]+\.[A-Z]{2,}"#
    case .ssn: return #"\b\d{3}-\d{2}-\d{4}\b"#
    case .card: return #"\b(?:\d[ -]?){13,19}\b"#
    case .bearer: return #"(?i)bearer\s+\S+"#
    case .awsKey: return #"AKIA[A-Z0-9]{16}"#
    } }
}
