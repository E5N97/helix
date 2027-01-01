//
//  HelixHubAppsWidget.swift
//  Helix
//
//  The HelixHub apps widget, for the Lock Screen and Home Screen: how many days each signed app has left, and a
//  refresh button. Plus a Lock Screen / Control Center control that refreshes with one tap. Both open
//  helix://hub/refresh: Helix opens HelixHub, which refreshes everything (with the VPN on). Data comes from
//  HelixHub (HelixHubWidgetFeed writes Helix/Widget/hub.json to the shared app group).
//

import WidgetKit
import SwiftUI
import AppIntents

struct HelixHubFeed: Codable {
    struct App: Codable, Hashable {
        var id: String
        var name: String
        var expires: Date
        var isHelix: Bool
    }
    var updated: Date
    var apps: [App]

    static func load() -> HelixHubFeed? {
        for group in HelixWidgetStore.groups {
            guard let url = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group)?
                .appendingPathComponent("Helix/Widget/hub.json"),
                  let data = try? Data(contentsOf: url) else { continue }
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            if let feed = try? decoder.decode(HelixHubFeed.self, from: data) { return feed }
        }
        return nil
    }
}

private let refreshURL = URL(string: "helix://hub/refresh")!

struct HelixHubEntry: TimelineEntry {
    let date: Date
    let apps: [HelixHubFeed.App]     // soonest to run out first
    let accent: Color
    let empty: Bool

    func daysLeft(_ app: HelixHubFeed.App) -> Int { max(0, Int(ceil(app.expires.timeIntervalSince(date) / 86_400))) }
    var soonest: HelixHubFeed.App? { apps.first }
}

struct HelixHubProvider: TimelineProvider {
    func placeholder(in context: Context) -> HelixHubEntry {
        HelixHubEntry(date: Date(), apps: [
            .init(id: "a", name: "Helix", expires: Date().addingTimeInterval(5 * 86_400), isHelix: true),
            .init(id: "b", name: "Delta", expires: Date().addingTimeInterval(6 * 86_400), isHelix: false),
        ], accent: Color(red: 1.0, green: 0.94, blue: 0.84), empty: false)
    }

    func getSnapshot(in context: Context, completion: @escaping (HelixHubEntry) -> Void) {
        completion(entry(at: Date()) ?? placeholder(in: context))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<HelixHubEntry>) -> Void) {
        let now = Date()
        guard let first = entry(at: now) else {
            completion(Timeline(entries: [HelixHubEntry(date: now, apps: [], accent: .white, empty: true)], policy: .after(now.addingTimeInterval(3600))))
            return
        }
        // One entry an hour for the next day, so the countdown ticks over on time without HelixHub opening.
        let entries = [first] + (1...24).compactMap { entry(at: now.addingTimeInterval(Double($0) * 3600)) }
        completion(Timeline(entries: entries, policy: .atEnd))
    }

    private func entry(at date: Date) -> HelixHubEntry? {
        guard let feed = HelixHubFeed.load() else { return nil }
        let accent = HelixWidgetStore.load().flatMap { $0.0.accent }.map { Color(red: $0[0], green: $0[1], blue: $0[2]) }
            ?? Color(red: 1.0, green: 0.94, blue: 0.84)
        return HelixHubEntry(date: date, apps: feed.apps.sorted { $0.expires < $1.expires }, accent: accent, empty: feed.apps.isEmpty)
    }
}

// MARK: Views

struct HelixHubAppsWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: HelixHubEntry

    var body: some View {
        Group {
            switch family {
            case .accessoryCircular: circular
            case .accessoryRectangular: rectangular
            case .accessoryInline: inline
            default: home
            }
        }
        .widgetURL(refreshURL)
        .containerBackground(for: .widget) {
            if family == .systemSmall || family == .systemMedium {
                LinearGradient(colors: [Color(white: 0.11), Color(white: 0.04)], startPoint: .top, endPoint: .bottom)
                    .overlay(RadialGradient(colors: [entry.accent.opacity(0.22), .clear], center: .topTrailing, startRadius: 0, endRadius: 200))
            } else {
                Color.clear
            }
        }
    }

    /// The app that runs out first, as a ring of days.
    private var circular: some View {
        Gauge(value: Double(min(entry.soonest.map(entry.daysLeft) ?? 0, 7)), in: 0...7) {
            Image(systemName: "arrow.clockwise")
        } currentValueLabel: {
            Text(entry.soonest.map { "\(entry.daysLeft($0))d" } ?? "–")
        }
        .gaugeStyle(.accessoryCircular)
        .widgetAccentable()
    }

    private var rectangular: some View {
        VStack(alignment: .leading, spacing: 1) {
            HStack(spacing: 4) {
                Image(systemName: "arrow.clockwise.circle.fill")
                Text(entry.empty ? "HelixHub" : "Tap to refresh").lineLimit(1)
            }
            .font(.system(size: 13, weight: .semibold))
            .widgetAccentable()
            if entry.empty {
                Text("Open HelixHub to see your apps here").font(.system(size: 12)).lineLimit(2)
            } else {
                ForEach(entry.apps.prefix(3), id: \.self) { app in
                    HStack {
                        Text(app.name).lineLimit(1)
                        Spacer(minLength: 4)
                        Text(daysText(app)).monospacedDigit()
                    }
                    .font(.system(size: 12, weight: entry.daysLeft(app) <= 2 ? .bold : .regular))
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var inline: some View {
        Label(entry.soonest.map { "\($0.name) \(daysText($0)) · refresh" } ?? "HelixHub", systemImage: "arrow.clockwise")
    }

    private var home: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("HELIXHUB").font(.system(size: 11, weight: .heavy)).tracking(2).foregroundStyle(entry.accent)
                Spacer()
            }
            if entry.empty {
                Spacer()
                Text("Open HelixHub to see your apps here").font(.system(size: 13, weight: .medium)).foregroundStyle(.white.opacity(0.7))
                Spacer()
            } else {
                ForEach(entry.apps.prefix(family == .systemSmall ? 3 : 4), id: \.self) { app in
                    HStack(spacing: 6) {
                        Text(app.name).font(.system(size: 13, weight: .semibold)).foregroundStyle(.white).lineLimit(1)
                        Spacer(minLength: 4)
                        Text(daysText(app)).font(.system(size: 13, weight: .bold)).monospacedDigit()
                            .foregroundStyle(color(app))
                    }
                }
                Spacer(minLength: 0)
            }
            // Runs the same refresh as the "Refresh HelixHub Apps" Shortcuts action and the Lock Screen control. A
            // Link, not Button(intent: OpenURLIntent): a widget button doesn't open a helix:// link, so it did nothing.
            Link(destination: refreshURL) {
                Label("Refresh", systemImage: "arrow.clockwise")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(Color.black)
                    .frame(maxWidth: .infinity, minHeight: 30)
                    .background(Capsule().fill(entry.accent))
            }
        }
    }

    private func daysText(_ app: HelixHubFeed.App) -> String {
        if app.expires <= entry.date { return "expired" }
        let days = entry.daysLeft(app)
        if days <= 1 {
            let hours = max(1, Int(ceil(app.expires.timeIntervalSince(entry.date) / 3600)))
            return "\(hours)h"
        }
        return "\(days)d"
    }

    private func color(_ app: HelixHubFeed.App) -> Color {
        let days = entry.daysLeft(app)
        if app.expires <= entry.date { return Color(red: 1, green: 0.42, blue: 0.42) }
        return days <= 2 ? Color(red: 1, green: 0.72, blue: 0.3) : .white.opacity(0.75)
    }
}

struct HelixHubAppsWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "HelixHubApps", provider: HelixHubProvider()) { entry in
            HelixHubAppsWidgetView(entry: entry)
        }
        .configurationDisplayName("HelixHub apps")
        .description("Days left on each app HelixHub keeps signed. Tap to open HelixHub and refresh them all (with the VPN on).")
        .supportedFamilies([.accessoryCircular, .accessoryRectangular, .accessoryInline, .systemSmall, .systemMedium])
    }
}

// MARK: Lock Screen / Control Center control

struct HelixHubRefreshControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "HelixHubRefresh") {
            ControlWidgetButton(action: OpenURLIntent(refreshURL)) {
                Label("Refresh apps", systemImage: "arrow.clockwise")
            }
        }
        .displayName("Refresh HelixHub apps")
        .description("Opens HelixHub and refreshes every app it keeps signed.")
    }
}
