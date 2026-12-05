import Foundation

public struct Fix {
    public let time: Date, accuracy: Double, speed: Double?, lat: Double, lon: Double
    public init(time: Date, accuracy: Double, speed: Double?, lat: Double, lon: Double) {
        self.time = time; self.accuracy = accuracy; self.speed = speed; self.lat = lat; self.lon = lon
    }
    func distance(to other: Fix) -> Double {
        let r = Double.pi / 180
        let a = pow(sin((other.lat - lat)*r/2), 2) + cos(lat*r)*cos(other.lat*r)*pow(sin((other.lon-lon)*r/2), 2)
        return 12_742_000 * asin(sqrt(max(0, min(1, a))))
    }
}

public struct Trip: Codable, Identifiable, Equatable {
    public let id: UUID, started: Date, ended: Date, meters: Double
    public init(id: UUID = UUID(), started: Date, ended: Date, meters: Double) {
        self.id = id; self.started = started; self.ended = ended; self.meters = meters
    }
}

public struct TripEngine {
    public static let drivingStartSpeed = 10.0 / 3.6
    public static let movingTripSpeed = 2.2
    public struct Active: Codable {
        var id = UUID()
        var started: Date, lastMoving: Date, meters: Double
    }
    private var last: Fix?
    private var candidate: Active?
    public private(set) var active: Active?
    public let parkingSeconds: TimeInterval
    public init(parkingSeconds: TimeInterval = 180, restore: Active? = nil) {
        self.parkingSeconds = parkingSeconds; active = restore
    }
    public mutating func accept(_ fix: Fix) -> Trip? {
        guard (0...40).contains(fix.accuracy), (-90...90).contains(fix.lat), (-180...180).contains(fix.lon) else { return nil }
        let old = last
        let dt = old.map { fix.time.timeIntervalSince($0.time) } ?? 0
        if old != nil && dt <= 0 { return nil }
        let gap = old == nil || dt > 45
        let segment = gap ? 0 : old.map { $0.distance(to: fix) } ?? 0
        guard segment == 0 || segment/dt < 65 else { return nil }
        last = fix
        if gap { candidate = nil }
        let gpsSpeed = fix.speed.flatMap { (0..<65).contains($0) ? $0 : nil }
        let speed = gpsSpeed ?? (!gap && segment >= max(8, fix.accuracy) ? segment/dt : 0)
        // A long callback gap is not proof of parking. Close the stale aggregate,
        // then allow the next valid sequence to start a fresh candidate.
        if let run = active, fix.time.timeIntervalSince(run.lastMoving) >= parkingSeconds,
           gap || speed < Self.movingTripSpeed {
            if speed > Self.drivingStartSpeed {
                candidate = Active(started: fix.time, lastMoving: fix.time, meters: 0)
            }
            return finish()
        }
        if var run = active {
            if speed >= Self.movingTripSpeed {
                run.lastMoving = fix.time
                if segment >= 3 { run.meters += segment }
            }
            active = run
        } else if speed > Self.drivingStartSpeed {
            if var run = candidate {
                run.lastMoving = fix.time
                if segment >= 3 { run.meters += segment }
                candidate = run
                if fix.time.timeIntervalSince(run.started) >= 6 {
                    active = run; candidate = nil
                }
            } else {
                candidate = Active(started: fix.time, lastMoving: fix.time, meters: 0)
            }
        } else { candidate = nil }
        return nil
    }
    public mutating func finish() -> Trip? {
        guard let a = active else { return nil }
        active = nil
        guard a.meters >= 100 else { return nil }
        return Trip(id: a.id, started: a.started, ended: a.lastMoving, meters: a.meters)
    }
}

public enum Ledger {
    public static func cents(km: Decimal, rate: Decimal, price: Decimal) -> Int {
        // L/100 km and dollars/L: division and cent conversion cancel.
        var cents = km * rate * price
        var rounded = Decimal()
        NSDecimalRound(&rounded, &cents, 0, .plain)
        return NSDecimalNumber(decimal: rounded).intValue
    }
    public static var calendar: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/Toronto") ?? .current
        c.firstWeekday = 1
        return c
    }
    public static func week(_ date: Date) -> DateInterval? {
        calendar.dateInterval(of: .weekOfYear, for: date)
    }
    public static func day(_ date: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.calendar = calendar
        f.timeZone = calendar.timeZone
        f.dateFormat = "yyyy-MM-dd"
        return f.string(from: date)
    }
}
