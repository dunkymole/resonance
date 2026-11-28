import XCTest
@testable import Resonance

final class SessionTests: XCTestCase {
    @MainActor func testPracticePausesAndExportsOriginalPackets() throws {
        let session = Session()
        session.notes = "Development test fixture"
        session.start(calibration:false,pattern:[2.1,0,3.2,0],minutes:1)
        XCTAssertTrue(session.active, session.error)
        session.strap.receive(Data([0x10,60,0,4,128,3]))
        session.pauseResume()
        XCTAssertTrue(session.paused)
        session.strap.receive(Data([0x10,60,0,4]))
        session.pauseResume()
        session.advance("stopped",stop:true)
        XCTAssertFalse(session.active)
        XCTAssertEqual(session.error,"")
        let url=try XCTUnwrap(session.files.first)
        defer {try? FileManager.default.removeItem(at:url)}
        let record=try XCTUnwrap(JSONSerialization.jsonObject(with:Data(contentsOf:url)) as? Row)
        let stages=try XCTUnwrap(record["stages"] as? [Row])
        let packets=try XCTUnwrap(stages.first?["rawPackets"] as? [Row])
        XCTAssertEqual(packets.count,1)
        XCTAssertEqual(packets.first?["rr"] as? [Int],[1024,896])
        XCTAssertEqual(stages.first?["interrupted"] as? Bool,true)
        XCTAssertEqual(record["notes"] as? String,"Development test fixture")
    }
}

