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

    private static func probe(timeout: TimeInterval) -> Bool {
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
        UIApplication.shared.open(URL(string: "localdevvpn://")!) { opened in
            if !opened { UIApplication.shared.open(URL(string: "https://apps.apple.com/app/id6755608044")!) }
        }
    }
}

/// Shown when Play is pressed on a JIT game while LocalDevVPN is off.
struct HelixVPNAlert: ViewModifier {
    @Binding var app: LCAppModel?
    let playAnyway: (LCAppModel) -> Void

    func body(content: Content) -> some View {
        content.alert("LocalDevVPN isn't connected", isPresented: Binding(get: { app != nil }, set: { if !$0 { app = nil } })) {
            Button("Open LocalDevVPN") { HelixVPN.open() }
            Button("Play anyway") { if let app { playAnyway(app) } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("\(app?.helixName ?? "This game") uses JIT, and Helix turns JIT on through LocalDevVPN. Turn the VPN on, come back to Helix and press Play again.")
        }
    }
}
