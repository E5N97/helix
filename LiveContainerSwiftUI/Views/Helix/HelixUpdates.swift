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
        var best: [String: AltStoreSourceAppVersion] = [:]
        for item in items {
            for app in item.source?.apps ?? [] {
                guard let latest = app.latestVersion else { continue }
                let id = app.bundleIdentifier.lowercased()
                if let current = best[id], !Self.isNewer(latest.version, than: current.version) { continue }
                best[id] = latest
            }
        }
        if best != newest { newest = best }
    }

    /// A newer version of this app from your sources, if there is one.
    func update(for app: LCAppModel) -> AltStoreSourceAppVersion? {
        guard let id = app.appInfo.bundleIdentifier()?.lowercased(), let latest = newest[id],
              let installed = app.appInfo.version(), !installed.isEmpty else { return nil }
        return Self.isNewer(latest.version, than: installed) ? latest : nil
    }

    /// "1.10" is newer than "1.9"; "1.2.0" is the same as "1.2".
    static func isNewer(_ a: String, than b: String) -> Bool {
        func parts(_ s: String) -> [Int] {
            var p = s.split(whereSeparator: { !$0.isNumber }).map { Int($0) ?? 0 }
            while p.last == 0 { p.removeLast() }
            return p
        }
        let x = parts(a), y = parts(b)
        for i in 0..<max(x.count, y.count) {
            let l = i < x.count ? x[i] : 0, r = i < y.count ? y[i] : 0
            if l != r { return l > r }
        }
        return false
    }
}

/// A small "update available" dot for an app's icon.
struct HelixUpdateBadge: View {
    @ObservedObject var app: LCAppModel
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
    @ObservedObject var app: LCAppModel
    @ObservedObject private var updates = HelixUpdates.shared
    let onUpdate: (URL) -> Void

    var body: some View {
        if let latest = updates.update(for: app) {
            HStack(spacing: 12) {
                Image(systemName: "arrow.down.circle.fill").font(.system(size: 22)).foregroundStyle(Helix.cream)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Version \(latest.version) is available").font(.subheadline.weight(.semibold)).foregroundStyle(.white)
                    Text("You have \(app.appInfo.version() ?? "an older version"). Updating keeps your saves.")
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
