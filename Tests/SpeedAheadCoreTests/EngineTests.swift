import XCTest
@testable import SpeedAheadCore
final class EngineTests:XCTestCase {
    let point=Point(lat:42,lon:-78)
    func road(_ name:String="Main", _ limit:String?="30 mph", _ offset:Double=0, _ one:String="no")->Road { Road(id:name,geometry:[Point(lat:41.999,lon:-78+offset),Point(lat:42.001,lon:-78+offset)],tags:["name":name,"oneway":one].merging(limit.map{["maxspeed":$0]} ?? [:]){a,_ in a}) }
    func fix(_ heading:Double?=0, _ accuracy:Double=5, _ age:Double=0)->Fix {Fix(point:point,accuracy:accuracy,heading:heading,speedMPH:25,timestamp:Date().addingTimeInterval(-age))}
    func testMatch(){XCTAssertEqual(Engine.match(fix(),roads:[road()])?.limit,30)}
    func testMissingLimit(){let m=Engine.match(fix(),roads:[road("Main",nil)]);XCTAssertEqual(m?.name,"Main");XCTAssertNil(m?.limit)}
    func testAmbiguity(){XCTAssertNil(Engine.match(fix(),roads:[road(),road("Other","40 mph",0.00001)]))}
    func testStale(){XCTAssertNil(Engine.match(fix(0,5,30),roads:[road()]))}
    func testWrongDirection(){XCTAssertNil(Engine.match(fix(180),roads:[road("Main","30 mph",0,"yes")]))}
    func testStationary(){XCTAssertEqual(Engine.match(fix(nil),roads:[road()])?.directional,false)}
    func testPoorAccuracy(){XCTAssertNil(Engine.match(fix(0,80),roads:[road()]))}
    func testRateLimit(){XCTAssertFalse(Engine.refreshDue(fix:fix(),center:nil,last:Date()));XCTAssertTrue(Engine.refreshDue(fix:fix(),center:nil,last:nil))}
    func testReplayGate(){XCTAssertTrue(Replay.upcoming(at:0,routeStarted:false).isEmpty);XCTAssertEqual(Replay.upcoming(at:0,routeStarted:true).first?.limit,30)}
}
