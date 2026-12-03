//
//  HelixUpdates.swift
//  Helix
//
//  Update alerts: compares each installed app's version with the newest one in the app
//  sources you've added (Settings → Sources), and offers a one-tap update that keeps
//  the app's data. Uses the sources' cached copies first, then refreshes them.
//

import SwiftUI
import Combine
import HelixCore

@MainActor
final class HelixUpdates: ObservableObject {
    static let shared = HelixUpdates()

    /// The newest version each source offers, by bundle ID.
    @Published private(set) var newest: [String: AltStoreSourceAppVersion] = [:]

    private let sources = AltStoreSourcesViewModel()
    private var sink: AnyCancellable?
    private var lastRefresh = Date.distantPast

    /// Call when Helix comes to the front. Refreshes the sources at most every 6 hours.
    func check() {
        if sink == nil {
            sink = sources.$sources.receive(on: RunLoop.main).sink { [weak self] items in self?.rebuild(items) }
            sources.loadSourcesIfNeeded()   // cached copies now, then a refresh
            lastRefresh = Date()
        } else if Date().timeIntervalSince(lastRefresh) > 6 * 3600 {
            lastRefresh = Date()
            Task { await sources.refreshAllSources() }
        }
    }

    private func rebuild(_ items: [AltStoreSourcesViewModel.SourceItem]) {
        let offered = items.flatMap { $0.source?.apps ?? [] }.compactMap { app in
            app.latestVersion.map { (bundleId: app.bundleIdentifier, version: $0.version, payload: $0) }
        }
        let best = HelixSourceIndex.newest(offered).mapValues(\.payload)
        if best != newest { newest = best }
    }

    /// A newer version of this app from your sources, if there is one.
    func update(for app: HelixGame) -> AltStoreSourceAppVersion? {
        guard let id = app.engine.appInfo.bundleIdentifier()?.lowercased(), let latest = newest[id] else { return nil }
        return HelixSourceIndex.update(installed: app.version, offered: latest.version) ? latest : nil
    }

    /// "1.10" is newer than "1.9"; "1.2.0" is the same as "1.2" (Helix Core).
    static func isNewer(_ a: String, than b: String) -> Bool { HelixVersion.isNewer(a, than: b) }
}

/// A small "update available" dot for an app's icon.
struct HelixUpdateBadge: View {
    @ObservedObject var app: HelixGame
    @ObservedObject private var updates = HelixUpdates.shared
    var size: CGFloat = 26

    var body: some View {
        if updates.update(for: app) != nil {
            Image(systemName: "arrow.down.circle.fill")
                .font(.system(size: size, weight: .semibold))
                .symbolRenderingMode(.palette)
                .foregroundStyle(Helix.ink, Helix.cream)
                .shadow(color: .black.opacity(0.4), radius: 4, y: 2)
                .accessibilityLabel("Update available")
        }
    }
}

/// On an app's card: "Version 1.3 is available" with an Update button.
struct HelixUpdateBanner: View {
    @ObservedObject var app: HelixGame
    @ObservedObject private var updates = HelixUpdates.shared
    let onUpdate: (URL) -> Void

    var body: some View {
        if let latest = updates.update(for: app) {
            HStack(spacing: 12) {
                Image(systemName: "arrow.down.circle.fill").font(.system(size: 22)).foregroundStyle(Helix.cream)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Version \(latest.version) is available").font(.subheadline.weight(.semibold)).foregroundStyle(.white)
                    Text("You have \(app.version ?? "an older version"). Updating keeps your saves.")
                        .font(.caption).foregroundStyle(.white.opacity(0.6))
                }
                Spacer(minLength: 8)
                Button("Update") { onUpdate(latest.downloadURL) }
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Helix.ink)
                    .padding(.horizontal, 16).frame(height: 34)
                    .background(Helix.cream, in: Capsule())
                    .buttonStyle(HelixPressStyle())
            }
            .padding(14)
            .background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
    }
}
