import Foundation
import XCTest
@testable import EnglishStudioSpike

final class CourseFixtureTests: XCTestCase {
    func testCourseFixtureIsDecodedInActualAppBundle() throws {
        XCTAssertEqual(Bundle.main.bundleURL.pathExtension, "app")
        let fixture = try BundledFixtureProbe.load()
        XCTAssertEqual(fixture.info.id, "p1-bundle-probe")
        XCTAssertEqual(fixture.image.cgImage?.width, 24)
        XCTAssertEqual(fixture.image.cgImage?.height, 24)
        XCTAssertTrue((0.45...0.60).contains(fixture.seconds))
        XCTAssertEqual(fixture.sound.lastPathComponent, "tone.m4a")
        XCTAssertTrue(fixture.sound.standardizedFileURL.path.hasPrefix(Bundle.main.bundleURL.standardizedFileURL.path + "/"))
        XCTAssertFalse(FileManager.default.fileExists(atPath: Bundle.main.bundleURL.appendingPathComponent("excluded-p1-recording.m4a").path))
    }

    func testMissingFixtureFailsWithoutFallingBackToUserFiles() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        XCTAssertThrowsError(try BundledFixtureProbe.read(directory: directory))
    }

    func testFixtureRefusesMetadataThatPointsOutsideBundle() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let json = #"{"id":"p1-bundle-probe","version":1,"purpose":"synthetic-technical-fixture","image":"marker.png","audio":"../outside.m4a"}"#
        try Data(json.utf8).write(to: directory.appendingPathComponent("probe.json"))
        XCTAssertThrowsError(try BundledFixtureProbe.read(directory: directory)) { error in
            guard case BundledFixtureProbe.Failure.invalid = error else { return XCTFail("Expected a rejected reference") }
        }
    }
}
