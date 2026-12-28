//
//  HelixHub.swift
//  HelixHub
//
//  HelixHub is SideStore running inside Helix, with Helix's look and the fiddly parts done for the user.
//  Everything HelixHub adds lives in this folder; the few one-line hooks it needs in SideStore's own files are
//  listed in HELIXHUB.md at the root of the repository, so SideStore updates can be pulled in with few clashes.
//

import Foundation

enum HelixHub {
    /// HelixHub is only ever built into Helix, so its behaviour is always on. Kept as a switch so a hook can be
    /// turned off while testing against plain SideStore behaviour.
    static let isEnabled = true

    /// Links HelixHub answers itself: helix://hub/refresh (Helix's widget and Lock Screen control) and the
    /// sidestore://helixhub-refresh Helix passes on when it opens HelixHub for one. True when handled.
    @MainActor
    static func handle(_ url: URL) -> Bool {
        let host = url.host?.lowercased() ?? ""
        let action: String
        if url.scheme?.lowercased() == "helix", host == "hub" {
            action = url.path.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        } else if host.hasPrefix("helixhub-") {
            action = String(host.dropFirst("helixhub-".count))
        } else {
            return false
        }
        HelixHubLog.note("Opened with \(url.absoluteString)")
        if action == "refresh" {
            // Give the interface a moment to come up when this link is what opened HelixHub.
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 700_000_000)
                HelixHubModel.shared.refreshAll()
            }
        }
        return true
    }

    /// Settings HelixHub manages for the user. Applied once at launch, before anything signs in or refreshes.
    static func applyManagedDefaults() {
        let defaults = UserDefaults.standard
        // HelixHub picks the anisette server itself and stays on one that works: SideStore's own rotation would
        // hop servers mid-sign-in, which is why people are told to turn it off by hand.
        defaults.disableAnisetteRotation = true
        // HelixHub's home screen walks the user through setup, so SideStore's onboarding and its pairing prompt
        // aren't shown. A pairing file Helix already has is picked up here, before SideStore's boot reads it.
        defaults.hasCompletedOnboarding = true
        HelixHubPairing.adoptFromHelixIfNeeded()
        // WireGuard or LocalDevVPN, whichever is on: SideStore's connection settings are set for both.
        HelixHubLoopback.configureConnection()
        HelixHubHost.markOpen()
        if defaults.object(forKey: Keys.firstLaunchDone) == nil {
            defaults.set(true, forKey: Keys.firstLaunchDone)
            // Start on HelixHub's preferred server. On-device anisette stays available as an automatic fallback.
            defaults.useOnDeviceAnisette = false
            defaults.menuAnisetteURL = HelixHubAnisette.preferredServers[0]
        }
        Task.detached(priority: .utility) {
            await HelixHubClientInfo.refreshIfNeeded()
        }
        Task.detached(priority: .userInitiated) {
            // Listening before SideStore's boot first reaches for the device, so a WireGuard tunnel just works.
            if HelixHubLoopback.activeTunnel == .wireGuard || HelixHubHost.helixDefaults?.bool(forKey: "helix.jit.wireguard") == true {
                await HelixHubLoopback.ensureProxy()
            }
        }
    }

    enum Keys {
        static let firstLaunchDone = "helixhub.firstLaunchDone"
    }
}

/// A short record of what HelixHub did on its own (server switches, resets), for "Copy details" when something
/// still goes wrong. Never holds an Apple ID, password, token or anisette value.
actor HelixHubLog {
    static let shared = HelixHubLog()
    private var lines: [String] = []
    private let formatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss"
        return f
    }()

    func add(_ line: String) {
        let stamped = "\(formatter.string(from: Date())) \(line)"
        lines.append(stamped)
        if lines.count > 200 { lines.removeFirst(lines.count - 200) }
        debugLog("[HelixHub] \(line)")
    }

    func text() -> String { lines.joined(separator: "\n") }

    nonisolated static func note(_ line: String) {
        Task { await HelixHubLog.shared.add(line) }
    }
}
