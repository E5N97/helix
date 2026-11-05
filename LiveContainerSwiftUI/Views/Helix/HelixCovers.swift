//
//  HelixCovers.swift
//  Helix
//
//  Your own cover art for an app (used in place of its icon across the Library),
//  and collections: named shelves you put apps into.
//

import SwiftUI

enum HelixCovers {
    private static var memory: [String: UIImage] = [:]

    private static var dir: URL {
        let d = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Helix/Covers", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }

    static func key(_ info: LCAppInfo) -> String {
        (info.relativeBundlePath ?? info.bundleIdentifier() ?? "app").replacingOccurrences(of: "/", with: "_")
    }

    private static func file(_ key: String) -> URL { dir.appendingPathComponent("\(key).jpg") }

    static func image(for key: String) -> UIImage? {
        if let cached = memory[key] { return cached }
        guard let data = try? Data(contentsOf: file(key)), let image = UIImage(data: data) else { return nil }
        memory[key] = image
        return image
    }

    static func has(_ key: String) -> Bool { FileManager.default.fileExists(atPath: file(key).path) }

    /// Crops to a centred square and stores it at 1024 points.
    @discardableResult
    static func save(_ data: Data, for key: String) -> Bool {
        guard let source = UIImage(data: data)?.cgImage else { return false }
        let side = min(source.width, source.height)
        let crop = CGRect(x: (source.width - side) / 2, y: (source.height - side) / 2, width: side, height: side)
        guard let cropped = source.cropping(to: crop) else { return false }
        let target = CGSize(width: 1024, height: 1024)
        let renderer = UIGraphicsImageRenderer(size: target)
        let image = renderer.image { _ in UIImage(cgImage: cropped).draw(in: CGRect(origin: .zero, size: target)) }
        guard let jpeg = image.jpegData(compressionQuality: 0.9) else { return false }
        do { try jpeg.write(to: file(key), options: .atomic) } catch { return false }
        memory[key] = image
        return true
    }

    static func remove(_ key: String) {
        try? FileManager.default.removeItem(at: file(key))
        memory[key] = nil
    }
}

enum HelixCollections {
    private static func key(_ app: LCAppModel) -> String { "helix.collection.\(app.appInfo.relativeBundlePath ?? app.helixId)" }

    static func name(for app: LCAppModel) -> String? {
        let n = UserDefaults.standard.string(forKey: key(app))
        return (n?.isEmpty ?? true) ? nil : n
    }

    @MainActor static func set(_ name: String?, for app: LCAppModel) {
        let trimmed = name?.trimmingCharacters(in: .whitespacesAndNewlines)
        if let trimmed, !trimmed.isEmpty { UserDefaults.standard.set(trimmed, forKey: key(app)) }
        else { UserDefaults.standard.removeObject(forKey: key(app)) }
        HelixCategories.invalidate()
        app.objectWillChange.send()
        HelixStats.shared.objectWillChange.send()
    }

    @MainActor static func rename(_ old: String, to new: String, in apps: [LCAppModel]) {
        for app in apps where name(for: app) == old { set(new, for: app) }
    }

    /// Takes the apps out of the collection; the apps themselves stay installed.
    @MainActor static func remove(_ collection: String, in apps: [LCAppModel]) {
        for app in apps where name(for: app) == collection { set(nil, for: app) }
    }

    static func allNames() -> [String] {
        let prefix = "helix.collection."
        let all = UserDefaults.standard.dictionaryRepresentation().filter { $0.key.hasPrefix(prefix) }.compactMap { $0.value as? String }
        return Array(Set(all.filter { !$0.isEmpty })).sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
    }

    /// Every collection name in use, sorted.
    static func names(in apps: [LCAppModel]) -> [String] {
        Array(Set(apps.compactMap(name(for:)))).sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
    }
}
