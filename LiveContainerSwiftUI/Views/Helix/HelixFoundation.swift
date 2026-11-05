//
//  HelixFoundation.swift
//  Helix
//
//  Re-signing apps in the background after the certificate changes, automatic save snapshots,
//  per-app launch options, and startup timing.
//

import SwiftUI
import CryptoKit
import Darwin

// MARK: - Background re-signing

/// When SideStore issues a new certificate, every app has to be signed again. LiveContainer did that the moment you
/// pressed Play (and only checked the main executable). Helix does it quietly in the background instead.
@MainActor
enum HelixResign {
    private static let fingerprintKey = "helix.signedCertFingerprint"
    private(set) static var signing: String?
    private static var running = false

    private static func fingerprint(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    static func runIfNeeded() async {
        guard !running, LCSharedUtils.certificatePassword() != nil, let cert = LCUtils.certificateData() else { return }
        let fp = fingerprint(cert)
        guard UserDefaults.standard.string(forKey: fingerprintKey) != fp else { return }
        running = true
        defer { running = false; signing = nil }

        let model = DataManager.shared.model
        var resigned = 0
        var failed: [String] = []
        for app in model.apps + model.hiddenApps {
            if app.isAppRunning || app.appInfo.dontSign || app.appInfo.is32bit { continue }
            let box = HelixInfoBox(app.appInfo)
            let valid = await Task.detached(priority: .utility) { box.info.helixSignaturesValid() }.value
            if valid { continue }
            signing = app.appInfo.relativeBundlePath
            do {
                try await app.signApp(force: true)
                resigned += 1
            } catch {
                failed.append(app.helixName)
            }
            signing = nil
        }
        if failed.isEmpty { UserDefaults.standard.set(fp, forKey: fingerprintKey) }
        if resigned > 0 || !failed.isEmpty {
            var note = resigned > 0 ? "Re-signed \(resigned) app\(resigned == 1 ? "" : "s") for your refreshed certificate, so they open straight away." : ""
            if !failed.isEmpty { note += (note.isEmpty ? "" : " ") + "Couldn't re-sign \(failed.joined(separator: ", ")). Helix will try again next time." }
            HelixHealth.shared.migrationNote = note
        }
    }

    /// Called before a launch so the app is never signed twice at once.
    static func waitIfSigning(_ app: LCAppModel) async {
        while signing != nil, signing == app.appInfo.relativeBundlePath {
            try? await Task.sleep(for: .milliseconds(200))
        }
    }
}

private final class HelixInfoBox: @unchecked Sendable {
    let info: LCAppInfo
    init(_ info: LCAppInfo) { self.info = info }
}

// MARK: - Save snapshots

/// A copy of an app's data taken before it starts, at most every 30 minutes, newest 3 kept. APFS clones the folder,
/// so a snapshot costs almost no space until the game changes its files.
enum HelixSnapshots {
    static var enabled: Bool {
        get { UserDefaults.standard.object(forKey: "helix.snapshots") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "helix.snapshots") }
    }
    private static let keep = 3
    private static let minimumGap: TimeInterval = 30 * 60

    private static let stamp: DateFormatter = {
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyyMMdd-HHmmss"; return f
    }()

    static func folder(for container: LCContainer) -> URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Helix/Snapshots/\(container.folderName)", isDirectory: true)
    }

    struct Snapshot: Identifiable {
        let url: URL
        let date: Date
        let beforeRestore: Bool
        var id: URL { url }
    }

    static func list(_ container: LCContainer) -> [Snapshot] {
        let items = (try? FileManager.default.contentsOfDirectory(at: folder(for: container), includingPropertiesForKeys: nil)) ?? []
        return items.compactMap { url in
            let name = url.lastPathComponent
            let before = name.hasSuffix("-before-restore")
            guard let date = stamp.date(from: before ? String(name.dropLast("-before-restore".count)) : name) else { return nil }
            return Snapshot(url: url, date: date, beforeRestore: before)
        }
        .sorted { $0.date > $1.date }
    }

    /// Takes a snapshot unless one was taken in the last 30 minutes (so a crash loop can't push out the good ones).
    static func takeIfDue(_ container: LCContainer) {
        guard enabled else { return }
        if let latest = list(container).first, -latest.date.timeIntervalSinceNow < minimumGap { return }
        take(container, suffix: "")
    }

    @discardableResult
    static func take(_ container: LCContainer, suffix: String) -> Bool {
        let fm = FileManager.default
        let source = container.containerURL
        guard fm.fileExists(atPath: source.path) else { return false }
        let dir = folder(for: container)
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        let dest = dir.appendingPathComponent(stamp.string(from: Date()) + suffix)
        guard !fm.fileExists(atPath: dest.path) else { return false }
        guard clonefile(source.path, dest.path, 0) == 0 else { return false }
        // Caches and temporary files aren't saves.
        try? fm.removeItem(at: dest.appendingPathComponent("Library/Caches"))
        try? fm.removeItem(at: dest.appendingPathComponent("tmp"))
        for old in list(container).dropFirst(keep) { try? fm.removeItem(at: old.url) }
        return true
    }

    /// Puts a snapshot back. The current data is snapshotted first, so a restore can itself be undone.
    static func restore(_ snapshot: Snapshot, into container: LCContainer) throws {
        let fm = FileManager.default
        take(container, suffix: "-before-restore")
        let dest = container.containerURL
        for item in try fm.contentsOfDirectory(at: dest, includingPropertiesForKeys: nil) where item.lastPathComponent != "LCContainerInfo.plist" {
            try fm.removeItem(at: item)
        }
        for item in try fm.contentsOfDirectory(at: snapshot.url, includingPropertiesForKeys: nil) where item.lastPathComponent != "LCContainerInfo.plist" {
            let target = dest.appendingPathComponent(item.lastPathComponent)
            if clonefile(item.path, target.path, 0) != 0 { try fm.copyItem(at: item, to: target) }
        }
    }
}

struct HelixSnapshotsView: View {
    @ObservedObject var app: LCAppModel
    @Environment(\.dismiss) private var dismiss
    @State private var snapshots: [HelixSnapshots.Snapshot] = []
    @State private var pending: HelixSnapshots.Snapshot?
    @State private var notice: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text("Save snapshots").font(.system(size: 24, weight: .bold)).foregroundStyle(.white)
                Text("Before \(app.helixName) starts, Helix keeps a copy of its saves and settings: at most one every 30 minutes, newest 3 kept. They take almost no space until the game changes its files.")
                    .font(.footnote).foregroundStyle(.white.opacity(0.6))
                if snapshots.isEmpty {
                    Text("None yet. One is taken the next time you play.").foregroundStyle(.white.opacity(0.7)).padding(.top, 6)
                }
                ForEach(snapshots) { s in
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(DateFormatter.localizedString(from: s.date, dateStyle: .medium, timeStyle: .short))
                                .font(.system(size: 15, weight: .semibold)).foregroundStyle(.white)
                            Text(s.beforeRestore ? "Taken before a restore" : "Before playing").font(.caption).foregroundStyle(.white.opacity(0.55))
                        }
                        Spacer()
                        Button("Restore") { pending = s }
                            .font(.system(size: 13, weight: .semibold)).foregroundStyle(Helix.ink)
                            .padding(.horizontal, 14).frame(height: 30).background(Helix.cream, in: Capsule())
                            .buttonStyle(HelixPressStyle())
                    }
                    .padding(14).background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
            }
            .padding(22)
        }
        .background(Color(red: 0.085, green: 0.08, blue: 0.075).ignoresSafeArea())
        .presentationDetents([.medium, .large])
        .onAppear { reload() }
        .alert("Restore this snapshot?", isPresented: Binding(get: { pending != nil }, set: { if !$0 { pending = nil } })) {
            Button("Restore", role: .destructive) {
                guard let s = pending, let c = app.uiSelectedContainer else { return }
                do { try HelixSnapshots.restore(s, into: c); notice = "Restored. Your previous data was kept as a snapshot too." }
                catch { notice = error.localizedDescription }
                reload()
            }
            Button("Cancel", role: .cancel) {}
        } message: { Text("The app's current saves are replaced. They're snapshotted first, so you can switch back.") }
        .alert(notice ?? "", isPresented: Binding(get: { notice != nil }, set: { if !$0 { notice = nil } })) {
            Button("OK", role: .cancel) {}
        }
    }

    private func reload() {
        if let c = app.uiSelectedContainer { snapshots = HelixSnapshots.list(c) }
    }
}

// MARK: - Launch options

struct HelixLaunchOptionsView: View {
    @ObservedObject var app: LCAppModel
    @Environment(\.dismiss) private var dismiss
    @State private var language = ""
    @State private var args = ""
    @State private var env = ""

    private var languages: [String] {
        guard let path = app.appInfo.bundlePath() else { return [] }
        let items = (try? FileManager.default.contentsOfDirectory(atPath: path)) ?? []
        return items.filter { $0.hasSuffix(".lproj") && $0 != "Base.lproj" }.map { String($0.dropLast(6)) }.sorted()
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Language", selection: $language) {
                        Text("Automatic").tag("")
                        ForEach(languages, id: \.self) { code in
                            Text(Locale.current.localizedString(forIdentifier: code) ?? code).tag(code)
                        }
                    }
                } footer: { Text("Start the app in one of the languages it includes, whatever your iPhone is set to.") }
                Section {
                    TextField("-fullscreen -width 1920", text: $args, axis: .vertical)
                        .font(.system(.footnote, design: .monospaced)).autocorrectionDisabled().textInputAutocapitalization(.never)
                } header: { Text("Launch arguments") } footer: { Text("Separated by spaces. Use quotes for an argument with spaces in it.") }
                Section {
                    TextField("SDL_HINT_EXAMPLE=1", text: $env, axis: .vertical)
                        .font(.system(.footnote, design: .monospaced)).autocorrectionDisabled().textInputAutocapitalization(.never)
                        .lineLimit(3...10)
                } header: { Text("Environment variables") } footer: { Text("One NAME=value per line. Useful for ports built with SDL or similar.") }
            }
            .scrollContentBackground(.hidden)
            .background(Color(red: 0.085, green: 0.08, blue: 0.075))
            .navigationTitle("Launch options")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Save") { save(); dismiss() } }
            }
        }
        .tint(Helix.cream)
        .preferredColorScheme(.dark)
        .onAppear(perform: load)
    }

    private func load() {
        let info = app.appInfo
        language = info.helixOption(forKey: "helixLanguage") as? String ?? ""
        args = ((info.helixOption(forKey: "helixArgs") as? [String]) ?? []).map { $0.contains(" ") ? "\"\($0)\"" : $0 }.joined(separator: " ")
        env = ((info.helixOption(forKey: "helixEnv") as? [String: String]) ?? [:]).sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: "\n")
    }

    private func save() {
        let info = app.appInfo
        info.setHelixOption(language.isEmpty ? nil : language, forKey: "helixLanguage")
        let parsedArgs = Self.split(args)
        info.setHelixOption(parsedArgs.isEmpty ? nil : parsedArgs, forKey: "helixArgs")
        var dict: [String: String] = [:]
        for line in env.split(whereSeparator: \.isNewline) {
            let parts = line.split(separator: "=", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            if parts.count == 2, !parts[0].isEmpty { dict[parts[0]] = parts[1] }
        }
        info.setHelixOption(dict.isEmpty ? nil : dict, forKey: "helixEnv")
        app.objectWillChange.send()
    }

    /// Splits on spaces, keeping "quoted text" together.
    static func split(_ text: String) -> [String] {
        var out: [String] = [], current = "", quoted = false
        for ch in text {
            if ch == "\"" { quoted.toggle(); continue }
            if ch.isWhitespace && !quoted { if !current.isEmpty { out.append(current); current = "" } }
            else { current.append(ch) }
        }
        if !current.isEmpty { out.append(current) }
        return out
    }

    static func summary(_ app: LCAppModel) -> String? {
        let info = app.appInfo
        var parts: [String] = []
        if let l = info.helixOption(forKey: "helixLanguage") as? String { parts.append(Locale.current.localizedString(forIdentifier: l) ?? l) }
        if let a = info.helixOption(forKey: "helixArgs") as? [String], !a.isEmpty { parts.append("\(a.count) argument\(a.count == 1 ? "" : "s")") }
        if let e = info.helixOption(forKey: "helixEnv") as? [String: String], !e.isEmpty { parts.append("\(e.count) variable\(e.count == 1 ? "" : "s")") }
        return parts.isEmpty ? nil : parts.joined(separator: ", ")
    }
}

// MARK: - Startup timing

enum HelixStartup {
    private static var recorded = false

    /// Time from the process starting to the Library first appearing, kept for diagnostics.
    static func libraryAppeared() {
        guard !recorded else { return }
        recorded = true
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, getpid()]
        guard sysctl(&mib, 4, &info, &size, nil, 0) == 0 else { return }
        let start = info.kp_proc.p_starttime
        let started = Double(start.tv_sec) + Double(start.tv_usec) / 1_000_000
        let ms = Int((Date().timeIntervalSince1970 - started) * 1000)
        if ms > 0, ms < 120_000 { UserDefaults.standard.set(ms, forKey: "helix.startupMs") }
    }

    static var lastMs: Int? { UserDefaults.standard.object(forKey: "helix.startupMs") as? Int }
}
