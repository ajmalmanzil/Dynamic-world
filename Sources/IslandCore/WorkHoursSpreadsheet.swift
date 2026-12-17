import Foundation

/// Builds "Work Hours.xlsx": one row per day plus a totals row.
/// Dates, times and durations are real Excel values, so the sheet can be sorted and summed.
public enum WorkHoursSpreadsheet {
    public static let columns = ["Date", "Day", "Started", "Finished", "Hours worked", "Hours (decimal)", "Breaks", "Sessions"]

    public static func xlsx(for days: [DaySummary], calendar: Calendar = .current) -> Data {
        ZipArchive.make(entries: [
            ("[Content_Types].xml", Data(contentTypes.utf8)),
            ("_rels/.rels", Data(rootRels.utf8)),
            ("xl/workbook.xml", Data(workbook.utf8)),
            ("xl/_rels/workbook.xml.rels", Data(workbookRels.utf8)),
            ("xl/styles.xml", Data(styles.utf8)),
            ("xl/worksheets/sheet1.xml", Data(sheet(for: days, calendar: calendar).utf8)),
        ])
    }

    // MARK: Values

    /// Excel stores dates as days since 1899-12-30, in local time.
    static func serialDay(_ date: Date, calendar: Calendar) -> Int {
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(identifier: "UTC")!
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        let epoch = utc.date(from: DateComponents(year: 1899, month: 12, day: 30))!
        return utc.dateComponents([.day], from: epoch, to: utc.date(from: c)!).day!
    }

    /// Time of day as a fraction of a day.
    static func timeFraction(_ date: Date, calendar: Calendar) -> Double {
        date.timeIntervalSince(calendar.startOfDay(for: date)) / 86_400
    }

    static func decimalHours(_ seconds: TimeInterval) -> Double {
        (seconds / 3600 * 100).rounded() / 100
    }

    /// "24:43" for 24h 43m.
    static func hoursMinutesText(_ seconds: TimeInterval) -> String {
        let minutes = Int((seconds / 60).rounded())
        return String(format: "%d:%02d", minutes / 60, minutes % 60)
    }

    static func weekday(_ date: Date, calendar: Calendar) -> String {
        let f = DateFormatter()
        f.calendar = calendar
        f.timeZone = calendar.timeZone
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "EEE"
        return f.string(from: date)
    }

    // MARK: Sheet

    // Style indexes into cellXfs below.
    private enum Style: Int { case normal = 0, date, time, duration, decimal, header, boldDuration, boldDecimal, bold, boldRight }

    static func sheet(for days: [DaySummary], calendar: Calendar) -> String {
        let letters = ["A", "B", "C", "D", "E", "F", "G", "H"]
        var rows = ["<row r=\"1\">" + columns.enumerated().map { i, title in
            text("\(letters[i])1", title, style: .header)
        }.joined() + "</row>"]

        // Durations are rounded to whole minutes first, so rows, decimal hours and totals always agree.
        func minutes(_ seconds: TimeInterval) -> TimeInterval { (seconds / 60).rounded() * 60 }

        for (i, day) in days.enumerated() {
            let r = i + 2
            rows.append("<row r=\"\(r)\">"
                + number("A\(r)", Double(serialDay(day.day, calendar: calendar)), style: .date)
                + text("B\(r)", weekday(day.day, calendar: calendar))
                + number("C\(r)", timeFraction(day.firstStart, calendar: calendar), style: .time)
                + number("D\(r)", timeFraction(day.lastEnd, calendar: calendar), style: .time)
                + number("E\(r)", minutes(day.worked) / 86_400, style: .duration)
                + number("F\(r)", decimalHours(minutes(day.worked)), style: .decimal)
                + number("G\(r)", minutes(day.breaks) / 86_400, style: .duration)
                + number("H\(r)", Double(day.sessionCount))
                + "</row>")
        }

        if !days.isEmpty {
            let r = days.count + 3 // one blank row, then totals
            let last = days.count + 1
            let worked = days.reduce(0) { $0 + minutes($1.worked) }
            // The h:mm total is plain text: some viewers wrap "[h]:mm" at 24 hours (24:43 shows as 0:43).
            // The decimal total is a formula with its cached result, so previews show it and Excel recalculates.
            rows.append("<row r=\"\(r)\">"
                + text("A\(r)", "Total", style: .bold)
                + text("E\(r)", hoursMinutesText(worked), style: .boldRight)
                + "<c r=\"F\(r)\" s=\"\(Style.boldDecimal.rawValue)\"><f>SUM(F2:F\(last))</f>"
                + "<v>\(days.reduce(0) { $0 + decimalHours(minutes($1.worked)) })</v></c>"
                + "</row>")
        }

        let widths = [12, 6, 10, 10, 14, 16, 10, 10]
        let cols = widths.enumerated().map { i, w in "<col min=\"\(i + 1)\" max=\"\(i + 1)\" width=\"\(w)\" customWidth=\"1\"/>" }.joined()
        return """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main">\
        <sheetViews><sheetView workbookViewId="0"><pane ySplit="1" topLeftCell="A2" activePane="bottomLeft" state="frozen"/></sheetView></sheetViews>\
        <cols>\(cols)</cols><sheetData>\(rows.joined())</sheetData></worksheet>
        """
    }

    private static func number(_ ref: String, _ value: Double, style: Style = .normal) -> String {
        "<c r=\"\(ref)\" s=\"\(style.rawValue)\"><v>\(value)</v></c>"
    }

    private static func text(_ ref: String, _ value: String, style: Style = .normal) -> String {
        "<c r=\"\(ref)\" s=\"\(style.rawValue)\" t=\"inlineStr\"><is><t>\(escape(value))</t></is></c>"
    }

    static func escape(_ s: String) -> String {
        s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;")
    }

    // MARK: Package parts

    private static let contentTypes = """
    <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
    <Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">\
    <Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>\
    <Default Extension="xml" ContentType="application/xml"/>\
    <Override PartName="/xl/workbook.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml"/>\
    <Override PartName="/xl/worksheets/sheet1.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml"/>\
    <Override PartName="/xl/styles.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.styles+xml"/>\
    </Types>
    """

    private static let rootRels = """
    <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
    <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">\
    <Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="xl/workbook.xml"/>\
    </Relationships>
    """

    private static let workbook = """
    <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
    <workbook xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships">\
    <sheets><sheet name="Work Hours" sheetId="1" r:id="rId1"/></sheets><calcPr fullCalcOnLoad="1"/></workbook>
    """

    private static let workbookRels = """
    <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
    <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">\
    <Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet" Target="worksheets/sheet1.xml"/>\
    <Relationship Id="rId2" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/styles" Target="styles.xml"/>\
    </Relationships>
    """

    // cellXfs order must match `Style`.
    private static let styles = """
    <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
    <styleSheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main">\
    <numFmts count="4"><numFmt numFmtId="164" formatCode="yyyy-mm-dd"/><numFmt numFmtId="165" formatCode="hh:mm"/>\
    <numFmt numFmtId="166" formatCode="[h]:mm"/><numFmt numFmtId="167" formatCode="0.00"/></numFmts>\
    <fonts count="2"><font><sz val="12"/><name val="Calibri"/></font><font><b/><sz val="12"/><name val="Calibri"/></font></fonts>\
    <fills count="2"><fill><patternFill patternType="none"/></fill><fill><patternFill patternType="gray125"/></fill></fills>\
    <borders count="1"><border><left/><right/><top/><bottom/><diagonal/></border></borders>\
    <cellStyleXfs count="1"><xf numFmtId="0" fontId="0" fillId="0" borderId="0"/></cellStyleXfs>\
    <cellXfs count="10">\
    <xf numFmtId="0" fontId="0" fillId="0" borderId="0" xfId="0"/>\
    <xf numFmtId="164" fontId="0" fillId="0" borderId="0" xfId="0" applyNumberFormat="1"/>\
    <xf numFmtId="165" fontId="0" fillId="0" borderId="0" xfId="0" applyNumberFormat="1"/>\
    <xf numFmtId="166" fontId="0" fillId="0" borderId="0" xfId="0" applyNumberFormat="1"/>\
    <xf numFmtId="167" fontId="0" fillId="0" borderId="0" xfId="0" applyNumberFormat="1"/>\
    <xf numFmtId="0" fontId="1" fillId="0" borderId="0" xfId="0" applyFont="1"/>\
    <xf numFmtId="166" fontId="1" fillId="0" borderId="0" xfId="0" applyNumberFormat="1" applyFont="1"/>\
    <xf numFmtId="167" fontId="1" fillId="0" borderId="0" xfId="0" applyNumberFormat="1" applyFont="1"/>\
    <xf numFmtId="0" fontId="1" fillId="0" borderId="0" xfId="0" applyFont="1"/>\
    <xf numFmtId="0" fontId="1" fillId="0" borderId="0" xfId="0" applyFont="1" applyAlignment="1"><alignment horizontal="right"/></xf>\
    </cellXfs></styleSheet>
    """
}
