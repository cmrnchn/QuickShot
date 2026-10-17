import Cocoa
import XCTest
final class QuickShotContentActionTests: XCTestCase {
    func testTrimAndCasePreserveOriginal() throws {
        let original = try QSClipboardItem(text: "  Hello\r\nWORLD  ")
        XCTAssertEqual(try QSTransforms.text(.trim, original.text!), "Hello\r\nWORLD")
        XCTAssertEqual(try QSTransforms.text(.lowercase, original.text!), "  hello\r\nworld  ")
        XCTAssertEqual(try QSTransforms.text(.lineEndings, original.text!), "  Hello\nWORLD  ")
        XCTAssertEqual(original.text, "  Hello\r\nWORLD  ")
    }
    func testJSONFormattingAndValidationErrors() throws {
        XCTAssertEqual(try QSTransforms.text(.formatJSON, "{\"a\":1}"), "{\n  \"a\" : 1\n}")
        XCTAssertThrowsError(try QSTransforms.text(.formatJSON, "{bad}"))
        XCTAssertEqual(try QSTransforms.text(.validateJSON, "[1]"), "[1]")
    }
    func testHTTPURLAllowedAndOtherSchemesRequireReview() {
        XCTAssertTrue(QSTransforms.safeURL("https://example.com"))
        XCTAssertFalse(QSTransforms.safeURL("javascript:alert(1)"))
        XCTAssertFalse(QSTransforms.safeURL("file:///etc/passwd"))
    }
    func testImageResizePreservesAspectRatio() { XCTAssertEqual(QSTransforms.fittedSize(width: 1600, height: 900, maximum: 1200), NSSize(width: 1200, height: 675)) }
    func testRedactionUsesOnlySelectedCategories() throws {
        XCTAssertTrue(try QSTransforms.hasSensitiveText("alex@example.com", categories: [.email]))
        XCTAssertFalse(try QSTransforms.hasSensitiveText("alex@example.com", categories: [.ssn]))
        XCTAssertFalse(try QSTransforms.hasSensitiveText("alex@example.com", categories: []))
        XCTAssertTrue(try QSTransforms.hasSensitiveText("123-45-6789", categories: [.ssn]))
    }
}
