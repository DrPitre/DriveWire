import Foundation
import XCTest
@testable import DriveWireCore

final class RFMDeletionTests: XCTestCase {
    private final class Capture: DriveWireDelegate {
        var reply=Data()
        func dataAvailable(host: DriveWireHost, data: Data) { reply.append(data) }
        func dataAvailableAfterReceiveBoundary(host: DriveWireHost, data: Data) { reply.append(data) }
        func transactionCompleted(opCode: UInt8) {}
    }
    func testContextDeleteSeparatesTypesAndProtectsDeviceRoots() throws {
        let root=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let device=root.appendingPathComponent("DD")
        try FileManager.default.createDirectory(at: device.appendingPathComponent("empty"),withIntermediateDirectories:true)
        defer { try? FileManager.default.removeItem(at:root) }
        let capture=Capture()
        let host=DriveWireHost(delegate:capture)
        host.rfmRootPath=root.path
        func request(_ bytes:[UInt8])->Data {
            capture.reply.removeAll()
            for byte in bytes { var data=Data([byte]);host.send(data:&data) }
            return capture.reply
        }
        func context(_ op:UInt8,_ mode:UInt8,_ name:String)->Data {
            request([0xd6,op,1,1,0,0,0,mode]+Array((name+"\r").utf8))
        }
        XCTAssertEqual(context(0x15,2,"/DD/empty"),Data([214]))
        XCTAssertEqual(context(0x12,0x81,"/DD/empty"),Data([0]))
        let fd=request([0xd6,0x0b,1,0x0f,1,0])
        XCTAssertEqual(fd.count,256);XCTAssertEqual(fd.first.map{$0&0x80},0x80)
        XCTAssertEqual(context(0x15,0x82,"/DD/empty"),Data([253]))
        XCTAssertEqual(request([0xd6,0x0d,1]),Data([0]))
        XCTAssertEqual(context(0x15,0x82,"/DD/empty"),Data([0]))
        try Data("keep".utf8).write(to:device.appendingPathComponent("file"))
        XCTAssertEqual(context(0x15,0x82,"/DD/file"),Data([214]))
        XCTAssertEqual(context(0x15,2,"/DD/file"),Data([0]))
        try FileManager.default.createDirectory(at:device.appendingPathComponent("full"),withIntermediateDirectories:false)
        try Data("keep".utf8).write(to:device.appendingPathComponent("full/file"))
        XCTAssertEqual(context(0x15,2,"/DD/full"),Data([214]))
        XCTAssertEqual(context(0x15,0x82,"/DD/full"),Data([238]))
        XCTAssertEqual(request([0xd6,5,0,1,0,2]+Array("/DD/full\r".utf8)),Data([215]))
        XCTAssertEqual(context(0x15,0x82,"/DD"),Data([214]))
        XCTAssertEqual(context(0x15,0x82,"/DD/full/.."),Data([214]))
        XCTAssertTrue(FileManager.default.fileExists(atPath:device.appendingPathComponent("full/file").path))
        try FileManager.default.createDirectory(at:device.appendingPathComponent("legacy"),withIntermediateDirectories:false)
        XCTAssertEqual(request([0xd6,5,0,1,0,2]+Array("/DD/legacy\r".utf8)),Data([0]))
        #if !os(Windows)
        try FileManager.default.createSymbolicLink(atPath:device.appendingPathComponent("link").path,withDestinationPath:device.appendingPathComponent("full").path)
        XCTAssertEqual(context(0x12,0x81,"/DD/link"),Data([0]))
        let linkFD=request([0xd6,0x0b,1,0x0f,1,0])
        XCTAssertEqual(linkFD.count,256);XCTAssertEqual(linkFD.first.map{$0&0x80},0)
        XCTAssertEqual(request([0xd6,0x0d,1]),Data([0]))
        XCTAssertEqual(context(0x15,0x82,"/DD/link"),Data([214]))
        XCTAssertEqual(context(0x15,2,"/DD/link"),Data([0]))
        XCTAssertTrue(FileManager.default.fileExists(atPath:device.appendingPathComponent("full/file").path))
        #endif
    }
}
