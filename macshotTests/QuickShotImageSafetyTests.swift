import Foundation
import XCTest
final class QuickShotImageSafetyTests: XCTestCase {
    func testCompressedImageDimensionsAreBoundedBeforeDecode() {
        XCTAssertFalse(QSImagePolicy.accept(width: 100_000, height: 100_000))
        XCTAssertFalse(QSImagePolicy.accept(width: 0, height: 900))
        XCTAssertTrue(QSImagePolicy.accept(width: 1440, height: 900))
    }
}
