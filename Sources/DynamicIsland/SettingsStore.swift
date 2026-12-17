import IslandCore
import ServiceManagement
import SwiftUI

enum DotColor: String, CaseIterable, Identifiable {
    case white, amber, green, cyan
    var id: String { rawValue }
    var title: String { rawValue.capitalized }

    var color: Color {
        switch self {
        case .white: return .white
        case .amber: return Color(red: 1.0, green: 0.72, blue: 0.2)
        case .green: return Color(red: 0.3, green: 1.0, blue: 0.45)
        case .cyan: return Color(red: 0.35, green: 0.85, blue: 1.0)
        }
    }
}

@MainActor
final class SettingsStore: ObservableObject {
    static let maxVisibleCities = 3

    @Published var cities: [City] { didSet { saveCities() } }
    @Published var dotColor: DotColor { didSet { defaults.set(dotColor.rawValue, forKey: Keys.dotColor) } }
    /// Features shown in the island. Turning one off hides its tab and stops its background work.
    /// Saved as the *disabled* set, so features added in later versions start switched on.
    @Published private(set) var enabledTabs: Set<IslandTab> {
        didSet { defaults.set(Set(IslandTab.allCases).subtracting(enabledTabs).map(\.rawValue), forKey: Keys.disabledTabs) }
    }
    /// Show an island on every connected display, not just the built-in one.
    @Published var showOnExternalDisplays: Bool {
        didSet { defaults.set(showOnExternalDisplays, forKey: Keys.showOnExternalDisplays) }
    }
    /// Work timer: time of day (minutes after midnight) when the day's sheet is written.
    @Published var workDayEndMinutes: Int { didSet { defaults.set(workDayEndMinutes, forKey: Keys.workDayEnd) } }
    /// Work timer: minutes without keyboard/mouse input before you count as away.
    @Published var idleMinutes: Int { didSet { defaults.set(idleMinutes, forKey: Keys.idleMinutes) } }
    /// Work timer: folder that holds "Work Hours.xlsx".
    @Published var workSheetFolder: URL { didSet { defaults.set(workSheetFolder.path, forKey: Keys.workSheetFolder) } }
    @Published private(set) var launchAtLogin = SMAppService.mainApp.status == .enabled
    @Published private(set) var launchAtLoginError: String?

    private let defaults: UserDefaults
    private enum Keys {
        static let cities = "cities", dotColor = "dotColor", enabledTabs = "enabledTabs", disabledTabs = "disabledTabs"
        static let workDayEnd = "workDayEndMinutes", idleMinutes = "idleMinutes", workSheetFolder = "workSheetFolder"
        static let showOnExternalDisplays = "showOnExternalDisplays"
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let data = defaults.data(forKey: Keys.cities),
           let saved = try? JSONDecoder().decode([City].self, from: data) {
            cities = saved
        } else {
            cities = [.newDelhi]
        }
        dotColor = DotColor(rawValue: defaults.string(forKey: Keys.dotColor) ?? "") ?? .white
        let disabled: Set<IslandTab>
        if let saved = defaults.stringArray(forKey: Keys.disabledTabs) {
            disabled = Set(saved.compactMap(IslandTab.init(rawValue:)))
        } else if let oldEnabled = defaults.stringArray(forKey: Keys.enabledTabs) {
            // Older versions saved the enabled set of these four features.
            let known: Set<IslandTab> = [.clock, .todo, .meetings, .screenshots]
            disabled = known.subtracting(oldEnabled.compactMap(IslandTab.init(rawValue:)))
        } else {
            disabled = []
        }
        let enabled = Set(IslandTab.allCases).subtracting(disabled)
        enabledTabs = enabled.isEmpty ? Set(IslandTab.allCases) : enabled
        showOnExternalDisplays = defaults.object(forKey: Keys.showOnExternalDisplays) as? Bool ?? true
        workDayEndMinutes = defaults.object(forKey: Keys.workDayEnd) as? Int ?? 18 * 60
        idleMinutes = defaults.object(forKey: Keys.idleMinutes) as? Int ?? 5
        let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        workSheetFolder = defaults.string(forKey: Keys.workSheetFolder).map { URL(fileURLWithPath: $0, isDirectory: true) }
            ?? documents.appendingPathComponent("Dynamic Island", isDirectory: true)
    }

    /// Enabled features in tab-bar order.
    var visibleTabs: [IslandTab] { IslandTab.allCases.filter(enabledTabs.contains) }

    func isEnabled(_ tab: IslandTab) -> Bool { enabledTabs.contains(tab) }

    /// The last enabled feature can't be switched off, so the island always has something to show.
    func setEnabled(_ tab: IslandTab, _ enabled: Bool) {
        if enabled {
            enabledTabs.insert(tab)
        } else if enabledTabs.count > 1 {
            enabledTabs.remove(tab)
        }
    }

    func addCity(_ city: City) {
        guard !cities.contains(city) else { return }
        cities.append(city)
    }

    func removeCity(_ city: City) {
        cities.removeAll { $0 == city }
    }

    func moveCities(from source: IndexSet, to destination: Int) {
        cities.move(fromOffsets: source, toOffset: destination)
    }

    func setLaunchAtLogin(_ enabled: Bool) {
        do {
            if enabled { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            launchAtLoginError = nil
        } catch {
            launchAtLoginError = error.localizedDescription
        }
        launchAtLogin = SMAppService.mainApp.status == .enabled
    }

    private func saveCities() {
        defaults.set(try? JSONEncoder().encode(cities), forKey: Keys.cities)
    }
}
