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
    var ending: String? = nil       // "Crashed (SIGSEGV)" or "Closed by iOS: ran out of memory"

    var seconds: Double { max(0, end.timeIntervalSince(start)) }
}

/// Reads the sessions the app launcher records (LCBootstrap.m, HelixStartUsageRecorder). Recording happens inside
/// each app's own process, because Helix's interface isn't running while an app is open full screen.
final class HelixUsageStore: @unchecked Sendable {
    static let shared = HelixUsageStore()
    private init() {
        // The first version recorded from Helix's interface, which stops when an app opens full screen. Its numbers were wrong.
        let legacy = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Helix/usage.json")
        try? FileManager.default.removeItem(at: legacy)
    }

    static var enabled: Bool {
        get { UserDefaults.standard.object(forKey: "helix.recordUsage") as? Bool ?? true }
        set {
            UserDefaults.standard.set(newValue, forKey: "helix.recordUsage")
            LCUtils.appGroupUserDefault.set(newValue, forKey: "helix.recordUsage")   // multitask helper reads this one
        }
    }

    /// Where sessions are written: the shared app group (so the multitask helper can write too), or Helix's Documents.
    private var folders: [URL] {
        var list: [URL] = []
        if let group = LCSharedUtils.appGroupPath() { list.append(group.appendingPathComponent("Helix/Usage")) }
        list.append(LCPath.docPath.appendingPathComponent("Helix/Usage"))
        return list
    }

    func all() -> [HelixSession] {
        let fm = FileManager.default
        var files: [(URL, Date)] = []
        for dir in folders {
            for f in (try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.contentModificationDateKey])) ?? [] where f.pathExtension == "plist" {
                files.append((f, (try? f.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast))
            }
        }
        files.sort { $0.1 > $1.1 }
        for old in files.dropFirst(300) { try? fm.removeItem(at: old.0) }   // keep the newest 300
        return files.prefix(300).compactMap { Self.session(from: $0.0) }.sorted { $0.start < $1.start }
    }

    private static func session(from url: URL) -> HelixSession? {
        guard let d = NSDictionary(contentsOf: url) as? [String: Any],
              let key = d["appKey"] as? String, let start = d["start"] as? Date, let end = d["end"] as? Date else { return nil }
        let name = (key as NSString).deletingPathExtension   // the screen swaps in the app's real name
        return HelixSession(id: UUID(uuidString: d["id"] as? String ?? "") ?? UUID(), appKey: key, appName: name,
                            start: start, end: end,
                            startBattery: d["startBattery"] as? Int ?? -1, endBattery: d["endBattery"] as? Int ?? -1,
                            charged: d["charged"] as? Bool ?? false, maxThermal: d["maxThermal"] as? Int ?? 0,
                            warmSeconds: d["warmSeconds"] as? Double ?? 0, minFreeMB: d["minFreeMB"] as? Int ?? Int.max,
                            ending: ending(d, file: url, end: end))
    }

    /// How a finished session ended, if it ended badly. Only sessions that stopped more than 90 s ago are judged.
    // Kept in English: HelixExplain matches these words.
    private static func ending(_ d: [String: Any], file: URL, end: Date) -> String? {
        guard -end.timeIntervalSinceNow > 90 else { return nil }
        let crashFile = file.deletingPathExtension().appendingPathExtension("crash")
        if let text = try? String(contentsOf: crashFile, encoding: .utf8), !text.isEmpty { return "Crashed (\(text))" }
        let background = d["inBackground"] as? Bool ?? false
        let clean = d["cleanExit"] as? Bool ?? false
        if !background, !clean, let warning = d["memoryWarning"] as? Date, warning.timeIntervalSince(end) > -120 {
            return "Closed by iOS: ran out of memory"
        }
        return nil
    }

    /// Adds crashes and memory kills to the launch log, once each. Returns the most recent one (last 2 hours) to explain.
    @MainActor func reviewEndings() -> HelixIssue? {
        var reviewed = Set(UserDefaults.standard.stringArray(forKey: "helix.reviewedSessions") ?? [])
        var newest: (Date, String, String)?
        for s in all().reversed() where -s.end.timeIntervalSinceNow > 90 && !reviewed.contains(s.id.uuidString) {
            reviewed.insert(s.id.uuidString)
            guard let ending = s.ending else { continue }
            let name = DataManager.shared.model.apps.first { $0.appInfo.relativeBundlePath == s.appKey }?.helixName ?? s.appName
            HelixLaunchLog.shared.recordEnding(appKey: s.appKey, appName: name, date: s.end, message: ending)
            if newest == nil, -s.end.timeIntervalSinceNow < 7200 { newest = (s.end, name, ending) }
        }
        UserDefaults.standard.set(Array(reviewed.suffix(400)), forKey: "helix.reviewedSessions")
        guard let newest else { return nil }
        var issue = HelixExplain.issue(for: newest.2)
        issue.title = newest.2.hasPrefix("Crashed") ? String(localized: "\(newest.1) crashed") : String(localized: "iOS closed \(newest.1) for memory")
        return issue
    }

    func clear() {
        for dir in folders { try? FileManager.default.removeItem(at: dir) }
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
        if m < 60 { return String(localized: "\(m) min") }
        let h = m / 60
        return m % 60 == 0 ? "\(h) h" : String(localized: "\(h) h \(m % 60) min")
    }

    /// One line for an app's card, or nil until there's something to say.
    func line(for appKey: String) -> String? {
        let s = summary(for: appKey)
        guard s.sessions > 0, s.seconds >= 60 else { return nil }
        var parts = [String(localized: "Played \(Self.duration(s.seconds))")]
        if let d = s.drainPerHour { parts.append(String(localized: "about \(Int(d.rounded()))% battery an hour")) }
        if s.warmShare >= 0.15 { parts.append(String(localized: "runs warm \(Int(s.warmShare * 100))% of the time")) }
        return parts.joined(separator: " · ")
    }
}

// MARK: - Usage screen

struct HelixUsageView: View {
    @State private var sessions = HelixUsageStore.shared.all()
    @State private var confirmClear = false

    private var rows: [(name: String, summary: HelixUsageStore.Summary)] {
        Dictionary(grouping: sessions, by: \.appKey).values.map { list in
            let key = list.last?.appKey ?? ""
            let name = DataManager.shared.model.apps.first { $0.appInfo.relativeBundlePath == key }?.helixName ?? list.last?.appName ?? String(localized: "App")
            return (name, HelixUsageStore.summarize(list))
        }
        .sorted { $0.summary.seconds > $1.summary.seconds }
    }

    private func thermalWord(_ i: Int) -> String { [String(localized: "Normal"), String(localized: "Warm"), String(localized: "Hot"), String(localized: "Very hot")][min(max(i, 0), 3)] }
    private func thermalColor(_ i: Int) -> Color { i == 0 ? Helix.ready : (i == 1 ? .yellow : (i == 2 ? .orange : .red)) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                if rows.isEmpty {
                    Text("Nothing recorded yet.").font(.system(size: 16, weight: .semibold)).foregroundStyle(.white)
                    Text("Helix notes how long each app runs, how fast it drains the battery and how warm it gets, starting the next time you open an app. Use an app for ten minutes or more, unplugged, to get a battery figure.")
                        .font(.footnote).foregroundStyle(.white.opacity(0.6))
                } else {
                    Text(rows.count == 1 ? String(localized: "Compared across 1 app.") : String(localized: "Compared across \(rows.count) apps, most played first."))
                        .font(.footnote).foregroundStyle(.white.opacity(0.6))
                    ForEach(rows, id: \.name) { row in
                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                Text(row.name).font(.system(size: 16, weight: .semibold)).foregroundStyle(.white).lineLimit(1)
                                Spacer()
                                Text(HelixUsageStore.duration(row.summary.seconds)).font(.footnote.weight(.semibold)).foregroundStyle(.white.opacity(0.7))
                            }
                            HStack(spacing: 16) {
                                stat(String(localized: "Battery"), row.summary.drainPerHour.map { String(format: "%.0f%%/h", $0) } ?? "–", .white)
                                stat(String(localized: "Peak heat"), thermalWord(row.summary.maxThermal), thermalColor(row.summary.maxThermal))
                                stat(String(localized: "Warm"), "\(Int(row.summary.warmShare * 100))%", .white)
                                stat(String(localized: "Sessions"), "\(row.summary.sessions)", .white)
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
