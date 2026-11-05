//
//  HelixUsage.swift
//  Helix
//
//  Records how each app uses the device while it runs (time played, battery drain,
//  temperature, memory) and shows it per app and side by side.
//

import SwiftUI
import os

struct HelixSession: Codable, Identifiable {
    var id = UUID()
    var appKey: String
    var appName: String
    var start: Date
    var end: Date
    var startBattery: Int          // percent, -1 if unknown
    var endBattery: Int
    var charged = false            // was plugged in at any point: drain isn't meaningful
    var maxThermal = 0             // 0 normal, 1 warm, 2 hot, 3 very hot
    var warmSeconds = 0.0          // time spent warm or hotter
    var minFreeMB = Int.max

    var seconds: Double { max(0, end.timeIntervalSince(start)) }
}

/// Lets the sampler ask a multitask app whether its window is still open.
private final class AppBox: @unchecked Sendable {
    let app: LCAppModel
    init(_ app: LCAppModel) { self.app = app }
    func isRunning() async -> Bool { await MainActor.run { app.isAppRunning } }
}

/// Thread-safe: the sampler runs off the main thread, because a full-screen app owns the main one.
final class HelixUsageStore: @unchecked Sendable {
    static let shared = HelixUsageStore()

    private let lock = NSLock()
    private var sessions: [HelixSession] = []
    private let url: URL = {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Helix")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("usage.json")
    }()
    private static let interval: TimeInterval = 60       // one cheap sample a minute
    private static let writeEvery: TimeInterval = 120    // and a disk write at most every two minutes
    private var lastWrite = Date.distantPast

    static var enabled: Bool {
        get { UserDefaults.standard.object(forKey: "helix.recordUsage") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "helix.recordUsage") }
    }

    private init() {
        if let data = try? Data(contentsOf: url), let list = try? JSONDecoder().decode([HelixSession].self, from: data) { sessions = list }
    }

    func all() -> [HelixSession] { lock.lock(); defer { lock.unlock() }; return sessions }

    func clear() {
        lock.lock(); sessions = []; lock.unlock()
        try? FileManager.default.removeItem(at: url)
    }

    private func persistLocked() {
        if sessions.count > 300 { sessions.removeFirst(sessions.count - 300) }
        if let data = try? JSONEncoder().encode(sessions) { try? data.write(to: url, options: .atomic) }
    }

    private static func battery() -> (Int, Bool) {
        let device = UIDevice.current
        let level = device.batteryLevel
        let charging = device.batteryState == .charging || device.batteryState == .full
        return (level < 0 ? -1 : Int((level * 100).rounded()), charging)
    }

    private static func thermalIndex() -> Int {
        switch ProcessInfo.processInfo.thermalState {
        case .nominal: 0
        case .fair: 1
        case .serious: 2
        default: 3
        }
    }

    /// Starts recording for an app that is about to launch. For multitask windows pass `isRunning` so recording stops when the window closes.
    @MainActor func begin(appKey: String, appName: String, watching app: LCAppModel? = nil) {
        let box = app.map(AppBox.init)
        guard Self.enabled else { return }
        UIDevice.current.isBatteryMonitoringEnabled = true
        let (level, charging) = Self.battery()
        let session = HelixSession(appKey: appKey, appName: appName, start: Date(), end: Date(), startBattery: level, endBattery: level,
                                   charged: charging, maxThermal: Self.thermalIndex(), minFreeMB: Int(os_proc_available_memory() / 1_048_576))
        lock.lock(); sessions.append(session); persistLocked(); lastWrite = Date(); lock.unlock()
        let id = session.id
        Task.detached(priority: .background) { [self] in
            var lastTick = Date()
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(Self.interval), tolerance: .seconds(20))
                if !Self.enabled { break }
                let now = Date()
                if let box, now.timeIntervalSince(session.start) > 30, !(await box.isRunning()) { break }
                tick(id: id, elapsed: now.timeIntervalSince(lastTick))
                lastTick = now
            }
        }
    }

    private func tick(id: UUID, elapsed: TimeInterval) {
        let (level, charging) = Self.battery()
        let thermal = Self.thermalIndex()
        let free = Int(os_proc_available_memory() / 1_048_576)
        lock.lock(); defer { lock.unlock() }
        guard let i = sessions.firstIndex(where: { $0.id == id }) else { return }
        sessions[i].end = Date()
        sessions[i].endBattery = level
        if charging { sessions[i].charged = true }
        sessions[i].maxThermal = max(sessions[i].maxThermal, thermal)
        if thermal >= 1 { sessions[i].warmSeconds += elapsed }
        sessions[i].minFreeMB = min(sessions[i].minFreeMB, free)
        if Date().timeIntervalSince(lastWrite) >= Self.writeEvery { persistLocked(); lastWrite = Date() }
    }

    // MARK: Summaries

    struct Summary {
        var sessions = 0
        var seconds = 0.0
        var drainPerHour: Double?     // % per hour, from unplugged sessions of 8+ minutes
        var warmShare = 0.0           // fraction of time warm or hotter
        var maxThermal = 0
        var minFreeMB: Int?
    }

    static func summarize(_ list: [HelixSession]) -> Summary {
        var s = Summary()
        var dropped = 0.0, hours = 0.0
        for x in list {
            s.sessions += 1
            s.seconds += x.seconds
            s.maxThermal = max(s.maxThermal, x.maxThermal)
            if x.minFreeMB != Int.max { s.minFreeMB = min(s.minFreeMB ?? Int.max, x.minFreeMB) }
            if !x.charged, x.startBattery >= 0, x.endBattery >= 0, x.seconds >= 480, x.startBattery >= x.endBattery {
                dropped += Double(x.startBattery - x.endBattery)
                hours += x.seconds / 3600
            }
        }
        if hours > 0, dropped >= 1 { s.drainPerHour = dropped / hours }
        let warm = list.reduce(0.0) { $0 + $1.warmSeconds }
        s.warmShare = s.seconds > 0 ? min(1, warm / s.seconds) : 0
        return s
    }

    func summary(for appKey: String) -> Summary { Self.summarize(all().filter { $0.appKey == appKey }) }

    static func duration(_ seconds: Double) -> String {
        let m = Int(seconds / 60)
        if m < 1 { return "under a minute" }
        if m < 60 { return "\(m) min" }
        let h = m / 60
        return m % 60 == 0 ? "\(h) h" : "\(h) h \(m % 60) min"
    }

    /// One line for an app's card, or nil until there's something to say.
    func line(for appKey: String) -> String? {
        let s = summary(for: appKey)
        guard s.sessions > 0, s.seconds >= 60 else { return nil }
        var parts = ["Played \(Self.duration(s.seconds))"]
        if let d = s.drainPerHour { parts.append(String(format: "about %.0f%% battery an hour", d)) }
        if s.warmShare >= 0.15 { parts.append("runs warm \(Int(s.warmShare * 100))% of the time") }
        return parts.joined(separator: " · ")
    }
}

// MARK: - Usage screen

struct HelixUsageView: View {
    @State private var sessions = HelixUsageStore.shared.all()
    @State private var confirmClear = false

    private var rows: [(name: String, summary: HelixUsageStore.Summary)] {
        Dictionary(grouping: sessions, by: \.appKey).values.map { list in
            (list.last?.appName ?? "App", HelixUsageStore.summarize(list))
        }
        .sorted { $0.summary.seconds > $1.summary.seconds }
    }

    private func thermalWord(_ i: Int) -> String { ["Normal", "Warm", "Hot", "Very hot"][min(max(i, 0), 3)] }
    private func thermalColor(_ i: Int) -> Color { i == 0 ? Helix.ready : (i == 1 ? .yellow : (i == 2 ? .orange : .red)) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                if rows.isEmpty {
                    Text("Nothing recorded yet.").font(.system(size: 16, weight: .semibold)).foregroundStyle(.white)
                    Text("Helix notes how long each app runs, how fast it drains the battery and how warm it gets, starting the next time you open an app. Use an app for ten minutes or more, unplugged, to get a battery figure.")
                        .font(.footnote).foregroundStyle(.white.opacity(0.6))
                } else {
                    Text("Compared across \(rows.count) app\(rows.count == 1 ? "" : "s"), most played first.")
                        .font(.footnote).foregroundStyle(.white.opacity(0.6))
                    ForEach(rows, id: \.name) { row in
                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                Text(row.name).font(.system(size: 16, weight: .semibold)).foregroundStyle(.white).lineLimit(1)
                                Spacer()
                                Text(HelixUsageStore.duration(row.summary.seconds)).font(.footnote.weight(.semibold)).foregroundStyle(.white.opacity(0.7))
                            }
                            HStack(spacing: 16) {
                                stat("Battery", row.summary.drainPerHour.map { String(format: "%.0f%%/h", $0) } ?? "–", .white)
                                stat("Peak heat", thermalWord(row.summary.maxThermal), thermalColor(row.summary.maxThermal))
                                stat("Warm", "\(Int(row.summary.warmShare * 100))%", .white)
                                stat("Sessions", "\(row.summary.sessions)", .white)
                            }
                            if let free = row.summary.minFreeMB {
                                Text("Lowest free memory: \(String(format: "%.1f GB", Double(free) / 1024))")
                                    .font(.caption).foregroundStyle(free < 800 ? .orange : .white.opacity(0.5))
                            }
                        }
                        .padding(14).frame(maxWidth: .infinity, alignment: .leading)
                        .background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }
                    Button(role: .destructive) { confirmClear = true } label: {
                        Text("Clear history").font(.system(size: 14, weight: .semibold)).foregroundStyle(.red)
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }
                    .padding(.top, 4)
                    Text("Battery is the drop per hour of play, measured only on sessions of eight minutes or more with the charger unplugged. It's an estimate: brightness, signal and other apps change it.")
                        .font(.caption2).foregroundStyle(.white.opacity(0.45))
                }
            }
            .padding(.horizontal, 22).padding(.bottom, 40)
        }
        .onAppear { sessions = HelixUsageStore.shared.all() }
        .alert("Clear usage history?", isPresented: $confirmClear) {
            Button("Clear", role: .destructive) { HelixUsageStore.shared.clear(); sessions = [] }
            Button("Cancel", role: .cancel) {}
        }
    }

    private func stat(_ title: String, _ value: String, _ tone: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value).font(.system(size: 15, weight: .semibold)).foregroundStyle(tone)
            Text(title).font(.caption2).foregroundStyle(.white.opacity(0.5))
        }
    }
}
