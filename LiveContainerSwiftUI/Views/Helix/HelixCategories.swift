//
//  HelixCategories.swift
//  Helix
//
//  Sorts apps into groups on their own. A collection you set by hand always wins.
//

import Foundation

enum HelixCategories {
    static var enabled: Bool {
        get { UserDefaults.standard.object(forKey: "helix.autoGroups") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "helix.autoGroups") }
    }

    private static let emulators = ["emu", "ppsspp", "dolphin", "retroarch", "melon", "flycast", "duckstation", "citra", "yuzu",
                                    "ryujinx", "armsx2", "pcsx", "snes9x", "mgba", "mupen", "redream", "vita3k", "rpcs3", "xemu",
                                    "openemu", "scummvm", "dosbox", "cemu", "provenance", "ishiiruka", "drastic", "gearboy",
                                    "nesds", "visualboy", "lemuroid", "skyline", "winlator", "touchhle", "hle", "play!", "aethersx2", "nethersx2"]
    private static let gameFrameworks = ["unityframework", "sdl2", "sdl3", "godot", "unrealengine", "ue4", "ue5", "cocos", "love", "libretro", "fmod"]
    private static let mediaWords = ["iptv", "plex", "jellyfin", "vlc", "tvos", "player", "stream", "music", "podcast", "kodi", "emby"]

    private static var cache: [String: String?] = [:]

    /// The group an app belongs to by itself, from its own information.
    static func auto(for app: LCAppModel) -> String? {
        let key = app.appInfo.relativeBundlePath ?? app.helixId
        if let hit = cache[key] { return hit }
        let result = detect(app)
        cache[key] = .some(result)
        return result
    }

    private static func detect(_ app: LCAppModel) -> String? {
        guard let bundle = app.appInfo.bundlePath() else { return nil }
        let url = URL(fileURLWithPath: bundle)
        let info = NSDictionary(contentsOf: url.appendingPathComponent("Info.plist")) as? [String: Any] ?? [:]
        let name = (app.helixName + " " + (app.appInfo.bundleIdentifier() ?? "") + " " + (info["CFBundleExecutable"] as? String ?? "")).lowercased()

        if emulators.contains(where: { name.contains($0) }) { return "Emulators" }

        let category = (info["LSApplicationCategoryType"] as? String ?? "").replacingOccurrences(of: "public.app-category.", with: "")
        if category.hasPrefix("games") || category.hasSuffix("-games") { return "Games" }

        let frameworks = ((try? FileManager.default.contentsOfDirectory(atPath: url.appendingPathComponent("Frameworks").path)) ?? []).map { $0.lowercased() }
        let looksLikeGame = frameworks.contains { f in gameFrameworks.contains { f.contains($0) } }
            || info["GCSupportsControllerUserInteraction"] != nil || info["GCSupportsGameMode"] != nil
            || info["GCSupportedGameControllers"] != nil
            || ((info["UIRequiredDeviceCapabilities"] as? [String]) ?? []).contains("metal") && info["UIFileSharingEnabled"] == nil && category.isEmpty
        if looksLikeGame { return "Games" }

        switch category {
        case "video", "music", "entertainment", "photography", "news", "sports": return "Media"
        case "social-networking", "lifestyle": return "Social"
        case "utilities", "productivity", "developer-tools", "navigation", "travel", "weather", "finance", "business",
             "reference", "education", "graphics-design", "health-fitness", "medical", "food-drink", "shopping": return "Tools"
        default: break
        }
        if mediaWords.contains(where: { name.contains($0) }) { return "Media" }
        return nil
    }

    private static var generation = 0
    private static var memo: (key: String, map: [String: String])?

    /// Bump when a manual collection or the setting changes.
    static func invalidate() { generation += 1; memo = nil }

    /// app key -> group. Manual collections first; automatic groups only when they would hold two or more apps.
    @MainActor static func map(for apps: [LCAppModel]) -> [String: String] {
        let key = "\(generation)|\(enabled)|" + apps.map { $0.appInfo.relativeBundlePath ?? $0.helixId }.joined(separator: ",")
        if let memo, memo.key == key { return memo.map }
        var result: [String: String] = [:]
        var autoGroups: [String: [String]] = [:]
        for app in apps {
            let id = app.appInfo.relativeBundlePath ?? app.helixId
            if let manual = HelixCollections.name(for: app) { result[id] = manual }
            else if enabled, let g = auto(for: app) { autoGroups[g, default: []].append(id) }
        }
        for (group, ids) in autoGroups where ids.count >= 2 { for id in ids { result[id] = group } }
        memo = (key, result)
        return result
    }
}
