import XCTest
@testable import IslandCore

final class WorkLogTests: XCTestCase {
    var calendar: Calendar!

    override func setUp() {
        calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Berlin")!
    }

    private func at(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute))!
    }

    func testSummariesPerDayWithBreaks() {
        var log = WorkLog()
        log.add(WorkSession(start: at(17, 9), end: at(17, 12, 30)), calendar: calendar)
        log.add(WorkSession(start: at(17, 13, 15), end: at(17, 18)), calendar: calendar)
        log.add(WorkSession(start: at(16, 10), end: at(16, 11)), calendar: calendar)

        let days = log.summaries(calendar: calendar)
        XCTAssertEqual(days.map(\.day), [at(16, 0), at(17, 0)])
        let today = days[1]
        XCTAssertEqual(today.firstStart, at(17, 9))
        XCTAssertEqual(today.lastEnd, at(17, 18))
        XCTAssertEqual(today.worked, 3.5 * 3600 + 4.75 * 3600)
        XCTAssertEqual(today.breaks, 45 * 60)
        XCTAssertEqual(today.sessionCount, 2)
    }

    func testSessionAcrossMidnightIsSplit() {
        var log = WorkLog()
        log.add(WorkSession(start: at(17, 23), end: at(18, 1, 30)), calendar: calendar)
        let days = log.summaries(calendar: calendar)
        XCTAssertEqual(days.map(\.worked), [3600, 1.5 * 3600])
        XCTAssertEqual(days[1].firstStart, at(18, 0))
    }

    func testTinySessionsIgnored() {
        var log = WorkLog()
        log.add(WorkSession(start: at(17, 9), end: at(17, 9).addingTimeInterval(0.4)), calendar: calendar)
        XCTAssertTrue(log.sessions.isEmpty)
    }

    func testWorkedTodayIncludesOpenSession() {
        var log = WorkLog()
        log.add(WorkSession(start: at(17, 9), end: at(17, 10)), calendar: calendar)
        log.openSession = WorkSession(start: at(17, 11), end: at(17, 11, 10))
        XCTAssertEqual(log.worked(on: at(17, 12), now: at(17, 11, 30), calendar: calendar), 3600 + 30 * 60)
        // Open session started yesterday evening only counts from midnight.
        log.openSession = WorkSession(start: at(16, 23), end: at(17, 0, 30))
        XCTAssertEqual(log.worked(on: at(17, 12), now: at(17, 0, 30), calendar: calendar), 3600 + 30 * 60)
    }

    func testCloseOpenSessionCommitsIt() {
        var log = WorkLog()
        log.openSession = WorkSession(start: at(17, 9), end: at(17, 9, 45))
        log.closeOpenSession(calendar: calendar)
        XCTAssertNil(log.openSession)
        XCTAssertEqual(log.sessions, [WorkSession(start: at(17, 9), end: at(17, 9, 45))])
    }

    func testLogRoundTripsThroughJSON() throws {
        var log = WorkLog()
        log.add(WorkSession(start: at(17, 9), end: at(17, 10)), calendar: calendar)
        log.openSession = WorkSession(start: at(17, 11), end: at(17, 11, 5))
        let decoded = try JSONDecoder().decode(WorkLog.self, from: JSONEncoder().encode(log))
        XCTAssertEqual(decoded, log)
    }
}

final class WorkHoursSpreadsheetTests: XCTestCase {
    var calendar: Calendar!

    override func setUp() {
        calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Berlin")!
    }

    func testExcelValues() {
        let day = calendar.date(from: DateComponents(year: 2026, month: 12, day: 17, hour: 15, minute: 0))!
        XCTAssertEqual(WorkHoursSpreadsheet.serialDay(day, calendar: calendar), 46373) // Excel's serial for 2026-12-17
        XCTAssertEqual(WorkHoursSpreadsheet.timeFraction(day, calendar: calendar), 0.625, accuracy: 1e-9)
        XCTAssertEqual(WorkHoursSpreadsheet.decimalHours(7.75 * 3600 + 20), 7.76)
        XCTAssertEqual(WorkHoursSpreadsheet.weekday(day, calendar: calendar), "Thu")
        XCTAssertEqual(WorkHoursSpreadsheet.hoursMinutesText(24 * 3600 + 43 * 60), "24:43")
        XCTAssertEqual(WorkHoursSpreadsheet.escape("R&D <tag>"), "R&amp;D &lt;tag&gt;")
    }

    func testCRC32KnownValue() {
        XCTAssertEqual(ZipArchive.crc32(Data("123456789".utf8)), 0xCBF4_3926)
    }

    func testXlsxIsAValidZipWithWellFormedXML() throws {
        let start = calendar.date(from: DateComponents(year: 2026, month: 12, day: 17, hour: 9))!
        var log = WorkLog()
        log.add(WorkSession(start: start, end: start.addingTimeInterval(8 * 3600)), calendar: calendar)
        let data = WorkHoursSpreadsheet.xlsx(for: log.summaries(calendar: calendar), calendar: calendar)

        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("Work Hours.xlsx")
        try data.write(to: file)

        XCTAssertEqual(try run("/usr/bin/unzip", ["-tq", file.path]), 0, "zip integrity check failed")
        XCTAssertEqual(try run("/usr/bin/unzip", ["-q", file.path, "-d", dir.appendingPathComponent("x").path]), 0)
        for part in ["[Content_Types].xml", "_rels/.rels", "xl/workbook.xml", "xl/_rels/workbook.xml.rels",
                     "xl/styles.xml", "xl/worksheets/sheet1.xml"] {
            let path = dir.appendingPathComponent("x").appendingPathComponent(part).path
            XCTAssertEqual(try run("/usr/bin/xmllint", ["--noout", path]), 0, "\(part) is not well-formed")
        }

        let sheet = try String(contentsOf: dir.appendingPathComponent("x/xl/worksheets/sheet1.xml"), encoding: .utf8)
        XCTAssertTrue(sheet.contains("<v>46373.0</v>"))                 // the date
        XCTAssertTrue(sheet.contains("<v>8.0</v>"))                     // decimal hours
        XCTAssertTrue(sheet.contains("<f>SUM(F2:F2)</f><v>8.0</v>"))    // decimal total, with cached value
        XCTAssertTrue(sheet.contains("<t>8:00</t>"))                    // h:mm total as text
    }

    private func run(_ tool: String, _ args: [String]) throws -> Int32 {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: tool)
        p.arguments = args
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        try p.run()
        p.waitUntilExit()
        return p.terminationStatus
    }
}
