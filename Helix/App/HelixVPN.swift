//
//  HelixVPN.swift
//  Helix
//
//  Is LocalDevVPN on? Built-in JIT reaches this device's developer services through LocalDevVPN's
//  loopback (HelixDebugger.vpnAddress). Before a JIT game launches, Helix knocks on that address
//  the same way the debugger will, so a VPN that's off is caught in Helix with a clear message,
//  not after the game has started and JIT times out.
//
//  Helix can't run the VPN itself: that needs Apple's Network Extension entitlement, which free
//  developer accounts can't sign. LocalDevVPN stays a separate app.
//

import Foundation
import UIKit
import Darwin
import SwiftUI
import Observation

enum HelixVPN {
    /// The device's lockdown port, which answers through the VPN when it's on.
    private static let port: UInt16 = 62078

    /// True when this device answers through LocalDevVPN within `timeout` seconds.
    static func isReachable(timeout: TimeInterval = 1.2) async -> Bool {
#if targetEnvironment(simulator)
        return true
#else
        await Task.detached(priority: .userInitiated) { probe(timeout: timeout) }.value
#endif
    }

    /// Blocking. With WireGuard, starts Helix's loopback first; one that has only just started gets a
    /// while to answer, since WireGuard takes a few seconds to shake hands with it again.
    static func probe(timeout: TimeInterval) -> Bool {
        HelixWireGuard.ensureProxy()
        if connectOnce(timeout: timeout) { return true }
        while HelixWireGuard.justStarted {
            if connectOnce(timeout: 2) { return true }
            usleep(500_000)
        }
        return false
    }

    private static func connectOnce(timeout: TimeInterval) -> Bool {
        let fd = socket(AF_INET, SOCK_STREAM, IPPROTO_TCP)
        guard fd >= 0 else { return false }
        defer { close(fd) }
        var on: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
        _ = fcntl(fd, F_SETFL, fcntl(fd, F_GETFL, 0) | O_NONBLOCK)

        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = port.bigEndian
        guard HelixDebugger.vpnAddress.withCString({ inet_pton(AF_INET, $0, &addr.sin_addr) }) == 1 else { return false }

        let started = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
        }
        if started == 0 { return true }
        guard errno == EINPROGRESS else { return false }

        var pfd = pollfd(fd: fd, events: Int16(POLLOUT), revents: 0)
        guard poll(&pfd, 1, Int32(timeout * 1000)) == 1 else { return false }
        var err: Int32 = 0
        var len = socklen_t(MemoryLayout<Int32>.size)
        guard getsockopt(fd, SOL_SOCKET, SO_ERROR, &err, &len) == 0 else { return false }
        return err == 0
    }

    /// Opens LocalDevVPN, or its App Store page (which shows Open when it's installed).
    @MainActor static func open() {
        // WireGuard has no link to open it: its App Store page shows Open when it's installed.
        if HelixWireGuard.isEnabled { UIApplication.shared.open(HelixWireGuard.appStoreURL); return }
        UIApplication.shared.open(URL(string: "localdevvpn://")!) { opened in
            if !opened { UIApplication.shared.open(URL(string: "https://apps.apple.com/app/id6755608044")!) }
        }
    }
}

/// Shown when Play is pressed on a JIT game while LocalDevVPN is off.
struct HelixVPNAlert: ViewModifier {
    @Binding var app: HelixGame?
    let playAnyway: (HelixGame) -> Void

    func body(content: Content) -> some View {
        content.alert(HelixWireGuard.named(String(localized: "LocalDevVPN isn't connected")), isPresented: Binding(get: { app != nil }, set: { if !$0 { app = nil } })) {
            Button(HelixWireGuard.named(String(localized: "Open LocalDevVPN"))) { HelixVPN.open() }
            Button("Play anyway") { if let app { playAnyway(app) } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(HelixWireGuard.named(String(localized: "\(app?.name ?? "This game") uses JIT, and Helix turns JIT on through LocalDevVPN. Turn the VPN on, come back to Helix and press Play again.")))
        }
    }
}

/// The last known LocalDevVPN state, for Settings and the game card. nil until first checked.
@MainActor @Observable
final class HelixVPNStatus {
    static let shared = HelixVPNStatus()
    private(set) var connected: Bool?

    func refresh() async {
        guard HelixDebugger.isReady else { return }
        set(await HelixVPN.isReachable())
    }

    func set(_ value: Bool) {
        connected = value
        NSLog("[Helix] LocalDevVPN check: %@", value ? "device answered" : "no answer")
    }

    /// "Built-in · VPN on", for the JIT row in Settings.
    var settingsDetail: String {
        guard HelixDebugger.isReady else { return String(localized: "Not set up") }
        switch connected {
        case true?: return String(localized: "Built-in · VPN on")
        case false?: return String(localized: "Built-in · VPN off")
        case nil: return String(localized: "Built-in")
        }
    }
}

extension Bool {
    /// Passes a VPN check's result through, noting it in HelixVPNStatus on the way.
    @MainActor func helixRecordVPN() -> Bool {
        HelixVPNStatus.shared.set(self)
        return self
    }
}

/// A game card row for built-in JIT games: is LocalDevVPN on right now?
struct HelixVPNRow: View {
    private var status: HelixVPNStatus { .shared }

    var body: some View {
        HStack(spacing: 10) {
            Circle()
                .fill(status.connected == true ? Helix.ready : status.connected == false ? Color.orange : Color.white.opacity(0.3))
                .frame(width: 9, height: 9)
            VStack(alignment: .leading, spacing: 2) {
                Text(HelixWireGuard.vpnName).foregroundStyle(.white)
                Text(status.connected == true ? String(localized: "Connected. JIT is ready to turn on.")
                     : status.connected == false ? String(localized: "Off. Turn it on before you play.")
                     : String(localized: "Checking…"))
                    .font(.caption).foregroundStyle(.white.opacity(0.55))
            }
            Spacer()
            if status.connected == false {
                Button("Open") { HelixVPN.open() }
                    .font(.subheadline.weight(.semibold)).foregroundStyle(Helix.cream)
            }
        }
        .padding(.horizontal, 16).frame(minHeight: 52)
        .task { await status.refresh() }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
            Task { await status.refresh() }
        }
    }
}
