//
//  HelixWidget.swift
//  Helix
//
//  Home Screen widget: your recent games with play time. Small shows the last game
//  played; medium shows the latest four. Tap a game to launch it through Helix (JIT
//  included). Data comes from the snapshot Helix writes to the shared app group.
//

import WidgetKit
import SwiftUI
import UIKit

// MARK: Data

struct HelixWidgetGame: Codable, Hashable {
    var id: String
    var name: String
    var lastPlayed: Date?
    var totalSeconds: Double
    var weekSeconds: Double
    var icon: String?
}

struct HelixWidgetSnapshot: Codable {
    var updated: Date
    var games: [HelixWidgetGame]
    var weekSeconds: Double
}

enum HelixWidgetStore {
    /// The shared app group, found the way Helix finds it: from this extension's own entitlements
    /// (SideStore may give the group a different name when it signs the app).
    static var folder: URL? {
        for group in appGroups() {
            if let url = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group) {
                let folder = url.appendingPathComponent("Helix/Widget")
                if FileManager.default.fileExists(atPath: folder.appendingPathComponent("snapshot.json").path) { return folder }
            }
        }
        return nil
    }

    private static func appGroups() -> [String] {
        typealias CreateSelf = @convention(c) (CFAllocator?) -> UnsafeMutableRawPointer?
        typealias CopyValue = @convention(c) (UnsafeMutableRawPointer?, CFString, UnsafeMutablePointer<Unmanaged<CFError>?>?) -> Unmanaged<CFTypeRef>?
        guard let handle = dlopen(nil, RTLD_NOW),
              let createSym = dlsym(handle, "SecTaskCreateFromSelf"),
              let copySym = dlsym(handle, "SecTaskCopyValueForEntitlement") else { return [] }
        let create = unsafeBitCast(createSym, to: CreateSelf.self)
        let copy = unsafeBitCast(copySym, to: CopyValue.self)
        guard let task = create(nil) else { return [] }
        defer { Unmanaged<AnyObject>.fromOpaque(task).release() }
        let value = copy(task, "com.apple.security.application-groups" as CFString, nil)?.takeRetainedValue()
        return value as? [String] ?? []
    }

    static func load() -> (HelixWidgetSnapshot, URL)? {
        guard let folder, let data = try? Data(contentsOf: folder.appendingPathComponent("snapshot.json")) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let snapshot = try? decoder.decode(HelixWidgetSnapshot.self, from: data) else { return nil }
        return (snapshot, folder)
    }
}

// MARK: Timeline

struct HelixEntry: TimelineEntry {
    let date: Date
    let games: [HelixWidgetGame]
    let icons: [String: UIImage]
    let weekSeconds: Double
    let empty: Bool
}

struct HelixProvider: TimelineProvider {
    func placeholder(in context: Context) -> HelixEntry {
        HelixEntry(date: Date(), games: [
            .init(id: "a", name: "Your game", lastPlayed: Date().addingTimeInterval(-3600), totalSeconds: 5 * 3600, weekSeconds: 2 * 3600, icon: nil),
            .init(id: "b", name: "Another game", lastPlayed: Date().addingTimeInterval(-86400), totalSeconds: 3 * 3600, weekSeconds: 3600, icon: nil),
        ], icons: [:], weekSeconds: 3 * 3600, empty: false)
    }

    func getSnapshot(in context: Context, completion: @escaping (HelixEntry) -> Void) {
        completion(entry() ?? placeholder(in: context))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<HelixEntry>) -> Void) {
        let e = entry() ?? HelixEntry(date: Date(), games: [], icons: [:], weekSeconds: 0, empty: true)
        // Helix refreshes the widget whenever the library changes; the hourly refresh keeps "2h ago" current.
        completion(Timeline(entries: [e], policy: .after(Date().addingTimeInterval(3600))))
    }

    private func entry() -> HelixEntry? {
        guard let (snapshot, folder) = HelixWidgetStore.load() else { return nil }
        var icons: [String: UIImage] = [:]
        for g in snapshot.games.prefix(4) {
            if let name = g.icon, let image = UIImage(contentsOfFile: folder.appendingPathComponent(name).path) { icons[g.id] = image }
        }
        return HelixEntry(date: Date(), games: snapshot.games, icons: icons, weekSeconds: snapshot.weekSeconds, empty: snapshot.games.isEmpty)
    }
}

// MARK: Views

private let cream = Color(red: 1.0, green: 0.94, blue: 0.84)
private let ink = Color(red: 0.05, green: 0.045, blue: 0.04)

private func launchURL(_ game: HelixWidgetGame) -> URL? {
    var c = URLComponents()
    c.scheme = "helix"
    c.host = "livecontainer-launch"
    c.queryItems = [URLQueryItem(name: "bundle-name", value: game.id)]
    return c.url
}

private func duration(_ seconds: Double) -> String {
    let minutes = Int(seconds / 60)
    if minutes < 1 { return "under a minute" }
    if minutes < 60 { return "\(minutes) min" }
    let h = minutes / 60, m = minutes % 60
    return m == 0 || h >= 10 ? "\(h) h" : "\(h) h \(m) min"
}

private func ago(_ date: Date?) -> String {
    guard let date else { return "Not played yet" }
    let f = RelativeDateTimeFormatter()
    f.unitsStyle = .short
    return "Played " + f.localizedString(for: date, relativeTo: Date())
}

struct HelixIcon: View {
    let image: UIImage?
    let size: CGFloat
    var body: some View {
        Group {
            if let image {
                // Tinted and clear Home Screens draw images as a flat silhouette by default, which
                // turns a square icon into a blank tile. Desaturated keeps the artwork readable there.
                Image(uiImage: image).resizable().widgetAccentedRenderingMode(.accentedDesaturated).scaledToFill()
            }
            else { Rectangle().fill(cream.opacity(0.15)).overlay(Image(systemName: "gamecontroller.fill").foregroundStyle(cream.opacity(0.6))) }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: size * 0.2237, style: .continuous))
    }
}

struct HelixSmallView: View {
    let entry: HelixEntry
    var body: some View {
        if let game = entry.games.first {
            VStack(alignment: .leading, spacing: 0) {
                HelixIcon(image: entry.icons[game.id], size: 54)
                Spacer(minLength: 6)
                Text(game.name).font(.system(size: 15, weight: .semibold)).foregroundStyle(.white).lineLimit(1)
                Text(ago(game.lastPlayed)).font(.system(size: 11)).foregroundStyle(.white.opacity(0.6)).lineLimit(1)
                if game.totalSeconds > 0 {
                    Text("\(duration(game.totalSeconds)) total").font(.system(size: 11, weight: .medium)).foregroundStyle(cream).lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .widgetURL(launchURL(game))
        } else {
            HelixEmptyView()
        }
    }
}

struct HelixMediumView: View {
    let entry: HelixEntry
    var body: some View {
        if entry.games.isEmpty {
            HelixEmptyView()
        } else {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("HELIX").font(.system(size: 11, weight: .heavy)).kerning(2.5).foregroundStyle(cream)
                    Spacer()
                    if entry.weekSeconds > 0 {
                        Text("\(duration(entry.weekSeconds)) this week").font(.system(size: 11, weight: .medium)).foregroundStyle(.white.opacity(0.6))
                    }
                }
                HStack(alignment: .top, spacing: 10) {
                    ForEach(entry.games.prefix(4), id: \.id) { game in
                        Link(destination: launchURL(game) ?? URL(string: "helix://")!) {
                            VStack(spacing: 4) {
                                HelixIcon(image: entry.icons[game.id], size: 58)
                                Text(game.name).font(.system(size: 11, weight: .semibold)).foregroundStyle(.white).lineLimit(1)
                                Text(game.totalSeconds > 0 ? duration(game.totalSeconds) : "New")
                                    .font(.system(size: 10)).foregroundStyle(.white.opacity(0.55)).lineLimit(1)
                            }
                            .frame(maxWidth: .infinity)
                        }
                    }
                    ForEach(0..<max(0, 4 - entry.games.count), id: \.self) { _ in Color.clear.frame(maxWidth: .infinity) }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }
}

struct HelixEmptyView: View {
    var body: some View {
        VStack(spacing: 6) {
            Image(systemName: "gamecontroller.fill").font(.system(size: 26)).foregroundStyle(cream)
            Text("Open Helix to see your games here").font(.system(size: 12, weight: .medium))
                .foregroundStyle(.white.opacity(0.7)).multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct HelixWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: HelixEntry
    var body: some View {
        Group {
            switch family {
            case .systemSmall: HelixSmallView(entry: entry)
            default: HelixMediumView(entry: entry)
            }
        }
        .containerBackground(for: .widget) {
            LinearGradient(colors: [Color(red: 0.12, green: 0.1, blue: 0.09), ink], startPoint: .top, endPoint: .bottom)
        }
    }
}

struct HelixRecentGamesWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "HelixRecentGames", provider: HelixProvider()) { entry in
            HelixWidgetView(entry: entry)
        }
        .configurationDisplayName("Recent games")
        .description("Your latest games and how long you've played them. Tap one to play.")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

@main
struct HelixWidgets: WidgetBundle {
    var body: some Widget {
        HelixRecentGamesWidget()
    }
}
