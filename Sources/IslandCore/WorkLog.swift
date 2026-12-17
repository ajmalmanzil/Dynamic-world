import Foundation

/// A stretch of time you were actively at the Mac.
public struct WorkSession: Codable, Equatable {
    public var start: Date
    public var end: Date

    public init(start: Date, end: Date) {
        self.start = start
        self.end = end
    }

    public var duration: TimeInterval { max(0, end.timeIntervalSince(start)) }
}

/// One row of the spreadsheet.
public struct DaySummary: Equatable {
    public var day: Date            // start of the day
    public var firstStart: Date
    public var lastEnd: Date
    public var worked: TimeInterval
    public var sessionCount: Int

    /// Time between the first start and last finish that wasn't worked.
    public var breaks: TimeInterval { max(0, lastEnd.timeIntervalSince(firstStart) - worked) }
}

/// Every work session recorded, plus the one in progress (so a crash loses at most a minute).
public struct WorkLog: Codable, Equatable {
    public private(set) var sessions: [WorkSession] = []
    /// The session currently being tracked; its `end` is refreshed while you work.
    public var openSession: WorkSession?

    public init() {}

    /// Records a finished session, split at midnight so each piece counts on its own day.
    /// Sessions shorter than a second are ignored.
    public mutating func add(_ session: WorkSession, calendar: Calendar = .current) {
        var start = session.start
        while start < session.end {
            let nextMidnight = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: start))!
            let end = min(session.end, nextMidnight)
            if end.timeIntervalSince(start) >= 1 { sessions.append(WorkSession(start: start, end: end)) }
            start = end
        }
    }

    /// Closes the open session at its last refreshed `end` (e.g. after a crash or quit).
    public mutating func closeOpenSession(calendar: Calendar = .current) {
        if let open = openSession { add(open, calendar: calendar) }
        openSession = nil
    }

    /// Worked time on `day`, including the open session's share of that day up to `now`.
    public func worked(on day: Date, now: Date, calendar: Calendar = .current) -> TimeInterval {
        let dayStart = calendar.startOfDay(for: day)
        let dayEnd = calendar.date(byAdding: .day, value: 1, to: dayStart)!
        var all = sessions
        if var open = openSession {
            open.end = max(open.end, now)
            all.append(open)
        }
        return all.reduce(0) { total, s in
            let overlap = min(s.end, dayEnd).timeIntervalSince(max(s.start, dayStart))
            return total + max(0, overlap)
        }
    }

    /// One summary per day that has recorded work, oldest first. Ignores the open session.
    public func summaries(calendar: Calendar = .current) -> [DaySummary] {
        let byDay = Dictionary(grouping: sessions) { calendar.startOfDay(for: $0.start) }
        return byDay.keys.sorted().map { day in
            let list = byDay[day]!
            return DaySummary(day: day,
                              firstStart: list.map(\.start).min()!,
                              lastEnd: list.map(\.end).max()!,
                              worked: list.reduce(0) { $0 + $1.duration },
                              sessionCount: list.count)
        }
    }
}
