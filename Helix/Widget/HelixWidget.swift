//
//  HelixWidget.swift
//  Helix
//
//  Home Screen and Lock Screen widgets. Small: your last game, ready to play. Medium: last
//  game plus your week. Large: recent games, the week as a chart, your streak and when
//  Helix's signing runs out. Lock Screen: last game, signing countdown, or a one-liner.
//  Tap a game to launch it through Helix (JIT included). Data comes from the snapshot Helix
//  writes to the shared app group (HelixWidgetData), coloured with your Helix theme.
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
    var days: [Double]?
    var streak: Int?
    var signedUntil: Date?
    var accent: [Double]?
    var ink: [Double]?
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

    /// The app groups this extension can open.
    static var groups: [String] { appGroups() }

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
    let days: [Double]
    let streak: Int
    let signedUntil: Date?
    let accent: Color
    let ink: Color
    let empty: Bool

    /// Whole days until Helix's signing runs out (0 or less: expired).
    var daysLeft: Int? {
        signedUntil.map { Int(ceil($0.timeIntervalSince(date) / 86400)) }
    }
}

private let defaultAccent = Color(red: 1.0, green: 0.94, blue: 0.84)
private let defaultInk = Color(red: 0.05, green: 0.045, blue: 0.04)

private func color(_ rgb: [Double]?, _ fallback: Color) -> Color {
    guard let rgb, rgb.count == 3 else { return fallback }
    return Color(red: rgb[0], green: rgb[1], blue: rgb[2])
}

struct HelixProvider: TimelineProvider {
    func placeholder(in context: Context) -> HelixEntry {
        HelixEntry(date: Date(), games: [
            .init(id: "a", name: "Your game", lastPlayed: Date().addingTimeInterval(-3600), totalSeconds: 5 * 3600, weekSeconds: 2 * 3600, icon: nil),
            .init(id: "b", name: "Another game", lastPlayed: Date().addingTimeInterval(-86400), totalSeconds: 3 * 3600, weekSeconds: 3600, icon: nil),
            .init(id: "c", name: "Third game", lastPlayed: Date().addingTimeInterval(-3 * 86400), totalSeconds: 3600, weekSeconds: 0, icon: nil),
        ], icons: [:], weekSeconds: 3 * 3600, days: [1800, 0, 3600, 2400, 0, 5400, 1200], streak: 2,
           signedUntil: Date().addingTimeInterval(5 * 86400), accent: defaultAccent, ink: defaultInk, empty: false)
    }

    func getSnapshot(in context: Context, completion: @escaping (HelixEntry) -> Void) {
        completion(entry() ?? placeholder(in: context))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<HelixEntry>) -> Void) {
        let e = entry() ?? HelixEntry(date: Date(), games: [], icons: [:], weekSeconds: 0, days: Array(repeating: 0, count: 7),
                                      streak: 0, signedUntil: nil, accent: defaultAccent, ink: defaultInk, empty: true)
        // Helix refreshes the widget whenever the library changes; the hourly refresh keeps "2h ago"
        // and the signing countdown current.
        completion(Timeline(entries: [e], policy: .after(Date().addingTimeInterval(3600))))
    }

    private func entry() -> HelixEntry? {
        guard let (snapshot, folder) = HelixWidgetStore.load() else { return nil }
        var icons: [String: UIImage] = [:]
        for g in snapshot.games.prefix(6) {
            if let name = g.icon, let image = UIImage(contentsOfFile: folder.appendingPathComponent(name).path) { icons[g.id] = image }
        }
        let days = snapshot.days.flatMap { $0.count == 7 ? $0 : nil } ?? Array(repeating: 0, count: 7)
        return HelixEntry(date: Date(), games: snapshot.games, icons: icons, weekSeconds: snapshot.weekSeconds,
                          days: days, streak: snapshot.streak ?? 0, signedUntil: snapshot.signedUntil,
                          accent: color(snapshot.accent, defaultAccent), ink: color(snapshot.ink, defaultInk),
                          empty: snapshot.games.isEmpty)
    }
}

// MARK: Helpers

private func launchURL(_ game: HelixWidgetGame) -> URL {
    var c = URLComponents()
    c.scheme = "helix"
    c.host = "livecontainer-launch"
    c.queryItems = [URLQueryItem(name: "bundle-name", value: game.id)]
    return c.url ?? URL(string: "helix://")!
}

private func duration(_ seconds: Double) -> String {
    let minutes = Int(seconds / 60)
    if minutes < 1 { return "under a minute" }
    if minutes < 60 { return "\(minutes) min" }
    let h = minutes / 60, m = minutes % 60
    return m == 0 || h >= 10 ? "\(h) h" : "\(h) h \(m) min"
}

/// "2 h", "45 min": for tight spaces.
private func short(_ seconds: Double) -> String {
    let minutes = Int(seconds / 60)
    if minutes < 60 { return "\(max(minutes, 0)) min" }
    let hours = seconds / 3600
    return hours < 10 ? String(format: "%.1f h", hours).replacingOccurrences(of: ".0 h", with: " h") : "\(Int(hours)) h"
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
    var accent: Color = defaultAccent
    var body: some View {
        Group {
            if let image {
                // Tinted and clear Home Screens draw images as a flat silhouette by default, which
                // turns a square icon into a blank tile. Desaturated keeps the artwork readable there.
                Image(uiImage: image).resizable().widgetAccentedRenderingMode(.accentedDesaturated).scaledToFill()
            }
            else { Rectangle().fill(accent.opacity(0.15)).overlay(Image(systemName: "gamecontroller.fill").foregroundStyle(accent.opacity(0.6))) }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: size * 0.2237, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: size * 0.2237, style: .continuous).strokeBorder(.white.opacity(0.12), lineWidth: 0.5))
    }
}

/// "▶ Play", in the theme's colour.
struct HelixPlayPill: View {
    let accent: Color
    let ink: Color
    var compact = false
    var body: some View {
        Label("Play", systemImage: "play.fill")
            .font(.system(size: compact ? 11 : 13, weight: .bold))
            .foregroundStyle(ink)
            .padding(.horizontal, compact ? 9 : 12).padding(.vertical, compact ? 4 : 6)
            .background(Capsule().fill(accent))
            .widgetAccentable()
    }
}

/// The last seven days as bars; today is the brightest.
struct HelixWeekChart: View {
    let days: [Double]
    let accent: Color
    var showLabels = true

    private var letters: [String] {
        let cal = Calendar.current
        let symbols = cal.veryShortStandaloneWeekdaySymbols
        let today = cal.component(.weekday, from: Date())
        return (0..<7).map { i in symbols[((today - 1 + i - 6) % 7 + 7) % 7] }
    }

    var body: some View {
        let top = max(days.max() ?? 0, 1)
        HStack(alignment: .bottom, spacing: 5) {
            ForEach(0..<7, id: \.self) { i in
                VStack(spacing: 3) {
                    GeometryReader { geo in
                        VStack {
                            Spacer(minLength: 0)
                            Capsule()
                                .fill(i == 6 ? accent : accent.opacity(days[i] > 0 ? 0.45 : 0.15))
                                .frame(height: max(4, geo.size.height * days[i] / top))
                        }
                    }
                    if showLabels {
                        Text(letters[i]).font(.system(size: 9, weight: i == 6 ? .bold : .medium))
                            .foregroundStyle(.white.opacity(i == 6 ? 0.9 : 0.45))
                    }
                }
            }
        }
        .widgetAccentable()
    }
}

/// When Helix's signing runs out. Quiet while there's time; orange in the last two days.
struct HelixSigningChip: View {
    let entry: HelixEntry
    var body: some View {
        if let days = entry.daysLeft {
            let urgent = days <= 2
            let text = days <= 0 ? "Expired. Refresh in SideStore"
                : urgent ? "Refresh in SideStore · \(days == 1 ? "1 day" : "\(days) days") left"
                : "Signed for \(days) more days"
            Label(text, systemImage: urgent ? "exclamationmark.triangle.fill" : "checkmark.seal.fill")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(urgent ? Color.orange : .white.opacity(0.5))
                .lineLimit(1)
        }
    }
}

// MARK: Home Screen

struct HelixSmallView: View {
    let entry: HelixEntry
    var body: some View {
        if let game = entry.games.first {
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .top) {
                    HelixIcon(image: entry.icons[game.id], size: 52, accent: entry.accent)
                    Spacer()
                    if let days = entry.daysLeft, days <= 2 {
                        Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 13)).foregroundStyle(.orange)
                    } else if entry.streak > 1 {
                        Label("\(entry.streak)", systemImage: "flame.fill").font(.system(size: 11, weight: .bold))
                            .foregroundStyle(entry.accent).widgetAccentable()
                    }
                }
                Spacer(minLength: 4)
                Text(game.name).font(.system(size: 15, weight: .semibold)).foregroundStyle(.white).lineLimit(1)
                Text(ago(game.lastPlayed)).font(.system(size: 11)).foregroundStyle(.white.opacity(0.6)).lineLimit(1)
                Spacer(minLength: 6)
                HelixPlayPill(accent: entry.accent, ink: entry.ink, compact: true)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .widgetURL(launchURL(game))
        } else {
            HelixEmptyView(accent: entry.accent)
        }
    }
}

struct HelixMediumView: View {
    let entry: HelixEntry
    var body: some View {
        if let game = entry.games.first {
            HStack(spacing: 14) {
                // The game you're most likely to pick up again.
                Link(destination: launchURL(game)) {
                    VStack(alignment: .leading, spacing: 0) {
                        HelixIcon(image: entry.icons[game.id], size: 56, accent: entry.accent)
                        Spacer(minLength: 4)
                        Text(game.name).font(.system(size: 14, weight: .semibold)).foregroundStyle(.white).lineLimit(1)
                        Text(ago(game.lastPlayed)).font(.system(size: 10)).foregroundStyle(.white.opacity(0.6)).lineLimit(1)
                        Spacer(minLength: 5)
                        HelixPlayPill(accent: entry.accent, ink: entry.ink, compact: true)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                }
                // Your week, and the other recent games.
                VStack(alignment: .leading, spacing: 6) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(entry.weekSeconds > 0 ? short(entry.weekSeconds) : "No play").font(.system(size: 13, weight: .bold)).foregroundStyle(.white)
                        Text("this week").font(.system(size: 10)).foregroundStyle(.white.opacity(0.5))
                        Spacer()
                        if entry.streak > 1 {
                            Label("\(entry.streak)", systemImage: "flame.fill").font(.system(size: 10, weight: .bold))
                                .foregroundStyle(entry.accent).widgetAccentable()
                        }
                    }
                    HelixWeekChart(days: entry.days, accent: entry.accent).frame(height: 44)
                    HStack(spacing: 8) {
                        ForEach(entry.games.dropFirst().prefix(4), id: \.id) { g in
                            Link(destination: launchURL(g)) { HelixIcon(image: entry.icons[g.id], size: 26, accent: entry.accent) }
                        }
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
        } else {
            HelixEmptyView(accent: entry.accent)
        }
    }
}

struct HelixLargeView: View {
    let entry: HelixEntry
    var body: some View {
        if let game = entry.games.first {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("HELIX").font(.system(size: 11, weight: .heavy)).kerning(2.5).foregroundStyle(entry.accent).widgetAccentable()
                    Spacer()
                    Link(destination: URL(string: "sidestore://")!) { HelixSigningChip(entry: entry) }
                }

                // Hero: jump back in.
                Link(destination: launchURL(game)) {
                    HStack(spacing: 12) {
                        HelixIcon(image: entry.icons[game.id], size: 72, accent: entry.accent)
                        VStack(alignment: .leading, spacing: 3) {
                            Text("Jump back in").font(.system(size: 10, weight: .semibold)).foregroundStyle(.white.opacity(0.5))
                            Text(game.name).font(.system(size: 17, weight: .bold)).foregroundStyle(.white).lineLimit(1)
                            Text(game.totalSeconds > 0 ? "\(ago(game.lastPlayed)) · \(duration(game.totalSeconds)) total" : ago(game.lastPlayed))
                                .font(.system(size: 11)).foregroundStyle(.white.opacity(0.6)).lineLimit(1)
                        }
                        Spacer(minLength: 0)
                        HelixPlayPill(accent: entry.accent, ink: entry.ink)
                    }
                }

                // Other recent games.
                HStack(alignment: .top, spacing: 8) {
                    ForEach(entry.games.dropFirst().prefix(5), id: \.id) { g in
                        Link(destination: launchURL(g)) {
                            VStack(spacing: 4) {
                                HelixIcon(image: entry.icons[g.id], size: 46, accent: entry.accent)
                                Text(g.name).font(.system(size: 9, weight: .semibold)).foregroundStyle(.white.opacity(0.8)).lineLimit(1)
                            }
                            .frame(maxWidth: .infinity)
                        }
                    }
                    ForEach(0..<max(0, 5 - (entry.games.count - 1)), id: \.self) { _ in Color.clear.frame(maxWidth: .infinity, maxHeight: 1) }
                }

                // The week.
                VStack(alignment: .leading, spacing: 6) {
                    HStack(alignment: .firstTextBaseline) {
                        Text("This week").font(.system(size: 12, weight: .semibold)).foregroundStyle(.white.opacity(0.85))
                        Spacer()
                        Text(entry.weekSeconds > 0 ? "\(duration(entry.weekSeconds)) · \(short(entry.weekSeconds / 7))/day" : "Nothing yet")
                            .font(.system(size: 11)).foregroundStyle(.white.opacity(0.55))
                        if entry.streak > 1 {
                            Label("\(entry.streak)-day streak", systemImage: "flame.fill").font(.system(size: 11, weight: .bold))
                                .foregroundStyle(entry.accent).widgetAccentable()
                        }
                    }
                    HelixWeekChart(days: entry.days, accent: entry.accent)
                }
                .frame(maxHeight: .infinity)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        } else {
            HelixEmptyView(accent: entry.accent)
        }
    }
}

struct HelixEmptyView: View {
    let accent: Color
    var body: some View {
        VStack(spacing: 6) {
            Image(systemName: "gamecontroller.fill").font(.system(size: 26)).foregroundStyle(accent)
            Text("Open Helix to see your games here").font(.system(size: 12, weight: .medium))
                .foregroundStyle(.white.opacity(0.7)).multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// MARK: Lock Screen

struct HelixRectangularView: View {
    let entry: HelixEntry
    var body: some View {
        if let game = entry.games.first {
            VStack(alignment: .leading, spacing: 1) {
                Label(game.name, systemImage: "play.fill").font(.system(size: 14, weight: .semibold)).lineLimit(1).widgetAccentable()
                Text(ago(game.lastPlayed)).font(.system(size: 12)).lineLimit(1)
                if let days = entry.daysLeft, days <= 2 {
                    Text(days <= 0 ? "Helix expired" : "Helix expires in \(days == 1 ? "1 day" : "\(days) days")").font(.system(size: 12, weight: .semibold)).lineLimit(1)
                } else {
                    Text(entry.weekSeconds > 0 ? "\(short(entry.weekSeconds)) this week" : "No play this week").font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .widgetURL(launchURL(game))
        } else {
            Label("Helix", systemImage: "gamecontroller.fill")
        }
    }
}

/// Days of signing left, as a ring. Without an expiry date: hours played this week.
struct HelixCircularView: View {
    let entry: HelixEntry
    var body: some View {
        if let days = entry.daysLeft {
            Gauge(value: Double(min(max(days, 0), 7)), in: 0...7) {
                Image(systemName: "gamecontroller.fill")
            } currentValueLabel: {
                Text("\(max(days, 0))d")
            }
            .gaugeStyle(.accessoryCircular)
            .widgetURL(URL(string: "sidestore://"))
        } else {
            Gauge(value: min(entry.weekSeconds / 3600, 20), in: 0...20) {
                Image(systemName: "gamecontroller.fill")
            } currentValueLabel: {
                Text("\(Int(entry.weekSeconds / 3600))h")
            }
            .gaugeStyle(.accessoryCircular)
        }
    }
}

struct HelixInlineView: View {
    let entry: HelixEntry
    var body: some View {
        if let days = entry.daysLeft, days <= 2 {
            Label(days <= 0 ? "Helix expired: refresh" : "Helix: refresh in \(days)d", systemImage: "exclamationmark.triangle.fill")
        } else if let game = entry.games.first {
            Label(game.name, systemImage: "play.fill").widgetURL(launchURL(game))
        } else {
            Label("Helix", systemImage: "gamecontroller.fill")
        }
    }
}

// MARK: Widget

struct HelixWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: HelixEntry
    var body: some View {
        Group {
            switch family {
            case .systemSmall: HelixSmallView(entry: entry)
            case .systemLarge, .systemExtraLarge: HelixLargeView(entry: entry)
            case .accessoryRectangular: HelixRectangularView(entry: entry)
            case .accessoryCircular: HelixCircularView(entry: entry)
            case .accessoryInline: HelixInlineView(entry: entry)
            default: HelixMediumView(entry: entry)
            }
        }
        .containerBackground(for: .widget) {
            if family == .systemSmall || family == .systemMedium || family == .systemLarge || family == .systemExtraLarge {
                ZStack {
                    LinearGradient(colors: [entry.ink.mix(with: .white, by: 0.08), entry.ink], startPoint: .top, endPoint: .bottom)
                    // A soft glow of the theme colour, like the Library's backdrop.
                    RadialGradient(colors: [entry.accent.opacity(0.22), .clear], center: .topTrailing, startRadius: 0, endRadius: 220)
                }
            } else {
                Color.clear
            }
        }
    }
}

struct HelixRecentGamesWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "HelixRecentGames", provider: HelixProvider()) { entry in
            HelixWidgetView(entry: entry)
        }
        .configurationDisplayName("Helix")
        .description("Jump back into your games, see your week and when Helix needs refreshing.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge, .accessoryRectangular, .accessoryCircular, .accessoryInline])
    }
}

@main
struct HelixWidgets: WidgetBundle {
    var body: some Widget {
        HelixRecentGamesWidget()
        HelixHubAppsWidget()
        HelixHubRefreshControl()
    }
}
