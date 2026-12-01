//
//  HelixStats.swift
//  Helix
//
//  Per-app numbers: storage (app, data, cache), launch count, last played, and
//  favourites. Sizes are measured off the main thread and cached.
//

import SwiftUI

struct HelixSizes: Equatable {
    var app: Int64 = 0
    var data: Int64 = 0
    var cache: Int64 = 0
    var total: Int64 { app + data }
}

@MainActor
final class HelixStats: ObservableObject {
    static let shared = HelixStats()
    @Published private(set) var sizes: [String: HelixSizes] = [:]
    @Published private(set) var launches: [String: Int] = [:]
    @Published private(set) var favourites: Set<String> = []

    private let launchKey = "helix.launches.v1"
    private let favKey = "helix.favourites.v1"
    private var inFlight: Set<String> = []

    private init() {
        launches = (UserDefaults.standard.dictionary(forKey: launchKey) as? [String: Int]) ?? [:]
        favourites = Set(UserDefaults.standard.stringArray(forKey: favKey) ?? [])
    }

    // MARK: Launches and favourites

    func recordLaunch(_ id: String) {
        launches[id, default: 0] += 1
        UserDefaults.standard.set(launches, forKey: launchKey)
    }

    func toggleFavourite(_ id: String) {
        if favourites.contains(id) { favourites.remove(id) } else { favourites.insert(id) }
        UserDefaults.standard.set(Array(favourites), forKey: favKey)
    }

    /// Favourites and launch counts used to be keyed by bundle ID, which two copies of one app share.
    /// Move them to the per-install key once; the first copy found keeps them.
    func migrateKeys(_ apps: [LCAppModel]) {
        let flag = "helix.statsKeys.v2"
        guard !apps.isEmpty, !UserDefaults.standard.bool(forKey: flag) else { return }
        var moved = Set<String>()
        for app in apps {
            let old = app.helixBundleId, new = app.helixId
            guard !old.isEmpty, old != new, !moved.contains(old) else { continue }
            moved.insert(old)
            if favourites.remove(old) != nil { favourites.insert(new) }
            if let n = launches.removeValue(forKey: old) { launches[new, default: 0] += n }
        }
        UserDefaults.standard.set(Array(favourites), forKey: favKey)
        UserDefaults.standard.set(launches, forKey: launchKey)
        UserDefaults.standard.set(true, forKey: flag)
    }

    // MARK: Sizes

    func refresh(_ app: LCAppModel, force: Bool = false) async {
        let id = app.helixId
        if !force, sizes[id] != nil, inFlight.contains(id) { return }
        guard !inFlight.contains(id) else { return }
        inFlight.insert(id)
        let bundle = app.appInfo.bundlePath()
        let folders = app.uiContainers.map { LCPath.dataPath.appendingPathComponent($0.folderName) }
        let result = await Task.detached(priority: .utility) { () -> HelixSizes in
            var s = HelixSizes()
            if let bundle { s.app = Self.size(of: URL(fileURLWithPath: bundle)) }
            for f in folders {
                s.data += Self.size(of: f)
                s.cache += Self.size(of: f.appendingPathComponent("Library/Caches"))
                s.cache += Self.size(of: f.appendingPathComponent("tmp"))
            }
            return s
        }.value
        sizes[id] = result
        inFlight.remove(id)
    }

    /// Empties each container's Library/Caches and tmp. Apps rebuild these themselves.
    func clearCache(_ app: LCAppModel) async {
        let folders = app.uiContainers.map { LCPath.dataPath.appendingPathComponent($0.folderName) }
        await Task.detached(priority: .utility) {
            let fm = FileManager.default
            for f in folders {
                for sub in ["Library/Caches", "tmp"] {
                    let dir = f.appendingPathComponent(sub)
                    for item in (try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? [] {
                        try? fm.removeItem(at: item)
                    }
                }
            }
        }.value
        await refresh(app, force: true)
    }

    nonisolated static func size(of url: URL) -> Int64 {
        let fm = FileManager.default
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: url.path, isDirectory: &isDir) else { return 0 }
        if !isDir.boolValue {
            return Int64((try? url.resourceValues(forKeys: [.totalFileAllocatedSizeKey]).totalFileAllocatedSize) ?? 0)
        }
        guard let walker = fm.enumerator(at: url, includingPropertiesForKeys: [.totalFileAllocatedSizeKey, .isRegularFileKey],
                                         options: [], errorHandler: nil) else { return 0 }
        var total: Int64 = 0
        for case let file as URL in walker {
            let v = try? file.resourceValues(forKeys: [.totalFileAllocatedSizeKey, .isRegularFileKey])
            if v?.isRegularFile == true { total += Int64(v?.totalFileAllocatedSize ?? 0) }
        }
        return total
    }

    static func bytes(_ n: Int64) -> String {
        let f = ByteCountFormatter()
        f.countStyle = .file
        f.allowsNonnumericFormatting = false
        return f.string(fromByteCount: n)
    }

    static func ago(_ date: Date?) -> String? {
        guard let date, date.timeIntervalSince1970 > 1 else { return nil }
        let f = RelativeDateTimeFormatter()
        f.unitsStyle = .short
        return f.localizedString(for: date, relativeTo: Date())
    }

    /// Free space on the device, and how much Helix's apps and data take.
    static func deviceFree() -> (free: Int64, total: Int64) {
        let v = try? URL(fileURLWithPath: NSHomeDirectory())
            .resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey, .volumeTotalCapacityKey])
        return (v?.volumeAvailableCapacityForImportantUsage ?? 0, Int64(v?.volumeTotalCapacity ?? 0))
    }
}

/// Compact storage overview for the top of Settings.
struct HelixStorageSummary: View {
    @EnvironmentObject private var shared: SharedModel
    @ObservedObject private var stats = HelixStats.shared

    var body: some View {
        let apps = shared.apps + shared.hiddenApps
        let used = apps.reduce(Int64(0)) { $0 + (stats.sizes[$1.helixId]?.total ?? 0) }
        let cache = apps.reduce(Int64(0)) { $0 + (stats.sizes[$1.helixId]?.cache ?? 0) }
        let device = HelixStats.deviceFree()
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text(HelixStats.bytes(used)).font(.system(size: 26, weight: .bold)).foregroundStyle(.white)
                Text("used by \(apps.count) app\(apps.count == 1 ? "" : "s")").font(.footnote).foregroundStyle(.white.opacity(0.6))
                Spacer()
            }
            GeometryReader { g in
                let frac = device.total > 0 ? min(1, CGFloat(used) / CGFloat(device.total)) : 0
                ZStack(alignment: .leading) {
                    Capsule().fill(.white.opacity(0.1))
                    Capsule().fill(Helix.cream).frame(width: max(6, g.size.width * frac))
                }
            }
            .frame(height: 8)
            HStack {
                Text("\(HelixStats.bytes(device.free)) free on this device")
                Spacer()
                if cache > 0 { Text("\(HelixStats.bytes(cache)) cache") }
            }
            .font(.footnote).foregroundStyle(.white.opacity(0.6))
        }
        .padding(.vertical, 6)
        .contentShape(Rectangle())
        .onTapGesture { shared.panel = .storage }
        .helixFocusable("storage", .button { shared.panel = .storage })
        .overlay(alignment: .topTrailing) {
            Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.white.opacity(0.4)).padding(.top, 8)
        }
        .task {
            for app in apps { await stats.refresh(app) }
        }
    }
}
