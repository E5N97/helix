//
//  HelixFoundation.swift
//  Helix
//
//  Re-signing apps in the background after the certificate changes, automatic save snapshots,
//  per-app launch options, and startup timing.
//

import SwiftUI
import HelixCore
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
        for app in HelixLibrary.games(for: model.apps + model.hiddenApps) {
            if app.isRunning || app.skipsSigning { continue }
            if await app.signaturesValid() { continue }
            signing = app.key
            do {
                try await app.resign()
                resigned += 1
            } catch {
                failed.append(app.name)
            }
            signing = nil
        }
        if failed.isEmpty { UserDefaults.standard.set(fp, forKey: fingerprintKey) }
        if resigned > 0 || !failed.isEmpty {
            var note = resigned > 0 ? (resigned == 1 ? String(localized: "Re-signed 1 app for your refreshed certificate, so it opens straight away.") : String(localized: "Re-signed \(resigned) apps for your refreshed certificate, so they open straight away.")) : ""
            if !failed.isEmpty { note += (note.isEmpty ? "" : " ") + String(localized: "Couldn't re-sign \(failed.joined(separator: ", ")). Helix will try again next time.") }
            HelixHealth.shared.migrationNote = note
        }
    }

    /// Called before a launch so the app is never signed twice at once.
    static func waitIfSigning(_ app: HelixGame) async {
        while signing != nil, signing == app.key {
            try? await Task.sleep(for: .milliseconds(200))
        }
    }
}

// MARK: - Save history (snapshots and older backups, in one place)

/// Copies of an app's data folder, taken automatically: before you play (at most every 30 minutes, newest 3 kept),
/// before an update replaces the app, and before you restore one. APFS clones the folder, so a copy is instant and
/// takes almost no space until the game changes its files.
///
/// This is not an emulator save state: it rolls back the game's *files* (saves, settings), it doesn't resume mid-game.
enum HelixSnapshots {
    static var enabled: Bool {
        get { UserDefaults.standard.object(forKey: "helix.snapshots") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "helix.snapshots") }
    }
    private static let keepPlay = 3
    private static let keepRestore = 2
    private static let minimumGap: TimeInterval = 30 * 60

    enum Kind: String { case play = "", update = "-before-update", restore = "-before-restore" }

    /// Copies are named by when they were taken, to the millisecond so two in one second can't clash.
    /// Copies from Helix 2.0.15 and older are named to the second and still read.
    private static let stamp: DateFormatter = {
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyyMMdd-HHmmss-SSS"; return f
    }()
    private static let oldStamp: DateFormatter = {
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyyMMdd-HHmmss"; return f
    }()

    enum Failure: LocalizedError {
        case safetyCopy
        var errorDescription: String? {
            String(localized: "Couldn't make a safety copy of the current data first, so nothing was restored. Free up some space and try again.")
        }
    }

    static var root: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Helix/Snapshots", isDirectory: true)
    }

    static func folder(for container: LCContainer) -> URL { root.appendingPathComponent(container.folderName, isDirectory: true) }

    struct Snapshot: Identifiable {
        let url: URL
        let date: Date
        let kind: Kind
        var id: URL { url }
    }

    static func list(_ container: LCContainer) -> [Snapshot] {
        let items = (try? FileManager.default.contentsOfDirectory(at: folder(for: container), includingPropertiesForKeys: nil)) ?? []
        return items.compactMap { url in
            let name = url.lastPathComponent
            let kind: Kind = name.hasSuffix(Kind.update.rawValue) ? .update : name.hasSuffix(Kind.restore.rawValue) ? .restore : .play
            let when = String(name.dropLast(kind.rawValue.count))
            guard let date = stamp.date(from: when) ?? oldStamp.date(from: when) else { return nil }
            return Snapshot(url: url, date: date, kind: kind)
        }
        .sorted { $0.date > $1.date }
    }

    /// Before playing: skipped if one was taken in the last 30 minutes, so a crash loop can't push out the good ones.
    static func takeIfDue(_ container: LCContainer) {
        guard enabled else { return }
        if let latest = list(container).first(where: { $0.kind == .play }), -latest.date.timeIntervalSinceNow < minimumGap { return }
        take(container, kind: .play)
    }

    /// `keeping`: a copy pruning must leave alone (the one about to be restored).
    @discardableResult
    static func take(_ container: LCContainer, kind: Kind, keeping: URL? = nil) -> Bool {
        let fm = FileManager.default
        let source = container.containerURL
        guard fm.fileExists(atPath: source.path) else { return false }
        let dir = folder(for: container)
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        var dest = dir.appendingPathComponent(stamp.string(from: Date()) + kind.rawValue)
        if fm.fileExists(atPath: dest.path) { // same millisecond: step on a millisecond rather than fail
            dest = dir.appendingPathComponent(stamp.string(from: Date().addingTimeInterval(0.001)) + kind.rawValue)
        }
        guard !fm.fileExists(atPath: dest.path), clonefile(source.path, dest.path, 0) == 0 else { return false }
        // Caches and temporary files aren't saves.
        try? fm.removeItem(at: dest.appendingPathComponent("Library/Caches"))
        try? fm.removeItem(at: dest.appendingPathComponent("tmp"))
        prune(container, keeping: keeping)
        return true
    }

    /// Before replacing an app's data: copies it, and throws if that fails, so nothing is ever replaced without a
    /// way back. An app with no data yet has nothing to lose.
    static func takeSafetyCopy(_ container: LCContainer, keeping: URL? = nil) throws {
        let fm = FileManager.default
        let source = container.containerURL
        let contents = (try? fm.contentsOfDirectory(atPath: source.path)) ?? []
        guard contents.contains(where: { $0 != HelixDataSwap.keptFile }) else { return }
        guard take(container, kind: .restore, keeping: keeping) else { throw Failure.safetyCopy }
    }

    static func prune(_ container: LCContainer, keeping: URL? = nil) {
        let all = list(container).filter { $0.url.standardizedFileURL != keeping?.standardizedFileURL }
        let limits: [Kind: Int] = [.play: keepPlay, .update: HelixBackup.keepCount, .restore: keepRestore]
        for (kind, limit) in limits {
            for old in all.filter({ $0.kind == kind }).dropFirst(limit) { try? FileManager.default.removeItem(at: old.url) }
        }
    }

    /// Puts a copy back. The current data is copied first (or nothing happens), so a restore can itself be undone,
    /// and the swap is all-or-nothing.
    static func restore(_ snapshot: Snapshot, into container: LCContainer) throws {
        let items = try FileManager.default.contentsOfDirectory(at: snapshot.url, includingPropertiesForKeys: nil)
        try takeSafetyCopy(container, keeping: snapshot.url)
        try HelixDataSwap.replaceContents(of: container.containerURL, with: items, move: false)
    }

    static func deleteAll() { try? FileManager.default.removeItem(at: root) }
}

/// One entry in an app's save history: a snapshot, or a zip backup made by an older version of Helix.
private struct HelixHistoryEntry: Identifiable {
    let id: URL
    let date: Date
    let label: String
    let snapshot: HelixSnapshots.Snapshot?
}

struct HelixSaveHistoryView: View {
    @ObservedObject var app: HelixGame
    @State private var entries: [HelixHistoryEntry] = []
    @State private var pending: HelixHistoryEntry?
    @State private var importing = false
    @State private var pendingImport: URL?
    @State private var notice: String?

    private static let panel = Color(red: 0.085, green: 0.08, blue: 0.075)
    private var possessive: String { app.name.hasSuffix("s") ? app.name + "'" : app.name + "'s" }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text("Save history").font(.system(size: 24, weight: .bold)).foregroundStyle(.white)
                Text("Copies of \(possessive) save files and settings, taken automatically before you play and before updates. Restoring one rolls the files back, and the game loads from the save it had then.")
                    .font(.footnote).foregroundStyle(.white.opacity(0.65))
                Label("This isn't an emulator save state: it doesn't resume mid-game. Use the emulator's own save states for that; they're protected here too.", systemImage: "info.circle")
                    .font(.caption).foregroundStyle(.white.opacity(0.5))

                if entries.isEmpty {
                    Text("Nothing yet. A copy is taken the next time you play.").foregroundStyle(.white.opacity(0.7)).padding(.top, 6)
                }
                ForEach(entries) { e in
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(DateFormatter.localizedString(from: e.date, dateStyle: .medium, timeStyle: .short))
                                .font(.system(size: 15, weight: .semibold)).foregroundStyle(.white)
                            Text(e.label).font(.caption).foregroundStyle(.white.opacity(0.55))
                        }
                        Spacer()
                        Button { try? FileManager.default.removeItem(at: e.id); reload() } label: {
                            Image(systemName: "trash").foregroundStyle(.white.opacity(0.6))
                        }
                        .buttonStyle(HelixPlainStyle())
                        Button("Restore") { pending = e }
                            .font(.system(size: 13, weight: .semibold)).foregroundStyle(Helix.ink)
                            .padding(.horizontal, 14).frame(height: 30).background(Helix.cream, in: Capsule())
                            .buttonStyle(HelixPressStyle())
                    }
                    .padding(14).background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }

                Helix.caption(String(localized: "Move saves to or from another place")).padding(.top, 10)
                HStack(spacing: 10) {
                    pill("square.and.arrow.up", String(localized: "Export a copy")) { export() }
                    pill("square.and.arrow.down", String(localized: "Import from Files")) { importing = true }
                }
                Text("Export makes a zip you can keep in Files or send to another device. Import replaces the current saves with one of those zips.")
                    .font(.caption2).foregroundStyle(.white.opacity(0.45))
            }
            .padding(22)
        }
        .background(Self.panel.ignoresSafeArea())
        .presentationDetents([.medium, .large])
        .onAppear(perform: reload)
        .fileImporter(isPresented: $importing, allowedContentTypes: [.zip]) { result in
            if case .success(let url) = result { pendingImport = url }
        }
        .alert("Restore this copy?", isPresented: Binding(get: { pending != nil }, set: { if !$0 { pending = nil } })) {
            Button("Restore", role: .destructive) { if let e = pending { restore(e) } }
            Button("Cancel", role: .cancel) {}
        } message: { Text("\(possessive) current saves are replaced. They're copied first, so you can switch back.") }
        .alert("Replace the saves with this zip?", isPresented: Binding(get: { pendingImport != nil }, set: { if !$0 { pendingImport = nil } })) {
            Button("Import", role: .destructive) { if let url = pendingImport { importZip(url) } }
            Button("Cancel", role: .cancel) { pendingImport = nil }
        } message: { Text("The current saves are copied first, so you can switch back.") }
        .alert(notice ?? "", isPresented: Binding(get: { notice != nil }, set: { if !$0 { notice = nil } })) {
            Button("OK", role: .cancel) {}
        }
    }

    private func pill(_ icon: String, _ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: icon).font(.system(size: 13, weight: .semibold)).foregroundStyle(.white)
                .padding(.horizontal, 14).frame(height: 36).background(.white.opacity(0.1), in: Capsule())
        }
        .buttonStyle(HelixPressStyle())
    }

    private func reload() {
        var list: [HelixHistoryEntry] = []
        if let c = app.selectedContainer {
            for s in HelixSnapshots.list(c) {
                let label: String
                switch s.kind {
                case .play: label = String(localized: "Before playing")
                case .update: label = String(localized: "Before an update")
                case .restore: label = String(localized: "Taken before a restore")
                }
                list.append(HelixHistoryEntry(id: s.url, date: s.date, label: label, snapshot: s))
            }
        }
        // Zip backups from older versions of Helix.
        let legacy = HelixBackup.backupsFolder(for: app.name)
        for f in (try? FileManager.default.contentsOfDirectory(at: legacy, includingPropertiesForKeys: [.creationDateKey])) ?? [] where f.pathExtension == "zip" {
            let date = (try? f.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? .distantPast
            list.append(HelixHistoryEntry(id: f, date: date, label: String(localized: "Older backup"), snapshot: nil))
        }
        entries = list.sorted { $0.date > $1.date }
    }

    private func restore(_ e: HelixHistoryEntry) {
        guard let c = app.selectedContainer else { notice = HelixBackup.Failure.noContainer.errorDescription; return }
        do {
            if let s = e.snapshot { try HelixSnapshots.restore(s, into: c) }
            else { try HelixBackup.restore(zip: e.id, into: c) }
            notice = String(localized: "Restored. The saves you had a moment ago were kept as a copy.")
        } catch { notice = error.localizedDescription }
        reload()
    }

    private func importZip(_ url: URL) {
        pendingImport = nil
        guard let c = app.selectedContainer else { notice = HelixBackup.Failure.noContainer.errorDescription; return }
        do { try HelixBackup.restore(zip: url, into: c); notice = String(localized: "Imported. The data you had a moment ago was kept as a copy.") } catch { notice = error.localizedDescription }
        reload()
    }

    private func export() {
        guard let c = app.selectedContainer else { notice = HelixBackup.Failure.noContainer.errorDescription; return }
        do { HelixBackup.share(try HelixBackup.backup(container: c, appName: app.name)) } catch { notice = error.localizedDescription }
    }
}

/// Settings → Save history: every app at a glance, and the settings for automatic copies.
struct HelixSaveHistorySettingsView: View {
    @EnvironmentObject private var sharedModel: SharedModel
    @State private var enabled = HelixSnapshots.enabled
    @State private var keep = HelixBackup.keepCount
    @State private var openApp: HelixGame?
    @State private var confirmDelete = false
    @State private var tick = 0

    private var rows: [(HelixGame, Int)] {
        let _ = tick
        return HelixLibrary.games(for: sharedModel.apps + sharedModel.hiddenApps).compactMap { app in
            let snaps = app.containers.reduce(0) { $0 + HelixSnapshots.list($1).count }
            let legacy = ((try? FileManager.default.contentsOfDirectory(atPath: HelixBackup.backupsFolder(for: app.name).path)) ?? []).count
            return snaps + legacy > 0 ? (app, snaps + legacy) : nil
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text("Helix copies each app's save files before you play and before updates, so a corrupted or overwritten save can be rolled back. Copies are instant and take almost no space until the game changes its files.")
                    .font(.footnote).foregroundStyle(.white.opacity(0.65))
                VStack(spacing: 0) {
                    Toggle(isOn: $enabled) { Text("Copy saves before playing").foregroundStyle(.white) }
                        .tint(Helix.cream)
                        .padding(.horizontal, 16).frame(minHeight: 52)
                        .onChange(of: enabled) { _, on in HelixSnapshots.enabled = on }
                    Divider().overlay(.white.opacity(0.08))
                    HStack {
                        Text("Copies before updates").foregroundStyle(.white)
                        Spacer()
                        Stepper("\(keep) per app", value: $keep, in: 1...10).fixedSize().foregroundStyle(.white.opacity(0.8))
                            .onChange(of: keep) { _, n in
                                HelixBackup.keepCount = n
                                for app in HelixLibrary.games(for: sharedModel.apps + sharedModel.hiddenApps) { for c in app.containers { HelixSnapshots.prune(c) } }
                            }
                    }
                    .padding(.horizontal, 16).frame(minHeight: 52)
                }
                .background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                Text("Before playing: newest 3 kept, at most one every 30 minutes. Not an emulator save state: it rolls back files, it doesn't resume mid-game.")
                    .font(.caption).foregroundStyle(.white.opacity(0.5))

                if !rows.isEmpty {
                    Helix.caption(String(localized: "Apps")).padding(.top, 8)
                    VStack(spacing: 0) {
                        ForEach(Array(rows.enumerated()), id: \.element.0.id) { i, row in
                            if i > 0 { Divider().overlay(.white.opacity(0.08)) }
                            Button { openApp = row.0 } label: {
                                HStack {
                                    Text(row.0.name).foregroundStyle(.white)
                                    Spacer()
                                    Text("\(row.1) cop\(row.1 == 1 ? "y" : "ies")").foregroundStyle(.white.opacity(0.55))
                                    Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.white.opacity(0.4))
                                }
                                .padding(.horizontal, 16).frame(minHeight: 52).contentShape(Rectangle())
                            }
                            .buttonStyle(HelixPlainStyle())
                        }
                    }
                    .background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    Button(role: .destructive) { confirmDelete = true } label: {
                        Text("Delete all copies").font(.system(size: 15, weight: .semibold)).foregroundStyle(.red)
                            .frame(maxWidth: .infinity, minHeight: 48)
                            .background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }
                    .padding(.top, 6)
                }
            }
            .padding(.horizontal, 22).padding(.bottom, 40)
        }
        .sheet(item: Binding(get: { openApp.map(HelixAppRef.init) }, set: { openApp = $0?.app }), onDismiss: { tick += 1 }) { ref in
            HelixSaveHistoryView(app: ref.app).helixFocusScope("sheet", onBack: { openApp = nil })
        }
        .alert("Delete every copy?", isPresented: $confirmDelete) {
            Button("Delete", role: .destructive) {
                HelixSnapshots.deleteAll()
                try? FileManager.default.removeItem(at: HelixBackup.backupsRoot)
                tick += 1
            }
            Button("Cancel", role: .cancel) {}
        } message: { Text("Your apps' current saves stay. Only the copies are removed, and they can't be brought back.") }
    }
}

private struct HelixAppRef: Identifiable {
    let app: HelixGame
    var id: String { app.id }
}

// MARK: - Launch options

struct HelixLaunchOptionsView: View {
    @ObservedObject var app: HelixGame
    @Environment(\.dismiss) private var dismiss
    @State private var language = ""
    @State private var args = ""
    @State private var env = ""

    private var languages: [String] {
        guard let path = app.bundlePath else { return [] }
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
                    .helixFocusable("language", .cycling([""] + languages, get: { language }, set: { language = $0 }))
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
        language = app.option("helixLanguage") as? String ?? ""
        args = ((app.option("helixArgs") as? [String]) ?? []).map { $0.contains(" ") ? "\"\($0)\"" : $0 }.joined(separator: " ")
        env = ((app.option("helixEnv") as? [String: String]) ?? [:]).sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: "\n")
    }

    private func save() {
        app.setOption(language.isEmpty ? nil : language, "helixLanguage")
        let parsedArgs = Self.split(args)
        app.setOption(parsedArgs.isEmpty ? nil : parsedArgs, "helixArgs")
        var dict: [String: String] = [:]
        for line in env.split(whereSeparator: \.isNewline) {
            let parts = line.split(separator: "=", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            if parts.count == 2, !parts[0].isEmpty { dict[parts[0]] = parts[1] }
        }
        app.setOption(dict.isEmpty ? nil : dict, "helixEnv")
        app.changed()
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

    static func summary(_ app: HelixGame) -> String? {
        var parts: [String] = []
        if let l = app.option("helixLanguage") as? String { parts.append(Locale.current.localizedString(forIdentifier: l) ?? l) }
        if let a = app.option("helixArgs") as? [String], !a.isEmpty { parts.append("\(a.count) argument\(a.count == 1 ? "" : "s")") }
        if let e = app.option("helixEnv") as? [String: String], !e.isEmpty { parts.append("\(e.count) variable\(e.count == 1 ? "" : "s")") }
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
