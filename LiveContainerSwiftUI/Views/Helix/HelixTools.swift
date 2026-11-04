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

    static func shouldOffer(_ app: LCAppModel) -> Bool {
        HelixAppStats.record(for: app.appInfo.relativeBundlePath ?? app.helixId).streak >= 2
    }

    static func begin(_ app: LCAppModel) {
        let id = app.appInfo.relativeBundlePath ?? app.helixId
        var saved = UserDefaults.standard.dictionary(forKey: key) ?? [:]
        if saved[id] == nil {
            saved[id] = ["tweak": app.uiTweakFolder ?? "", "jit": app.uiIsJITNeeded]
            UserDefaults.standard.set(saved, forKey: key)
        }
        UserDefaults.standard.set(Date(), forKey: stampKey)
        app.uiTweakFolder = nil
        app.uiIsJITNeeded = false
        HelixAppStats.clearStreak(id)
    }

    static func restoreIfNeeded(apps: [LCAppModel], force: Bool) {
        guard let saved = UserDefaults.standard.dictionary(forKey: key), !saved.isEmpty else { return }
        if !force, let stamp = UserDefaults.standard.object(forKey: stampKey) as? Date, -stamp.timeIntervalSinceNow < 20 { return }
        for app in apps {
            let id = app.appInfo.relativeBundlePath ?? app.helixId
            guard let original = saved[id] as? [String: Any] else { continue }
            let tweak = original["tweak"] as? String ?? ""
            app.uiTweakFolder = tweak.isEmpty ? nil : tweak
            app.uiIsJITNeeded = original["jit"] as? Bool ?? false
        }
        UserDefaults.standard.removeObject(forKey: key)
    }
}

// MARK: - Adding files to an app

enum HelixFiles {
    enum Failure: LocalizedError {
        case noContainer
        var errorDescription: String? { "This app has no data folder yet. Open it once first." }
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
                guard extract(url.path, temp.path, Progress()) == 0 else { continue }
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
    static func add(to app: LCAppModel, name: String, copyingFrom source: LCContainer?) throws {
        let fm = FileManager.default
        let model = DataManager.shared.model
        let folder = UUID().uuidString
        let dest = LCPath.dataPath.appendingPathComponent(folder)
        try fm.createDirectory(at: dest, withIntermediateDirectories: false)

        var free = Set(0..<SharedModel.keychainAccessGroupCount)
        for c in app.uiContainers { free.remove(c.keychainGroupId) }
        guard let group = free.randomElement() else {
            try? fm.removeItem(at: dest)
            throw NSError(domain: "Helix", code: 1, userInfo: [NSLocalizedDescriptionKey: "This app already has the most save profiles it can have."])
        }

        model.appDataFolderNames.append(folder)
        let container = LCContainer(folderName: folder, name: name, isShared: false)
        app.uiContainers.append(container)
        app.appInfo.containers = app.uiContainers
        container.makeLCContainerInfoPlist(appIdentifier: app.appInfo.bundleIdentifier() ?? "", keychainGroupId: group)

        if let source {
            let from = source.containerURL
            for item in (try? fm.contentsOfDirectory(at: from, includingPropertiesForKeys: nil)) ?? [] where item.lastPathComponent != "LCContainerInfo.plist" {
                try? fm.copyItem(at: item, to: dest.appendingPathComponent(item.lastPathComponent))
            }
        }
        app.uiSelectedContainer = container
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

struct HelixBackupsView: View {
    @State private var items = HelixBackup.allBackups()
    @State private var keep = HelixBackup.keepCount
    @State private var confirmAll = false

    private var total: Int64 { items.reduce(0) { $0 + $1.size } }
    private var grouped: [(String, [HelixBackup.Item])] {
        Dictionary(grouping: items, by: \.app).sorted { $0.key.localizedCaseInsensitiveCompare($1.key) == .orderedAscending }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text(items.isEmpty ? "No backups yet." : "\(items.count) backup\(items.count == 1 ? "" : "s") using \(HelixStats.bytes(total))")
                    .font(.system(size: 15, weight: .semibold)).foregroundStyle(.white)

                HStack {
                    Text("Keep the latest").foregroundStyle(.white)
                    Spacer()
                    Stepper("\(keep) per app", value: $keep, in: 1...10)
                        .fixedSize().foregroundStyle(.white.opacity(0.8))
                        .onChange(of: keep) { _, n in
                            HelixBackup.keepCount = n
                            HelixBackup.prune()
                            items = HelixBackup.allBackups()
                        }
                }
                .font(.system(size: 15))
                .padding(.horizontal, 16).frame(minHeight: 52)
                .background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                Text("Helix backs an app's data up before each update. Older backups beyond this number are removed automatically.")
                    .font(.caption).foregroundStyle(.white.opacity(0.5))

                ForEach(grouped, id: \.0) { app, files in
                    Helix.caption(app).padding(.top, 6)
                    VStack(spacing: 0) {
                        ForEach(Array(files.enumerated()), id: \.element.id) { i, f in
                            if i > 0 { Divider().overlay(.white.opacity(0.08)) }
                            HStack(spacing: 12) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(DateFormatter.localizedString(from: f.date, dateStyle: .medium, timeStyle: .short))
                                        .font(.system(size: 14, weight: .semibold)).foregroundStyle(.white)
                                    Text(HelixStats.bytes(f.size)).font(.caption).foregroundStyle(.white.opacity(0.55))
                                }
                                Spacer()
                                Button { HelixBackup.share(f.url) } label: {
                                    Image(systemName: "square.and.arrow.up").foregroundStyle(.white)
                                }
                                Button { try? FileManager.default.removeItem(at: f.url); items = HelixBackup.allBackups() } label: {
                                    Image(systemName: "trash").foregroundStyle(.red)
                                }
                            }
                            .buttonStyle(.plain)
                            .padding(.horizontal, 16).frame(minHeight: 54)
                        }
                    }
                    .background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }

                if !items.isEmpty {
                    Button(role: .destructive) { confirmAll = true } label: {
                        Text("Delete all backups").font(.system(size: 15, weight: .semibold)).foregroundStyle(.red)
                            .frame(maxWidth: .infinity, minHeight: 48)
                            .background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }
                    .padding(.top, 6)
                }
                Text("To restore one, open the app's card and choose Restore data. Backups are also in Helix's folder in the Files app.")
                    .font(.caption).foregroundStyle(.white.opacity(0.5))
            }
            .padding(.horizontal, 22).padding(.bottom, 40)
        }
        .alert("Delete every backup?", isPresented: $confirmAll) {
            Button("Delete", role: .destructive) {
                try? FileManager.default.removeItem(at: HelixBackup.backupsRoot)
                items = HelixBackup.allBackups()
            }
            Button("Cancel", role: .cancel) {}
        } message: { Text("This frees \(HelixStats.bytes(total)). It can't be undone.") }
        .onAppear { items = HelixBackup.allBackups() }
    }
}

// MARK: - First-run guide

struct HelixWelcomeView: View {
    @ObservedObject private var health = HelixHealth.shared
    @EnvironmentObject private var sharedModel: SharedModel

    private func status(_ id: String) -> HelixStatus? { health.checks.first { $0.id == id }?.status }
    private var certOK: Bool { status("cert") == .ok }
    private var stikOK: Bool { status("jit") == .ok }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text("Three steps and you're playing.").font(.system(size: 15)).foregroundStyle(.white.opacity(0.65))
                step(1, "Import your SideStore certificate", done: certOK,
                     text: "Lets apps run without JIT. In Settings, choose Import Certificate from SideStore.",
                     button: certOK ? nil : "Go to Settings") {
                    sharedModel.panel = nil; sharedModel.selectedTab = .settings
                }
                step(2, "Install StikDebug (optional)", done: stikOK,
                     text: "Only for apps that need JIT, such as emulators. Helix starts it for you.",
                     button: stikOK ? nil : "Get StikDebug") {
                    UIApplication.shared.open(URL(string: "https://github.com/StikDebug/StikDebug")!)
                }
                step(3, "Add your first app", done: !sharedModel.apps.isEmpty,
                     text: "Pick an IPA from Files. Helix installs it and it appears in your Library.",
                     button: sharedModel.apps.isEmpty ? "Choose an IPA" : nil) {
                    sharedModel.panel = nil; sharedModel.selectedTab = .library; sharedModel.requestAddApp = true
                }
                Button {
                    UserDefaults.standard.set(true, forKey: "helix.welcomeShown")
                    sharedModel.panel = nil
                } label: {
                    Text("Done").font(.system(size: 16, weight: .semibold)).foregroundStyle(Helix.ink)
                        .frame(maxWidth: .infinity, minHeight: 46).background(Helix.cream, in: Capsule())
                }
                .buttonStyle(HelixPressStyle())
                .padding(.top, 6)
            }
            .padding(.horizontal, 22).padding(.bottom, 40)
        }
        .task { await health.run() }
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
                Text(text).font(.footnote).foregroundStyle(.white.opacity(0.66)).fixedSize(horizontal: false, vertical: true)
                if let button {
                    Button(action: action) {
                        Text(button).font(.system(size: 13, weight: .semibold)).foregroundStyle(Helix.ink)
                            .padding(.horizontal, 14).frame(height: 30).background(Helix.cream, in: Capsule())
                    }
                    .buttonStyle(HelixPressStyle())
                }
            }
            Spacer(minLength: 0)
        }
        .padding(14).frame(maxWidth: .infinity, alignment: .leading)
        .background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}
