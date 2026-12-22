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
import SwiftUI
import HelixCore
import CryptoKit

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
    /// Seconds played on each of the last 7 days, oldest first; the last is today.
    var days: [Double]? = nil
    /// Days in a row with some play, up to today (or yesterday, if nothing yet today).
    var streak: Int? = nil
    /// When SideStore's signing runs out and Helix stops opening.
    var signedUntil: Date? = nil
    /// The Helix theme, as red, green, blue.
    var accent: [Double]? = nil
    var ink: [Double]? = nil
}

@MainActor
enum HelixWidgetData {
    private static var lastWritten: Data?

    static var folder: URL? {
        LCSharedUtils.appGroupPath()?.appendingPathComponent("Helix/Widget")
    }

    /// Writes the snapshot and asks iOS to refresh the widget, if anything changed.
    static func publish(_ apps: [HelixGame]) {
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
        let ranked = apps.map { app -> (HelixGame, String, Date?) in
            (app, app.key, [last[app.key], app.lastLaunched].compactMap { $0 }.max())
        }.sorted { a, b in
            switch (a.2, b.2) {
            case let (x?, y?): return x > y
            case (_?, nil): return true
            case (nil, _?): return false
            default: return (a.0.installedOn ?? .distantPast) > (b.0.installedOn ?? .distantPast)
            }
        }.prefix(6)

        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var games: [HelixWidgetSnapshot.Game] = []
        var keepIcons = Set<String>()
        for (app, key, played) in ranked {
            // The file name carries a short fingerprint of the picture, so a new icon (after an update or a change of
            // icon) gets a new file, changes the snapshot and makes the widget redraw with it.
            var iconName: String?
            if let png = iconPNG(for: app) {
                let name = key.replacingOccurrences(of: "/", with: "_") + "-" + fingerprint(png) + ".png"
                let iconURL = folder.appendingPathComponent(name)
                if !FileManager.default.fileExists(atPath: iconURL.path) { try? png.write(to: iconURL, options: .atomic) }
                keepIcons.insert(name)
                iconName = name
            }
            games.append(.init(id: key, name: app.name, lastPlayed: played,
                               totalSeconds: total[key] ?? 0, weekSeconds: week[key] ?? 0, icon: iconName))
        }
        // Drop icons of games no longer shown.
        for f in (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [] where f.hasSuffix(".png") && !keepIcons.contains(f) {
            try? FileManager.default.removeItem(at: folder.appendingPathComponent(f))
        }

        let (days, streak) = HelixPlayHistory.week(sessions.map { (start: $0.start, seconds: $0.seconds) })
        let theme = HelixThemeStore.shared.current
        let snapshot = HelixWidgetSnapshot(updated: Date(), games: games, weekSeconds: week.values.reduce(0, +),
                                           days: days, streak: streak, signedUntil: HelixSigning.expiry,
                                           accent: rgb(theme.accent), ink: rgb(theme.ink))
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

    private static func rgb(_ color: Color) -> [Double] {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        UIColor(color).getRed(&r, green: &g, blue: &b, alpha: &a)
        return [r, g, b].map(Double.init)
    }

    /// The widget-size PNG of a game's icon, made again only when its picture changes.
    private static var iconCache: [String: (source: UIImage, png: Data)] = [:]
    private static func iconPNG(for app: HelixGame) -> Data? {
        let source = app.icon
        if let hit = iconCache[app.key], hit.source === source { return hit.png }
        guard let png = small(source)?.pngData() else { return nil }
        iconCache[app.key] = (source, png)
        return png
    }

    private static func fingerprint(_ data: Data) -> String {
        Insecure.MD5.hash(data: data).prefix(4).map { String(format: "%02x", $0) }.joined()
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
