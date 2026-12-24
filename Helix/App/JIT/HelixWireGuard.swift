//
//  HelixWireGuard.swift
//  Helix
//
//  WireGuard as the loopback for built-in JIT, now LocalDevVPN is off the App Store. JIT reaches this
//  device's developer services at 10.7.0.1; with WireGuard, the tunnel sends that address to 127.0.0.1:51820,
//  where em_proxy (SideStore's "emotional damage" proxy, AGPL-3.0, built into Helix) turns the packets round
//  so they come back to the device. Helix runs em_proxy itself, so nothing needs setting up in SideStore for
//  JIT. If SideStore is running its own copy (its EMI WireGuard proxy setting), that copy holds the port and
//  serves Helix too: both use the same keys.
//

import Foundation
import Darwin
import SwiftUI
import UIKit
#if !targetEnvironment(simulator)
import em_proxy
#endif

enum HelixWireGuard {
    static let key = "helix.jit.wireguard"
    static let bindAddress = "127.0.0.1:51820"
    static let appStoreURL = URL(string: "https://apps.apple.com/app/wireguard/id1441195209")!

    /// Set in the JIT helper from what the game passed it (the helper can't read Helix's settings).
    static var enabledOverride: Bool?

    /// WireGuard is the loopback instead of LocalDevVPN.
    static var isEnabled: Bool {
        get { enabledOverride ?? UserDefaults.standard.bool(forKey: key) }
        set {
            UserDefaults.standard.set(newValue, forKey: key)
            if newValue { ensureProxy() } else { stopProxy() }
        }
    }

    /// The tunnel Helix gives WireGuard. These are em_proxy's own published keys (the same as SideStore's
    /// SideStore.conf); only 10.7.0.1 goes through it, the rest of the phone's traffic doesn't.
    static let configuration = """
[Interface]
PrivateKey = AIIeeUDvk3NeAFJ9BWCQvPJize/9WZibMnGJ/0rt5k4=
Address = 10.7.0.10/24

[Peer]
PublicKey = kHDoekeYhBvfW9a9UQ+UCmpbG423eejTjcjW+DT+JF0=
AllowedIPs = 10.7.0.1/32
Endpoint = 127.0.0.1:51820
PersistentKeepalive = 25
"""

    private static let lock = NSLock()
    private static var running = false
    private static var startedAt: Date?
    private static var lastResult: Int32 = 0

    /// The address Helix.conf gives the tunnel: an interface with it means WireGuard's Helix tunnel is switched on.
    static let tunnelAddress = "10.7.0.10"

    /// WireGuard's Helix tunnel is on right now (whatever the setting says).
    static var tunnelIsUp: Bool {
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0, let first = list else { return false }
        defer { freeifaddrs(list) }
        for pointer in sequence(first: first, next: { $0.pointee.ifa_next }) {
            let entry = pointer.pointee
            guard let addr = entry.ifa_addr, addr.pointee.sa_family == sa_family_t(AF_INET) else { continue }
            let name = String(cString: entry.ifa_name)
            guard name.hasPrefix("utun") || name.hasPrefix("ipsec") else { continue }
            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            guard getnameinfo(addr, socklen_t(addr.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST) == 0 else { continue }
            if String(cString: host) == tunnelAddress { return true }
        }
        return false
    }

    /// Starts em_proxy when WireGuard is the loopback, or when WireGuard's Helix tunnel is on even though WireGuard
    /// was never picked (it's found automatically now; LocalDevVPN needs nothing). Cheap to call before every
    /// connection.
    static func ensureProxy() {
#if !targetEnvironment(simulator)
        guard isEnabled || (enabledOverride == nil && tunnelIsUp) else { return }
        // Helix itself (not the JIT helper): if a loopback already answers (the helper's, or SideStore's), leave
        // it be. A second one would take WireGuard's traffic over and make it shake hands again.
        if enabledOverride == nil, !isRunning, HelixVPN.connectOnce(timeout: 0.4) { return }
        lock.lock(); defer { lock.unlock() }
        if running { return }
        set_log_callback { level, message in
            if level >= 1, let message { HelixDebugger.log("WireGuard: \(String(cString: message))") }
            return true
        }
        let result = start_emotional_damage(bindAddress)
        if result != lastResult || result == 0 {
            switch result {
            case 0: HelixDebugger.log("WireGuard: Helix's loopback is listening on \(bindAddress) (\(enabledOverride != nil ? "JIT helper" : "Helix"), pid \(getpid())).")
            case -4: HelixDebugger.log("WireGuard: another app (SideStore, or another Helix window) already has \(bindAddress); it serves Helix too.")
            default: HelixDebugger.log("WireGuard: couldn't start the loopback (\(result)).")
            }
        }
        lastResult = result
        if result == 0 { running = true; startedAt = Date() }
        // Found by itself: remember WireGuard is the loopback, so the JIT helper and Helix's messages use it.
        if enabledOverride == nil, !UserDefaults.standard.bool(forKey: key), result == 0 || result == -4 {
            UserDefaults.standard.set(true, forKey: key)
            HelixDebugger.log("WireGuard: the Helix tunnel is on, so Helix uses WireGuard for JIT.")
        }
#endif
    }

    private static var isRunning: Bool { lock.lock(); defer { lock.unlock() }; return running }

    static func stopProxy() {
#if !targetEnvironment(simulator)
        lock.lock(); defer { lock.unlock() }
        guard running else { return }
        _ = stop_emotional_damage()
        running = false
        startedAt = nil
#endif
    }

    /// WireGuard needs a moment to shake hands with a loopback that has only just started.
    static var justStarted: Bool {
        lock.lock(); defer { lock.unlock() }
        guard let startedAt else { return false }
        return Date().timeIntervalSince(startedAt) < 12
    }

    /// Another app holds the port (SideStore): if it's suspended, nothing answers.
    static var portTaken: Bool {
        lock.lock(); defer { lock.unlock() }
        return lastResult == -4
    }

    /// "LocalDevVPN" in a message becomes "WireGuard" when that's the loopback (a name, the same in every language).
    static func named(_ text: String) -> String {
        isEnabled ? text.replacingOccurrences(of: "LocalDevVPN", with: "WireGuard") : text
    }

    /// The loopback's name.
    static var vpnName: String { isEnabled ? "WireGuard" : "LocalDevVPN" }

    private static var opener: UIDocumentInteractionController?
    private static let openerDelegate = OpenerDelegate()

    private final class OpenerDelegate: NSObject, UIDocumentInteractionControllerDelegate {
        var sent: ((String?) -> Void)?
        func documentInteractionController(_ controller: UIDocumentInteractionController, didEndSendingToApplication application: String?) {
            sent?(application)
        }
    }

    /// Hands Helix.conf straight to WireGuard ("Open in" menu, only apps that take .conf files). `sentToWireGuard`
    /// runs once the file has gone to WireGuard. Returns false if no app can open it.
    @MainActor static func openInWireGuard(sentToWireGuard: @escaping () -> Void) throws -> Bool {
        let url = try configurationFile()
        guard let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first(where: { $0.activationState == .foregroundActive })
                ?? UIApplication.shared.connectedScenes.first as? UIWindowScene,
              var top = scene.windows.first(where: \.isKeyWindow)?.rootViewController else { return false }
        while let presented = top.presentedViewController { top = presented }
        let controller = UIDocumentInteractionController(url: url)
        controller.uti = "com.wireguard.config.quick"
        controller.delegate = openerDelegate
        openerDelegate.sent = { app in
            if app?.lowercased().contains("wireguard") == true { DispatchQueue.main.async { sentToWireGuard() } }
        }
        opener = controller
        let rect = CGRect(x: top.view.bounds.midX, y: top.view.bounds.midY, width: 1, height: 1)
        return controller.presentOpenInMenu(from: rect, in: top.view, animated: true)
    }

    /// Helix.conf in a temporary folder, for the share sheet (WireGuard names the tunnel after the file).
    static func configurationFile() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("Helix.conf")
        try configuration.write(to: url, atomically: true, encoding: .utf8)
        return url
    }
}
