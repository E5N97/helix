//
//  HelixHubWidgetFeed.swift
//  HelixHub
//
//  Feeds Helix's "HelixHub apps" widget (Home Screen and Lock Screen): the apps HelixHub keeps signed and when
//  each runs out, written to the app group Helix shares with its widget (Helix/Widget/hub.json). The widget's
//  refresh button opens helix://hub/refresh, which HelixHub.handle(url) turns into "Refresh all".
//  Also the expiry reminder notification.
//

import Foundation
import WidgetKit
import UserNotifications

enum HelixHubWidgetFeed {
    struct Feed: Codable, Equatable {
        struct App: Codable, Equatable {
            var id: String
            var name: String
            var expires: Date
            var isHelix: Bool
        }
        var updated: Date
        var apps: [App]
    }

    private static var lastWritten: [Feed.App]?

    static var file: URL? {
        guard let group = Bundle.main.altstoreAppGroup,
              let container = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group) else { return nil }
        return container.appendingPathComponent("Helix/Widget/hub.json")
    }

    @MainActor
    static func publish(_ rows: [HelixHubModel.AppRow]) {
        let apps = rows.map { Feed.App(id: $0.id, name: $0.name, expires: $0.expiration, isHelix: $0.isHelix) }
        guard apps != lastWritten, let file else { return }
        lastWritten = apps
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(Feed(updated: Date(), apps: apps)) else { return }
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: file, options: .atomic)
        WidgetCenter.shared.reloadTimelines(ofKind: "HelixHubApps")
        WidgetCenter.shared.reloadTimelines(ofKind: "HelixRecentGames")
    }
}

/// "Remind me before apps expire": one notification, the day before the first app runs out.
enum HelixHubReminders {
    private static let id = "helixhub.expiry"

    @MainActor
    static func update(enabled: Bool, apps: [HelixHubModel.AppRow], askIfNeeded: Bool) {
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: [id])
        guard enabled, let first = apps.min(by: { $0.expiration < $1.expiration }) else { return }
        let when = first.expiration.addingTimeInterval(-86_400)
        guard when.timeIntervalSinceNow > 60 else { return }
        let schedule = {
            let content = UNMutableNotificationContent()
            content.title = String(localized: "Refresh your apps")
            content.body = apps.filter({ $0.expiration < first.expiration.addingTimeInterval(3600) }).count > 1
                ? String(localized: "\(first.name) and others run out tomorrow. Open HelixHub with the VPN on to refresh.")
                : String(localized: "\(first.name) runs out tomorrow. Open HelixHub with the VPN on to refresh.")
            content.sound = .default
            let components = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: when)
            let request = UNNotificationRequest(identifier: id, content: content,
                                                trigger: UNCalendarNotificationTrigger(dateMatching: components, repeats: false))
            center.add(request)
        }
        if askIfNeeded {
            center.requestAuthorization(options: [.alert, .sound]) { granted, _ in if granted { schedule() } }
        } else {
            schedule()
        }
    }
}
