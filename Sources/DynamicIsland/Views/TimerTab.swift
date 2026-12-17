import IslandCore
import SwiftUI

struct TimerTab: View {
    @ObservedObject var timer: WorkTimer
    @ObservedObject var settings: SettingsStore

    static let contentHeight: CGFloat = ClockTab.mainClockHeight + 12 + 22

    var body: some View {
        TimelineView(.periodic(from: .now, by: 15)) { context in
            VStack(spacing: 12) {
                HStack(alignment: .center, spacing: 12) {
                    VStack(alignment: .leading, spacing: 5) {
                        HStack(spacing: 6) {
                            Circle().fill(statusColor).frame(width: 6, height: 6)
                            Text(statusText).font(.system(size: 12, weight: .semibold))
                        }
                        Text(startedText(now: context.date)).font(.system(size: 11)).opacity(0.55)
                        Text("Sheet written at \(Self.clock(minutes: settings.workDayEndMinutes))")
                            .font(.system(size: 11)).opacity(0.55)
                    }
                    Spacer(minLength: 0)
                    HStack(alignment: .center, spacing: 8) {
                        RecordingDot(isRecording: timer.status == .tracking)
                        DotMatrixText(text: Self.hoursMinutes(timer.workedToday(now: context.date)),
                                      color: settings.dotColor.color, dot: 3, spacing: 1.5)
                    }
                }
                .frame(height: ClockTab.mainClockHeight)

                HStack(spacing: 8) {
                    Button("Export now") { timer.export() }
                    Button("Show in Finder") { timer.revealSpreadsheet() }
                    Spacer()
                    if let error = timer.exportError {
                        Text(error).font(.system(size: 10)).foregroundStyle(.red).lineLimit(1)
                    } else if let last = timer.lastExport {
                        Text("Saved \(WorldClock.timeString(last, in: .current))").font(.system(size: 10)).opacity(0.5)
                    }
                }
                .controlSize(.small)
                .frame(height: 22)
            }
            .padding(.horizontal, 6)
        }
    }

    private var statusText: String {
        switch timer.status {
        case .tracking: return "Tracking"
        case .idle: return "Paused · idle"
        case .away: return "Paused · away"
        case .off: return "Off"
        }
    }

    private var statusColor: Color {
        switch timer.status {
        case .tracking: return .green
        case .idle, .away: return .orange
        case .off: return .gray
        }
    }

    private func startedText(now: Date) -> String {
        guard let first = timer.firstStartToday(now: now) else { return "No work tracked yet today" }
        return "Started today at \(WorldClock.timeString(first, in: .current))"
    }

    /// "06:42" — hours and minutes worked.
    static func hoursMinutes(_ seconds: TimeInterval) -> String {
        let minutes = Int(seconds) / 60
        return String(format: "%02d:%02d", minutes / 60, minutes % 60)
    }

    static func clock(minutes: Int) -> String {
        String(format: "%02d:%02d", minutes / 60, minutes % 60)
    }
}

/// Small green dot that softly pulses while time is being recorded; dims when paused.
private struct RecordingDot: View {
    var isRecording: Bool
    @State private var pulse = false

    var body: some View {
        Circle()
            .fill(isRecording ? Color.green : Color.gray.opacity(0.5))
            .frame(width: 6, height: 6)
            .shadow(color: isRecording ? .green.opacity(0.8) : .clear, radius: 3)
            .opacity(isRecording && pulse ? 0.35 : 1)
            .animation(isRecording ? .easeInOut(duration: 0.9).repeatForever(autoreverses: true) : .default,
                       value: pulse)
            .onAppear { pulse = isRecording }
            .onChange(of: isRecording) { _, on in pulse = on }
            .help(isRecording ? "Recording" : "Paused")
            .accessibilityLabel(isRecording ? "Recording" : "Paused")
    }
}
