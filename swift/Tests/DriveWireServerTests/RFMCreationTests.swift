import Foundation
import XCTest
@testable import DriveWireCore

final class RFMCreationTests: XCTestCase {
    private final class Capture: DriveWireDelegate {
        var reply = Data()
        func dataAvailable(host: DriveWireHost, data: Data) { reply.append(data) }
        func dataAvailableAfterReceiveBoundary(host: DriveWireHost, data: Data) { reply.append(data) }
        func transactionCompleted(opCode: UInt8) {}
    }

    func testDirectoryAndMetadataOperationsConsumeCompletePayloads() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root.appendingPathComponent("DD"), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let capture = Capture()
        let host = DriveWireHost(delegate: capture)
        host.rfmRootPath = root.path
        func request(_ bytes: [UInt8]) -> Data {
            capture.reply.removeAll()
            // Exercise fragmented headers, pathname terminators and u32 payloads.
            for byte in bytes { var part = Data([byte]); host.send(data: &part) }
            return capture.reply
        }
        func context(_ op: UInt8, _ path: UInt8, _ mode: UInt8, _ name: String) -> Data {
            request([0xd6, op, path, 1, 0, 0, 0, mode] + Array((name + "\r").utf8))
        }
        func set(_ path: UInt8, _ code: UInt8, _ value: UInt32) -> Data {
            request([0xd6, 0x0c, path, code, UInt8(truncatingIfNeeded: value >> 24),
                     UInt8(truncatingIfNeeded: value >> 16), UInt8(truncatingIfNeeded: value >> 8), UInt8(truncatingIfNeeded: value)])
        }
        XCTAssertEqual(context(0x13, 0, 2, "/DD/one"), Data([0]))
        XCTAssertEqual(context(0x13, 0, 2, "/DD/one"), Data([218]))
        XCTAssertEqual(context(0x13, 0, 2, "/DD/missing/child"), Data([216]))
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent("DD/missing").path))
        XCTAssertTrue(host.rfmPaths.isEmpty)
        XCTAssertEqual(context(0x12, 1, 0x80, "/DD/one"), Data([0]))
        #if os(Windows)
        XCTAssertEqual(set(1, 0x1c, 0x8007), Data([208]))
        #else
        XCTAssertEqual(set(1, 0x1c, 0x8007), Data([0]))
        let dirMode = try FileManager.default.attributesOfItem(atPath: root.appendingPathComponent("DD/one").path)[.posixPermissions] as? NSNumber
        XCTAssertEqual(dirMode?.intValue, 0o700)
        #endif
        XCTAssertEqual(request([0xd6, 0x0d, 1]), Data([0]))

        XCTAssertEqual(context(0x11, 1, 3, "/DD/file"), Data([0]))
        XCTAssertEqual(context(0x13, 0, 2, "/DD/file/child"), Data([214]))
        XCTAssertEqual(set(1, 2, 4097), Data([0]))
        XCTAssertEqual(request([0xd6, 0x0b, 1, 2]), Data([0, 0, 0x10, 1]))
        XCTAssertEqual(request([0xd6, 0x0b, 1, 5]), Data([0, 0, 0, 0]))
        XCTAssertEqual(request([0xd6, 7, 1, 0, 4]), Data([0, 0, 4, 0, 0, 0, 0]))
        #if os(Windows)
        XCTAssertEqual(set(1, 0x1c, 0x13), Data([208]))
        #else
        XCTAssertEqual(set(1, 0x1c, 0x13), Data([0]))
        let mode = try FileManager.default.attributesOfItem(atPath: root.appendingPathComponent("DD/file").path)[.posixPermissions] as? NSNumber
        XCTAssertEqual(mode?.intValue, 0o640)
        #endif
        XCTAssertEqual(set(1, 0x1c, 0x8007), Data([214]))
        XCTAssertEqual(set(1, 0x1c, 0x8888), Data([225]))
        XCTAssertEqual(set(99, 2, 1), Data([201]))
        XCTAssertEqual(set(1, 2, 2), Data([0]))
        XCTAssertEqual(request([0xd6, 0x0b, 1, 5]), Data([0, 0, 0, 4]))
        XCTAssertEqual(request([0xd6, 0x0d, 1]), Data([0]))
        XCTAssertEqual(context(0x12, 1, 1, "/DD/file"), Data([0]))
        XCTAssertEqual(set(1, 2, 10), Data([203]))
        XCTAssertEqual(request([0xd6, 0x0b, 1, 2]), Data([0, 0, 0, 2]))
        XCTAssertEqual(request([0xd6, 0x0c, 1, 0xfe]), Data([208]))
        XCTAssertEqual(request([0xd6, 0x0d, 1]), Data([0]))
        XCTAssertTrue(host.rfmPaths.isEmpty)
    }
}
