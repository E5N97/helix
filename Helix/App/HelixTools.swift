//
//  HelixTools.swift
//  Helix
//
//  Per-app launch stats, safe-mode launch, adding files to an app, save profiles,
//  the backups browser and the first-run guide.
//

import SwiftUI
import UniformTypeIdentifiers

// MARK: - Launch stats

enum HelixAppStats {
    struct Record: Codable {
        var opens = 0
        var failures = 0
        var streak = 0            // failed launches in a row
        var startTotal = 0.0      // seconds, multitask launches only (classic replaces the process)
        var startCount = 0
    }

    private static let defaultsKey = "helix.appstats"

    private static func load() -> [String: Record] {
        guard let data = UserDefaults.standard.data(forKey: defaultsKey),
              let all = try? JSONDecoder().decode([String: Record].self, from: data) else { return [:] }
        return all
    }

    private static func save(_ all: [String: Record]) {
        if let data = try? JSONEncoder().encode(all) { UserDefaults.standard.set(data, forKey: defaultsKey) }
    }

    private static func update(_ key: String, _ change: (inout Record) -> Void) {
        var all = load()
        var r = all[key] ?? Record()
        change(&r)
        all[key] = r
        save(all)
    }

    static func record(for key: String) -> Record { load()[key] ?? Record() }

    static func opened(_ key: String, previousOK: Bool) {
        update(key) { $0.opens += 1; if previousOK { $0.streak = 0 } }
    }
    static func failed(_ key: String) { update(key) { $0.failures += 1; $0.streak += 1 } }
    static func started(_ key: String, seconds: Double) { update(key) { $0.startTotal += seconds; $0.startCount += 1 } }
    static func clearStreak(_ key: String) { update(key) { $0.streak = 0 } }

    static func summary(for key: String) -> String? {
        let r = record(for: key)
        guard r.opens > 0 else { return nil }
        var parts = ["Opened \(r.opens) time\(r.opens == 1 ? "" : "s")"]
        if r.failures > 0 { parts.append("failed \(r.failures)") }
        if r.startCount > 0 { parts.append(String(format: "starts in %.1f s", r.startTotal / Double(r.startCount))) }
        return parts.joined(separator: " · ")
    }
}

// MARK: - Safe mode

/// One launch with the app's own tweaks and JIT switched off. The settings come back
/// the next time Helix opens (or when you return to it a little later).
@MainActor
enum HelixSafeLaunch {
    private static let key = "helix.safeRestore"
    private static let stampKey = "helix.safeRestoreDate"

    static func shouldOffer(_ app: HelixGame) -> Bool {
        HelixAppStats.record(for: app.key).streak >= 2
    }

    /// `keepJIT`: only the tweaks go (for games that start without them and still want JIT).
    static func begin(_ app: HelixGame, keepJIT: Bool = false) {
        let id = app.key
        var saved = UserDefaults.standard.dictionary(forKey: key) ?? [:]
        if saved[id] == nil {
            saved[id] = ["tweak": app.tweakFolder ?? "", "jit": app.needsJIT]
            UserDefaults.standard.set(saved, forKey: key)
        }
        UserDefaults.standard.set(Date(), forKey: stampKey)
        app.tweakFolder = nil
        if !keepJIT { app.needsJIT = false }
        HelixAppStats.clearStreak(id)
    }

    static func restoreIfNeeded(apps: [HelixGame], force: Bool) {
        guard let saved = UserDefaults.standard.dictionary(forKey: key), !saved.isEmpty else { return }
        if !force, let stamp = UserDefaults.standard.object(forKey: stampKey) as? Date, -stamp.timeIntervalSinceNow < 20 { return }
        for app in apps {
            let id = app.key
            guard let original = saved[id] as? [String: Any] else { continue }
            let tweak = original["tweak"] as? String ?? ""
            app.tweakFolder = tweak.isEmpty ? nil : tweak
            app.needsJIT = original["jit"] as? Bool ?? false
        }
        UserDefaults.standard.removeObject(forKey: key)
    }
}

// MARK: - Adding files to an app

enum HelixFiles {
    enum Failure: LocalizedError {
        case noContainer
        var errorDescription: String? { String(localized: "This app has no data folder yet. Open it once first.") }
    }

    /// Copies files, folders and ZIP contents into the app's Documents folder. Returns how many items were added.
    static func add(_ urls: [URL], to container: LCContainer) throws -> Int {
        let fm = FileManager.default
        let root = container.containerURL
        guard fm.fileExists(atPath: root.path) else { throw Failure.noContainer }
        let docs = root.appendingPathComponent("Documents", isDirectory: true)
        try fm.createDirectory(at: docs, withIntermediateDirectories: true)
        var count = 0

        for url in urls {
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }

            if url.pathExtension.lowercased() == "zip" {
                let temp = fm.temporaryDirectory.appendingPathComponent("helix-add-\(UUID().uuidString)")
                try fm.createDirectory(at: temp, withIntermediateDirectories: true)
                defer { try? fm.removeItem(at: temp) }
                guard helix_extract(url.path, temp.path, Progress()) == 0 else { continue }
                for item in try fm.contentsOfDirectory(at: temp, includingPropertiesForKeys: nil) where item.lastPathComponent != "__MACOSX" {
                    try place(item, in: docs)
                    count += 1
                }
            } else {
                try place(url, in: docs)
                count += 1
            }
        }
        return count
    }

    private static func place(_ item: URL, in folder: URL) throws {
        let fm = FileManager.default
        let target = folder.appendingPathComponent(item.lastPathComponent)
        if fm.fileExists(atPath: target.path) { try fm.removeItem(at: target) }
        try fm.copyItem(at: item, to: target)
    }
}

// MARK: - Save profiles

@MainActor
enum HelixSaves {
    /// A second data container for the app: empty, or a copy of the one in use.
    static func add(to app: HelixGame, name: String, copyingFrom source: LCContainer?) throws {
        let fm = FileManager.default
        let model = DataManager.shared.model
        let folder = UUID().uuidString
        let dest = LCPath.dataPath.appendingPathComponent(folder)
        try fm.createDirectory(at: dest, withIntermediateDirectories: false)

        var free = Set(0..<SharedModel.keychainAccessGroupCount)
        for c in app.containers { free.remove(c.keychainGroupId) }
        guard let group = free.randomElement() else {
            try? fm.removeItem(at: dest)
            throw NSError(domain: "Helix", code: 1, userInfo: [NSLocalizedDescriptionKey: String(localized: "This app already has the most save profiles it can have.")])
        }

        model.appDataFolderNames.append(folder)
        let container = LCContainer(folderName: folder, name: name, isShared: false)
        app.addContainer(container, keychainGroup: group)

        if let source {
            let from = source.containerURL
            for item in (try? fm.contentsOfDirectory(at: from, includingPropertiesForKeys: nil)) ?? [] where item.lastPathComponent != "LCContainerInfo.plist" {
                try? fm.copyItem(at: item, to: dest.appendingPathComponent(item.lastPathComponent))
            }
        }
        app.selectedContainer = container
    }
}

// MARK: - Backups browser

extension HelixBackup {
    static var keepCount: Int {
        get { max(1, UserDefaults.standard.object(forKey: "helix.backupKeep") as? Int ?? 2) }
        set { UserDefaults.standard.set(max(1, min(10, newValue)), forKey: "helix.backupKeep") }
    }

    static var backupsRoot: URL { LCPath.docPath.appendingPathComponent("Backups") }

    struct Item: Identifiable {
        let url: URL
        let app: String
        let size: Int64
        let date: Date
        var id: URL { url }
    }

    static func allBackups() -> [Item] {
        let fm = FileManager.default
        var items: [Item] = []
        for appDir in (try? fm.contentsOfDirectory(at: backupsRoot, includingPropertiesForKeys: nil)) ?? [] {
            for file in (try? fm.contentsOfDirectory(at: appDir, includingPropertiesForKeys: [.fileSizeKey, .creationDateKey])) ?? [] {
                let v = try? file.resourceValues(forKeys: [.fileSizeKey, .creationDateKey])
                items.append(Item(url: file, app: appDir.lastPathComponent, size: Int64(v?.fileSize ?? 0), date: v?.creationDate ?? .distantPast))
            }
        }
        return items.sorted { $0.date > $1.date }
    }

    /// Applies the keep-count to every app's backup folder.
    static func prune() {
        let fm = FileManager.default
        for appDir in (try? fm.contentsOfDirectory(at: backupsRoot, includingPropertiesForKeys: nil)) ?? [] {
            let files = ((try? fm.contentsOfDirectory(at: appDir, includingPropertiesForKeys: [.creationDateKey])) ?? [])
                .sorted { ((try? $0.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? .distantPast) >
                          ((try? $1.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? .distantPast) }
            for old in files.dropFirst(keepCount) { try? fm.removeItem(at: old) }
        }
    }
}

// MARK: - First-run guide

/// The first-run guide. It opens on Helix's first launch, and again on each launch until a certificate is imported
/// (Settings → Advanced → Redo first-time setup brings it back). It stays open while you work through it: step 1
/// asks SideStore for the certificate directly, and every step ticks itself as soon as it's done.
struct HelixWelcomeView: View {
    @ObservedObject private var health = HelixHealth.shared
    @EnvironmentObject private var sharedModel: SharedModel
    @State private var requesting = false
    @State private var note: String?
    @State private var copied = false

    static let shownKey = "helix.welcomeShown"

    /// Whether the guide should open by itself at launch.
    static var shouldShowAtLaunch: Bool {
        if !UserDefaults.standard.bool(forKey: shownKey) { return true }
        let trollStore = access("\(Bundle.main.bundlePath)/../_TrollStore", 0) == 0
        return !trollStore && LCSharedUtils.certificatePassword() == nil
    }

    private func check(_ id: String) -> HelixCheck? { health.checks.first { $0.id == id } }
    private var certOK: Bool { check("cert")?.status == .ok || check("cert")?.status == .warn && LCSharedUtils.certificatePassword() != nil }
    private var certFailed: Bool { check("cert")?.status == .fail && LCSharedUtils.certificatePassword() != nil }
    private var installProblems: [HelixCheck] { ["group", "helper"].compactMap(check).filter { $0.status != .ok } }
    private var allSet: Bool { certOK && !sharedModel.apps.isEmpty }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text(allSet ? String(localized: "You're all set.") : String(localized: "Three steps and you're playing."))
                    .font(.system(size: 15)).foregroundStyle(.white.opacity(0.65))

                if !installProblems.isEmpty { installCard }

                if HelixHubLink.isAvailable {
                    // HelixHub built in: its certificate comes over by itself once HelixHub has signed Helix.
                    step(1, String(localized: "Sign in to HelixHub"), done: certOK,
                         text: String(localized: "Games need the certificate HelixHub signs with. Open HelixHub, sign in and refresh Helix once: Helix picks the certificate up by itself."),
                         button: certOK ? nil : String(localized: "Open HelixHub")) {
                        HelixHubLink.open(delegate: nil)
                    }
                } else {
                    step(1, String(localized: "Import your SideStore certificate"), done: certOK,
                         text: certFailed ? (check("cert")?.detail ?? String(localized: "The certificate needs importing again."))
                                          : note ?? String(localized: "Games need it to run. Helix asks SideStore for it: SideStore opens for a moment and sends you back here."),
                         button: certOK ? nil : (requesting ? String(localized: "Waiting for SideStore…") : (certFailed ? String(localized: "Import again") : String(localized: "Import from SideStore")))) {
                        Task { await importCertificate() }
                    }
                }
                step(2, String(localized: "Set up JIT (optional)"), done: HelixDebugger.isReady,
                     text: String(localized: "Only for apps that need JIT, such as emulators. You need WireGuard (or LocalDevVPN) from the App Store. Skip this for now if you're not sure."),
                     button: HelixDebugger.isReady ? nil : String(localized: "Set up JIT")) {
                    sharedModel.panel = .jit
                }
                step(3, String(localized: "Add your first game"), done: !sharedModel.apps.isEmpty,
                     text: "Pick a game's .ipa from Files. Helix installs it and it appears in your Library.",
                     button: sharedModel.apps.isEmpty ? String(localized: "Choose an IPA") : nil) {
                    finish(); sharedModel.selectedTab = .library; sharedModel.requestAddApp = true
                }

                if allSet {
                    Label("Everything's ready. Pick a game in the Library and press Play.", systemImage: "checkmark.seal.fill")
                        .font(.footnote.weight(.semibold)).foregroundStyle(Helix.ready)
                } else if certFailed || !installProblems.isEmpty {
                    helpCard
                }

                Button { finish() } label: {
                    Text(allSet ? "Start playing" : "Done for now").font(.system(size: 16, weight: .semibold)).foregroundStyle(Helix.ink)
                        .frame(maxWidth: .infinity, minHeight: 46).background(Helix.cream, in: Capsule())
                }
                .buttonStyle(HelixPressStyle())
                .padding(.top, 6)
                if !certOK {
                    Text("This guide opens again next time until the certificate is imported. You can also find it in Settings → Setup guide.")
                        .font(.caption).foregroundStyle(.white.opacity(0.45))
                }
            }
            .padding(.horizontal, 22).padding(.bottom, 40)
        }
        .task { await health.run() }
        // Coming back from SideStore: give Settings a moment to store the certificate, then check again.
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in recheck() }
        .onChange(of: sharedModel.deepLink) { _ in recheck() }
        .onChange(of: sharedModel.apps.count) { _ in recheck() }
    }

    private func finish() {
        UserDefaults.standard.set(true, forKey: Self.shownKey)
        sharedModel.panel = nil
    }

    private func recheck() {
        Task {
            try? await Task.sleep(for: .milliseconds(700))
            await health.run()
            if LCSharedUtils.certificatePassword() != nil { requesting = false }
        }
    }

    private func importCertificate() async {
        note = nil
        if UserDefaults.sideStoreExist() {
            // SideStore built into Helix: Settings reads it from the keychain, with a confirmation.
            finish(); sharedModel.selectedTab = .settings
            return
        }
        requesting = true
        if !(await HelixCertificateImport.requestFromStore()) {
            requesting = false
            note = String(localized: "Couldn't open \(LCUtils.getStoreName()). Make sure it's installed and opens, then try again.")
        } else {
            // If SideStore doesn't send anything back, let the button be pressed again.
            try? await Task.sleep(for: .seconds(20))
            if requesting { requesting = false; recheck() }
        }
    }

    private var installCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label("Helix wasn't installed quite right", systemImage: "exclamationmark.triangle.fill")
                .font(.system(size: 15, weight: .semibold)).foregroundStyle(.orange)
            ForEach(installProblems) { c in
                Text("\(c.title): \(c.detail)").font(.footnote).foregroundStyle(.white.opacity(0.7))
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(14).frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private var helpCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Need help?").font(.system(size: 15, weight: .semibold)).foregroundStyle(.white)
            Text("Copy a setup report and paste it in #install-help on the Helix Discord. It leaves out your device ID, team ID and Apple ID.")
                .font(.footnote).foregroundStyle(.white.opacity(0.66)).fixedSize(horizontal: false, vertical: true)
            Button {
                Task {
                    UIPasteboard.general.string = await health.diagnostics()
                    copied = true
                }
            } label: {
                Text(copied ? "Copied" : "Copy report").font(.system(size: 13, weight: .semibold)).foregroundStyle(Helix.ink)
                    .padding(.horizontal, 14).frame(height: 30).background(Helix.cream, in: Capsule())
            }
            .buttonStyle(HelixPressStyle())
        }
        .padding(14).frame(maxWidth: .infinity, alignment: .leading)
        .background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private func step(_ n: Int, _ title: String, done: Bool, text: String, button: String?, action: @escaping () -> Void) -> some View {
        HStack(alignment: .top, spacing: 12) {
            ZStack {
                Circle().fill(done ? Helix.ready : .white.opacity(0.12)).frame(width: 28, height: 28)
                if done { Image(systemName: "checkmark").font(.system(size: 13, weight: .bold)).foregroundStyle(Helix.ink) }
                else { Text("\(n)").font(.system(size: 14, weight: .bold)).foregroundStyle(.white) }
            }
            VStack(alignment: .leading, spacing: 6) {
                Text(title).font(.system(size: 15, weight: .semibold)).foregroundStyle(.white)
                if !done {
                    Text(text).font(.footnote).foregroundStyle(.white.opacity(0.66)).fixedSize(horizontal: false, vertical: true)
                }
                if let button {
                    Button(action: action) {
                        Text(button).font(.system(size: 13, weight: .semibold)).foregroundStyle(Helix.ink)
                            .padding(.horizontal, 14).frame(height: 30).background(Helix.cream, in: Capsule())
                    }
                    .buttonStyle(HelixPressStyle())
                    .disabled(button == String(localized: "Waiting for SideStore…"))
                }
            }
            Spacer(minLength: 0)
        }
        .padding(14).frame(maxWidth: .infinity, alignment: .leading)
        .background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .animation(.easeOut(duration: 0.25), value: done)
    }
}
