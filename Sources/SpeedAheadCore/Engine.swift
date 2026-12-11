import Foundation

public struct Point: Codable, Equatable, Sendable {
    public let lat: Double, lon: Double
    public init(lat: Double, lon: Double) { self.lat = lat; self.lon = lon }
    public func offset(from p: Point) -> (Double, Double) {
        ((lon-p.lon)*111_320*cos(p.lat * .pi/180), (lat-p.lat)*111_320)
    }
    public func distance(to p: Point) -> Double { let (x,y) = offset(from:p); return hypot(x,y) }
}
public struct Road: Decodable, Sendable {
    public let id: String, geometry: [Point?], tags: [String:String]
    public init(id:String, geometry:[Point?], tags:[String:String]) { self.id=id; self.geometry=geometry; self.tags=tags }
    public var name: String { tags["name"] ?? "Unnamed road" }
    public var limit: Int? {
        guard let raw=tags["maxspeed"], raw.hasSuffix(" mph"), let n=Int(raw.dropLast(4)), (5...85).contains(n) else { return nil }
        return n
    }
}
public struct RoadResponse: Decodable, Sendable { public let provider: String; public let elements: [Road] }
public struct Fix: Sendable {
    public let point: Point, accuracy: Double, heading: Double?, speedMPH: Double?, timestamp: Date
    public init(point:Point, accuracy:Double, heading:Double?, speedMPH:Double?, timestamp:Date = Date()) { self.point=point; self.accuracy=accuracy; self.heading=heading; self.speedMPH=speedMPH; self.timestamp=timestamp }
}
public struct Match: Equatable, Sendable { public let name:String; public let limit:Int?; public let offset:Double; public let directional:Bool }
public enum Engine {
    public static func match(_ fix:Fix, roads:[Road], now:Date=Date()) -> Match? {
        guard fix.accuracy >= 0, fix.accuracy <= 35, abs(now.timeIntervalSince(fix.timestamp)) <= 15 else { return nil }
        let heading=fix.heading.flatMap { $0.isFinite && (0..<360).contains($0) ? $0 : nil }
        struct Candidate { let road:Road; let distance:Double; let score:Double }
        var candidates:[Candidate]=[]
        for road in roads {
            guard road.geometry.count > 1 else { continue }
            var best:Candidate?
            for i in 1..<road.geometry.count {
                guard let a=road.geometry[i-1],let b=road.geometry[i] else { continue }
                let (ax,ay)=a.offset(from:fix.point), (bx,by)=b.offset(from:fix.point)
                let dx=bx-ax,dy=by-ay,den=dx*dx+dy*dy
                guard den>0.25 else { continue }
                let u=max(0,min(1,-(ax*dx+ay*dy)/den)); let d=hypot(ax+u*dx,ay+u*dy)
                guard d <= (heading == nil ? 15 : 30) else { continue }
                var angle=0.0
                if let heading {
                    let f=(atan2(dx,dy)*180 / .pi+360).truncatingRemainder(dividingBy:360)
                    let rev=(f+180).truncatingRemainder(dividingBy:360)
                    let diff:(Double)->Double = { abs(($0-heading+540).truncatingRemainder(dividingBy:360)-180) }
                    switch road.tags["oneway"] { case "yes": angle=diff(f); case "-1":angle=diff(rev); default:angle=min(diff(f),diff(rev)) }
                    guard angle<=40 else { continue }
                }
                let c=Candidate(road:road,distance:d,score:d+angle*0.22)
                if best == nil || c.score < best!.score { best=c }
            }
            if let best { candidates.append(best) }
        }
        candidates.sort { $0.score < $1.score }
        guard let a=candidates.first else { return nil }
        if heading == nil && (fix.accuracy>10 || a.distance>8) { return nil }
        let margin=heading == nil ? max(7,fix.accuracy+5) : 5
        let close=candidates.filter { $0.score-a.score < margin }
        guard close.allSatisfy({$0.road.name == a.road.name}) else { return nil }
        let limit=close.allSatisfy({$0.road.limit == a.road.limit}) ? a.road.limit : nil
        return Match(name:a.road.name,limit:limit,offset:a.distance,directional:heading != nil)
    }
    public static func refreshDue(fix:Fix, center:Point?, last:Date?, now:Date=Date()) -> Bool {
        guard fix.accuracy>=0,fix.accuracy<=35,abs(now.timeIntervalSince(fix.timestamp))<=15 else { return false }
        if let last, now.timeIntervalSince(last)<60 { return false }
        return center.map{fix.point.distance(to:$0)>=1500} ?? true
    }
}
public struct Zone: Identifiable, Equatable, Sendable { public var id:Double { mile }; public let mile:Double; public let limit:Int; public init(mile:Double,limit:Int){self.mile=mile;self.limit=limit} }
public enum Replay {
    public static let zones=[Zone(mile:0,limit:40),Zone(mile:0.5,limit:30),Zone(mile:1.5,limit:45),Zone(mile:2.6,limit:35)]
    public static func current(at mile:Double)->Int { zones.last(where:{$0.mile<=mile})?.limit ?? 40 }
    public static func upcoming(at mile:Double, routeStarted:Bool)->[Zone] { routeStarted ? zones.filter{$0.mile>mile}.map{Zone(mile:$0.mile-mile,limit:$0.limit)} : [] }
}
