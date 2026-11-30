//
//  HelixWidgetData.swift
//  Helix
//
//  Feeds the Home Screen widget. The widget can't open Helix's own storage, so Helix
//  writes a small snapshot (recent games, play time, icons) to the shared app group:
//  Helix/Widget/snapshot.json plus one icon per game. Read by HelixWidget.
//

import UIKit
import WidgetKit

struct HelixWidgetSnapshot: Codable {
    struct Game: Codable {
        var id: String          // the app's folder, used in the launch link
        var name: String
        var lastPlayed: Date?
        var totalSeconds: Double
        var weekSeconds: Double
        var icon: String?       // file name next to snapshot.json
    }
    var updated: Date
    var games: [Game]
    var weekSeconds: Double
}

@MainActor
enum HelixWidgetData {
    private static var lastWritten: Data?

    static var folder: URL? {
        LCSharedUtils.appGroupPath()?.appendingPathComponent("Helix/Widget")
    }

    /// Writes the snapshot and asks iOS to refresh the widget, if anything changed.
    static func publish(_ apps: [LCAppModel]) {
        guard let folder else { return }
        let sessions = HelixUsageStore.shared.all()
        let weekAgo = Date().addingTimeInterval(-7 * 86400)
        var total: [String: Double] = [:], week: [String: Double] = [:], last: [String: Date] = [:]
        for s in sessions {
            total[s.appKey, default: 0] += s.seconds
            if s.start > weekAgo { week[s.appKey, default: 0] += s.seconds }
            if last[s.appKey].map({ s.end > $0 }) ?? true { last[s.appKey] = s.end }
        }

        // Most recently played first; games never played go after, newest install first.
        let ranked = apps.compactMap { app -> (LCAppModel, String, Date?)? in
            guard let key = app.appInfo.relativeBundlePath else { return nil }
            return (app, key, [last[key], app.appInfo.lastLaunched].compactMap { $0 }.max())
        }.sorted { a, b in
            switch (a.2, b.2) {
            case let (x?, y?): return x > y
            case (_?, nil): return true
            case (nil, _?): return false
            default: return (a.0.appInfo.installationDate ?? .distantPast) > (b.0.appInfo.installationDate ?? .distantPast)
            }
        }.prefix(6)

        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var games: [HelixWidgetSnapshot.Game] = []
        var keepIcons = Set<String>()
        for (app, key, played) in ranked {
            let iconName = key.replacingOccurrences(of: "/", with: "_") + ".png"
            let iconURL = folder.appendingPathComponent(iconName)
            if !FileManager.default.fileExists(atPath: iconURL.path), let png = small(app.helixIcon)?.pngData() {
                try? png.write(to: iconURL, options: .atomic)
            }
            keepIcons.insert(iconName)
            games.append(.init(id: key, name: app.helixName, lastPlayed: played,
                               totalSeconds: total[key] ?? 0, weekSeconds: week[key] ?? 0, icon: iconName))
        }
        // Drop icons of games no longer shown.
        for f in (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [] where f.hasSuffix(".png") && !keepIcons.contains(f) {
            try? FileManager.default.removeItem(at: folder.appendingPathComponent(f))
        }

        let snapshot = HelixWidgetSnapshot(updated: Date(), games: games, weekSeconds: week.values.reduce(0, +))
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        // Compare without the timestamp, so an unchanged library doesn't wake the widget.
        var comparable = snapshot
        comparable.updated = .distantPast
        let check = try? encoder.encode(comparable)
        guard check != lastWritten, let data = try? encoder.encode(snapshot) else { return }
        lastWritten = check
        try? data.write(to: folder.appendingPathComponent("snapshot.json"), options: .atomic)
        WidgetCenter.shared.reloadAllTimelines()
    }

    /// Icons at widget size (the full 540 px ones are far bigger than a widget needs).
    private static func small(_ image: UIImage) -> UIImage? {
        let side: CGFloat = 180
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: format).image { _ in
            image.draw(in: CGRect(x: 0, y: 0, width: side, height: side))
        }
    }
}
