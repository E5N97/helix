//
//  HelixRepair.swift
//  Helix
//
//  Library repair (broken installs, orphaned data, temporary files), the IPA
//  inspector that stops IPAs that can never run, and the Inbox folder.
//

import SwiftUI

// MARK: - Sizes

enum HelixDisk {
    static func size(of url: URL) -> Int64 {
        let fm = FileManager.default
        guard let walker = fm.enumerator(at: url, includingPropertiesForKeys: [.totalFileAllocatedSizeKey, .isRegularFileKey], options: []) else { return 0 }
        var total: Int64 = 0
        for case let file as URL in walker {
            let v = try? file.resourceValues(forKeys: [.totalFileAllocatedSizeKey, .isRegularFileKey])
            if v?.isRegularFile == true { total += Int64(v?.totalFileAllocatedSize ?? 0) }
        }
        return total
    }
}

// MARK: - Repair

struct HelixFinding: Identifiable {
    enum Kind { case brokenApp(URL), orphanData(String), tempFiles }
    let id = UUID()
    let kind: Kind
    let title: String
    let detail: String
    let size: Int64
}

@MainActor
final class HelixRepair: ObservableObject {
    @Published var findings: [HelixFinding] = []
    @Published var scanning = false
    @Published var lastFixed: String?

    var totalSize: Int64 { findings.reduce(0) { $0 + $1.size } }

    func scan() async {
        scanning = true
        defer { scanning = false }
        let model = DataManager.shared.model

        // Data folders some app still points at.
        var used = Set<String>()
        for app in model.apps + model.hiddenApps { for c in app.appInfo.containers { used.insert(c.folderName) } }
        let dataFolders = (try? FileManager.default.contentsOfDirectory(atPath: LCPath.dataPath.path)) ?? []

        let result = await Task.detached(priority: .userInitiated) { () -> [HelixFinding] in
            let fm = FileManager.default
            var out: [HelixFinding] = []

            // 1. Half-installed or damaged apps.
            for name in (try? fm.contentsOfDirectory(atPath: LCPath.bundlePath.path)) ?? [] where name.hasSuffix(".app") {
                let url = LCPath.bundlePath.appendingPathComponent(name)
                let plist = NSDictionary(contentsOf: url.appendingPathComponent("Info.plist")) as? [String: Any]
                let exe = plist?["CFBundleExecutable"] as? String
                let healthy = plist?["CFBundleIdentifier"] != nil && exe != nil
                    && fm.fileExists(atPath: url.appendingPathComponent(exe!).path)
                if !healthy || LCAppInfo(bundlePath: url.path) == nil {
                    out.append(HelixFinding(kind: .brokenApp(url), title: name,
                                            detail: String(localized: "Damaged or half-installed. Helix can't read it, so it can't be opened."),
                                            size: HelixDisk.size(of: url)))
                }
            }

            // 2. Data left behind by apps that were uninstalled.
            for folder in dataFolders where !used.contains(folder) {
                let url = LCPath.dataPath.appendingPathComponent(folder)
                var isDir: ObjCBool = false
                guard fm.fileExists(atPath: url.path, isDirectory: &isDir), isDir.boolValue else { continue }
                let owner = LCContainer(folderName: folder, name: folder, isShared: false).appIdentifier
                out.append(HelixFinding(kind: .orphanData(folder), title: owner ?? String(localized: "Unknown app"),
                                        detail: String(localized: "Data from an app that isn't installed any more."),
                                        size: HelixDisk.size(of: url)))
            }

            // 3. Leftovers from installs and exports.
            let tmp = fm.temporaryDirectory
            let tmpSize = HelixDisk.size(of: tmp)
            if tmpSize > 1_000_000 {
                out.append(HelixFinding(kind: .tempFiles, title: String(localized: "Temporary files"),
                                        detail: String(localized: "Leftovers from installs, backups and exports."), size: tmpSize))
            }
            return out.sorted { $0.size > $1.size }
        }.value
        findings = result
    }

    func fix(_ items: [HelixFinding]) {
        let fm = FileManager.default
        let model = DataManager.shared.model
        var freed: Int64 = 0
        for f in items {
            switch f.kind {
            case .brokenApp(let url):
                try? fm.removeItem(at: url)
            case .orphanData(let folder):
                try? fm.removeItem(at: LCPath.dataPath.appendingPathComponent(folder))
                LCUtils.removeAppKeychain(dataUUID: folder)
                model.appDataFolderNames.removeAll { $0 == folder }
            case .tempFiles:
                for item in (try? fm.contentsOfDirectory(at: fm.temporaryDirectory, includingPropertiesForKeys: nil)) ?? [] {
                    try? fm.removeItem(at: item)
                }
            }
            freed += f.size
        }
        lastFixed = String(localized: "Freed \(HelixStats.bytes(freed)).")
        findings.removeAll { f in items.contains { $0.id == f.id } }
    }
}

struct HelixRepairView: View {
    @StateObject private var repair = HelixRepair()
    @State private var confirm = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 10) {
                    Image(systemName: repair.scanning ? "hourglass" : (repair.findings.isEmpty ? "checkmark.circle.fill" : "wrench.and.screwdriver.fill"))
                        .font(.system(size: 22)).foregroundStyle(repair.findings.isEmpty && !repair.scanning ? Helix.ready : .orange)
                    Text(repair.scanning ? String(localized: "Checking…")
                         : repair.findings.isEmpty ? String(localized: "Your library is healthy")
                         : repair.findings.count == 1 ? String(localized: "1 thing to clean up, \(HelixStats.bytes(repair.totalSize))") : String(localized: "\(repair.findings.count) things to clean up, \(HelixStats.bytes(repair.totalSize))"))
                        .font(.system(size: 17, weight: .semibold)).foregroundStyle(.white)
                    Spacer()
                    if repair.scanning { ProgressView().tint(Helix.cream) }
                }
                if let done = repair.lastFixed {
                    Label(done, systemImage: "checkmark").font(.footnote).foregroundStyle(Helix.ready)
                }

                ForEach(repair.findings) { f in
                    HStack(alignment: .top, spacing: 12) {
                        Image(systemName: icon(f)).foregroundStyle(.orange).font(.system(size: 18)).padding(.top, 1)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(f.title).font(.system(size: 15, weight: .semibold)).foregroundStyle(.white).lineLimit(2)
                            Text(f.detail).font(.footnote).foregroundStyle(.white.opacity(0.66)).fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer(minLength: 8)
                        Text(HelixStats.bytes(f.size)).font(.footnote.weight(.semibold)).foregroundStyle(.white.opacity(0.7))
                    }
                    .padding(14).background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }

                HStack(spacing: 10) {
                    if !repair.findings.isEmpty {
                        Button { confirm = true } label: {
                            Text("Clean up all").font(.system(size: 14, weight: .semibold)).foregroundStyle(Helix.ink)
                                .padding(.horizontal, 18).frame(height: 38).background(Helix.cream, in: Capsule())
                        }
                        .buttonStyle(HelixPressStyle())
                    }
                    Button { Task { await repair.scan() } } label: {
                        Label("Check again", systemImage: "arrow.clockwise").font(.system(size: 13, weight: .semibold)).foregroundStyle(.white)
                            .padding(.horizontal, 14).frame(height: 38).background(.white.opacity(0.1), in: Capsule())
                    }
                    .buttonStyle(HelixPressStyle())
                }
                .padding(.top, 4)
                Text("Damaged installs and temporary files are always safe to remove. Data from uninstalled apps can't be brought back once it's deleted, so Helix asks first.")
                    .font(.caption2).foregroundStyle(.white.opacity(0.45))
            }
            .padding(.horizontal, 22).padding(.bottom, 40)
        }
        .task { await repair.scan() }
        .alert("Clean up \(HelixStats.bytes(repair.totalSize))?", isPresented: $confirm) {
            Button("Clean up", role: .destructive) { repair.fix(repair.findings) }
            Button("Cancel", role: .cancel) {}
        } message: { Text("This removes the items listed, including saves from apps that are no longer installed. It can't be undone.") }
    }

    private func icon(_ f: HelixFinding) -> String {
        switch f.kind {
        case .brokenApp: "exclamationmark.triangle.fill"
        case .orphanData: "externaldrive.badge.xmark"
        case .tempFiles: "trash"
        }
    }
}

// MARK: - IPA inspector

enum HelixInspector {
    struct Report {
        var name: String
        var arm64 = false
        var encrypted = false
        var minimumOS: String?
        var extensions = 0
    }

    /// The problem that makes this IPA impossible to run here, in plain English, or nil if it looks fine.
    static func blocker(forAppAt url: URL) -> String? {
        let r = inspect(url)
        if r.encrypted {
            return String(localized: "\(r.name) is an encrypted App Store IPA. Apple's encryption ties it to an account and a device, so it can't run in Helix. Use a decrypted IPA that you made from an app you own.")
        }
        if !r.arm64 {
            return String(localized: "\(r.name) isn't built for this kind of iPhone or iPad (no arm64 code), so it can't run in Helix.")
        }
        if let min = r.minimumOS, min.compare(UIDevice.current.systemVersion, options: .numeric) == .orderedDescending {
            return String(localized: "\(r.name) needs iOS \(min) or newer, and this device has iOS \(UIDevice.current.systemVersion).")
        }
        return nil
    }

    static func inspect(_ appURL: URL) -> Report {
        let info = NSDictionary(contentsOf: appURL.appendingPathComponent("Info.plist")) as? [String: Any] ?? [:]
        var r = Report(name: info["CFBundleDisplayName"] as? String ?? info["CFBundleName"] as? String ?? appURL.deletingPathExtension().lastPathComponent)
        r.minimumOS = info["MinimumOSVersion"] as? String
        r.extensions = ((try? FileManager.default.contentsOfDirectory(atPath: appURL.appendingPathComponent("PlugIns").path)) ?? []).count
        guard let exe = info["CFBundleExecutable"] as? String,
              let data = try? Data(contentsOf: appURL.appendingPathComponent(exe), options: .mappedIfSafe), data.count > 32 else {
            r.arm64 = true // can't tell; don't block
            return r
        }
        let (arm, crypt) = machO(data)
        r.arm64 = arm
        r.encrypted = crypt
        return r
    }

    private static func u32(_ d: Data, _ o: Int, bigEndian: Bool = false) -> UInt32 {
        guard o + 4 <= d.count else { return 0 }
        let v = d.subdata(in: o..<o + 4).withUnsafeBytes { $0.loadUnaligned(as: UInt32.self) }
        return bigEndian ? UInt32(bigEndian: v) : v
    }

    /// Returns (has an arm64 slice, that slice is FairPlay-encrypted).
    private static func machO(_ d: Data) -> (Bool, Bool) {
        let cpuARM64: UInt32 = 0x0100000C
        let magic = u32(d, 0)
        if magic == 0xFEEDFACF { return (u32(d, 4) == cpuARM64, encrypted(d, at: 0)) }
        if u32(d, 0, bigEndian: true) == 0xCAFEBABE {
            let n = Int(u32(d, 4, bigEndian: true))
            for i in 0..<min(n, 8) {
                let entry = 8 + i * 20
                if u32(d, entry, bigEndian: true) == cpuARM64 {
                    return (true, encrypted(d, at: Int(u32(d, entry + 8, bigEndian: true))))
                }
            }
            return (false, false)
        }
        return (true, false) // unknown format: don't block
    }

    private static func encrypted(_ d: Data, at base: Int) -> Bool {
        let ncmds = Int(u32(d, base + 16))
        var offset = base + 32
        for _ in 0..<min(ncmds, 200) {
            let cmd = u32(d, offset), size = Int(u32(d, offset + 4))
            if cmd == 0x2C { return u32(d, offset + 16) != 0 }   // LC_ENCRYPTION_INFO_64
            if size < 8 { break }
            offset += size
        }
        return false
    }
}

// MARK: - Inbox

enum HelixInbox {
    static var folder: URL {
        let url = LCPath.docPath.appendingPathComponent("To Install", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    /// A file that failed to install moves to "To Install/Failed", so it isn't retried every time Helix opens.
    static func setAside(_ url: URL) {
        let fm = FileManager.default
        guard url.deletingLastPathComponent().standardizedFileURL == folder.standardizedFileURL else { return }
        let failed = folder.appendingPathComponent("Failed", isDirectory: true)
        try? fm.createDirectory(at: failed, withIntermediateDirectories: true)
        let target = failed.appendingPathComponent(url.lastPathComponent)
        try? fm.removeItem(at: target)
        try? fm.moveItem(at: url, to: target)
    }

    /// IPAs waiting in the folder, skipping ones that were only just added (still copying).
    static func pending() -> [URL] {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        return files.filter { ["ipa", "tipa"].contains($0.pathExtension.lowercased()) }
            .filter { -(((try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast).timeIntervalSinceNow) > 3 }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
    }
}
