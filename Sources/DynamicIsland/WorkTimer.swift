import AppKit
import Combine
import IslandCore

/// Tracks work time automatically: counts while you're using the Mac, stops when the screen locks,
/// the Mac sleeps, or you've been idle for a while (idle time is taken back off). At the end-of-day
/// time it writes "Work Hours.xlsx" with one row per day.
@MainActor
final class WorkTimer: ObservableObject {
    enum Status: Equatable { case off, tracking, idle, away }

    @Published private(set) var status: Status = .off
    @Published private(set) var log = WorkLog()
    @Published private(set) var lastExport: Date?
    @Published private(set) var exportError: String?

    private let settings: SettingsStore
    private let logURL: URL
    private var tick: Timer?
    private var screenLocked = false
    private var asleep = false
    private var lastSave = Date.distantPast
    private var observers: [NSObjectProtocol] = []
    private var cancellables: Set<AnyCancellable> = []

    nonisolated static let defaultLogURL: URL = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("DynamicIsland", isDirectory: true).appendingPathComponent("worklog.json")
    }()

    init(settings: SettingsStore, logURL: URL = WorkTimer.defaultLogURL) {
        self.settings = settings
        self.logURL = logURL
        load()
        // Anything still "open" from last time ended when we last saw you working.
        log.closeOpenSession()
        save()

        observeSystem()
        settings.$enabledTabs
            .map { $0.contains(.timer) }
            .removeDuplicates()
            .sink { [weak self] on in on ? self?.start() : self?.stop() }
            .store(in: &cancellables)
    }

    var spreadsheetURL: URL { settings.workSheetFolder.appendingPathComponent("Work Hours.xlsx") }

    func workedToday(now: Date = Date()) -> TimeInterval {
        log.worked(on: now, now: now)
    }

    /// Start time of today's first session (including the current one).
    func firstStartToday(now: Date = Date()) -> Date? {
        let today = Calendar.current.startOfDay(for: now)
        // Saved sessions are split at midnight; an open one may have begun yesterday, so clamp it.
        let starts = log.sessions.map(\.start).filter { $0 >= today } + [log.openSession.map { max($0.start, today) }].compactMap { $0 }
        return starts.min()
    }

    // MARK: Lifecycle

    private func start() {
        guard tick == nil else { return }
        let timer = Timer(timeInterval: 15, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.update() }
        }
        RunLoop.main.add(timer, forMode: .common)
        tick = timer
        update()
    }

    /// Timer feature turned off: stop counting (what's recorded stays).
    private func stop() {
        tick?.invalidate()
        tick = nil
        endSession(at: Date())
        status = .off
    }

    /// Call on quit so the current stretch is saved and the sheet is up to date.
    func shutdown() {
        endSession(at: Date())
        if !log.sessions.isEmpty { export() }
    }

    // MARK: Tracking

    /// Seconds since the last keyboard, mouse or trackpad input (no permission needed).
    private var idleSeconds: TimeInterval {
        CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: CGEventType(rawValue: ~0)!)
    }

    private func update(now: Date = Date()) {
        guard tick != nil else { return }
        let idleLimit = TimeInterval(settings.idleMinutes * 60)
        let idle = idleSeconds

        if screenLocked || asleep {
            endSession(at: now)
            status = .away
        } else if idle >= idleLimit {
            // Went idle: the session really ended at the last input.
            endSession(at: now.addingTimeInterval(-idle))
            status = .idle
        } else {
            if log.openSession == nil {
                log.openSession = WorkSession(start: now.addingTimeInterval(-min(idle, 15)), end: now)
            }
            log.openSession?.end = now
            status = .tracking
            if now.timeIntervalSince(lastSave) >= 60 { save() }
        }
        exportIfDayEnded(now: now)
    }

    private func endSession(at end: Date) {
        guard var open = log.openSession else { return }
        open.end = max(open.start, end)
        log.openSession = open
        log.closeOpenSession()
        save()
    }

    private func observeSystem() {
        let ws = NSWorkspace.shared.notificationCenter
        let dnc = DistributedNotificationCenter.default()
        func on(_ center: NotificationCenter, _ name: Notification.Name, _ body: @escaping (WorkTimer) -> Void) {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { if let self { body(self) } }
            })
        }
        on(ws, NSWorkspace.willSleepNotification) { $0.asleep = true; $0.update() }
        on(ws, NSWorkspace.screensDidSleepNotification) { $0.asleep = true; $0.update() }
        on(ws, NSWorkspace.didWakeNotification) { $0.asleep = false; $0.update() }
        on(ws, NSWorkspace.screensDidWakeNotification) { $0.asleep = false; $0.update() }
        on(dnc, Notification.Name("com.apple.screenIsLocked")) { $0.screenLocked = true; $0.update() }
        on(dnc, Notification.Name("com.apple.screenIsUnlocked")) { $0.screenLocked = false; $0.update() }
    }

    // MARK: Export

    /// Writes the sheet once a day, the first time we're running at or after the end-of-day time.
    private func exportIfDayEnded(now: Date) {
        let calendar = Calendar.current
        let endToday = calendar.startOfDay(for: now).addingTimeInterval(TimeInterval(settings.workDayEndMinutes * 60))
        guard now >= endToday else { return }
        if let lastExport, lastExport >= endToday { return }
        export(now: now)
    }

    /// Rebuilds the whole sheet from the log (today included, up to now).
    func export(now: Date = Date()) {
        var snapshot = log
        if let open = snapshot.openSession {
            snapshot.openSession = WorkSession(start: open.start, end: max(open.end, now))
            snapshot.closeOpenSession()
        }
        do {
            try FileManager.default.createDirectory(at: settings.workSheetFolder, withIntermediateDirectories: true)
            try WorkHoursSpreadsheet.xlsx(for: snapshot.summaries()).write(to: spreadsheetURL, options: .atomic)
            lastExport = now
            exportError = nil
        } catch {
            exportError = error.localizedDescription
        }
    }

    func revealSpreadsheet() {
        if FileManager.default.fileExists(atPath: spreadsheetURL.path) {
            NSWorkspace.shared.activateFileViewerSelecting([spreadsheetURL])
        } else {
            NSWorkspace.shared.open(settings.workSheetFolder)
        }
    }

    // MARK: Persistence

    private func load() {
        guard let data = try? Data(contentsOf: logURL) else { return }
        log = (try? JSONDecoder().decode(WorkLog.self, from: data)) ?? WorkLog()
    }

    private func save() {
        lastSave = Date()
        do {
            try FileManager.default.createDirectory(at: logURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(log).write(to: logURL, options: .atomic)
        } catch {
            NSLog("WorkTimer save failed: \(error)")
        }
    }
}
