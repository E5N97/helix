//
//  HelixHubLoopback.swift
//  HelixHub
//
//  The on-device VPN that lets HelixHub talk to this iPhone's own developer services at 10.7.0.1, which signing
//  needs (registering the device, installing). Two kinds work, with nothing to set up in HelixHub:
//  - WireGuard with the Helix tunnel (the same Helix.conf as Helix's built-in JIT): the tunnel sends 10.7.0.1 to
//    127.0.0.1:51820, where em_proxy turns the packets round. HelixHub starts em_proxy itself; if Helix's own
//    copy already holds the port, that one serves HelixHub too (same keys).
//  - LocalDevVPN: answers at 10.7.0.1 by itself.
//  SideStore's own settings for this (EMI proxy, Local VPN, device IP override) are set here once, so the user
//  never sees them.
//

import Foundation
import Darwin
import Minimuxer

enum HelixHubLoopback {
    static let deviceAddress = "10.7.0.1"
    static let lockdownPort: UInt16 = 62078
    /// The address Helix.conf (and SideStore.conf) gives the WireGuard tunnel.
    static let wireGuardTunnelAddress = "10.7.0.10"

    enum Kind: Equatable {
        case wireGuard, localDevVPN

        var name: String {
            switch self {
            case .wireGuard: "WireGuard"
            case .localDevVPN: "LocalDevVPN"
            }
        }
    }

    /// SideStore's connection settings, set the way both kinds need them. Run at launch.
    static func configureConnection() {
        let defaults = UserDefaults.standard
        defaults.useLocalVPN = true
        if (defaults.tunnelOverridePeerIp ?? "").isEmpty { defaults.tunnelOverridePeerIp = deviceAddress }
        // HelixHub starts em_proxy itself, once per launch. SideStore's start throws when em_proxy is already
        // listening, which would stop its connection there, so its own switch stays off.
        defaults.enableEMPforWireguard = false
    }

    // MARK: - em_proxy

    private actor Proxy {
        var started = false
        func ensure() async {
            guard !started else { return }
            do {
                try await startEMProxy()
                started = true
                HelixHubLog.note("Loopback: em_proxy listening for WireGuard")
            } catch let error as EMProxyError {
                if case .socketBindFailed = error {
                    // Helix's em_proxy (or an earlier start) already listens; it answers for HelixHub too.
                    started = true
                    HelixHubLog.note("Loopback: em_proxy already running (Helix's)")
                } else {
                    HelixHubLog.note("Loopback: em_proxy didn't start: \(error.localizedDescription)")
                }
            } catch {
                HelixHubLog.note("Loopback: em_proxy didn't start: \(error.localizedDescription)")
            }
        }
    }
    private static let proxy = Proxy()

    /// Starts em_proxy if it isn't running. Cheap to call often.
    static func ensureProxy() async { await proxy.ensure() }

    // MARK: - Checking

    /// The VPN that's up right now, if any: WireGuard when an interface has the Helix tunnel's address, otherwise
    /// LocalDevVPN when something else holds a 10.7.0.x address.
    static var activeTunnel: Kind? {
        let addresses = tunnelAddresses()
        if addresses.contains(wireGuardTunnelAddress) { return .wireGuard }
        return addresses.isEmpty ? nil : .localDevVPN
    }

    /// True when this iPhone answers at 10.7.0.1. With a WireGuard tunnel up, starts em_proxy first and gives
    /// WireGuard a few seconds to shake hands with it. Returns quickly when no VPN is on at all.
    static func check(wait: TimeInterval = 8) async -> Bool {
#if targetEnvironment(simulator)
        return true
#else
        if activeTunnel == .wireGuard { await ensureProxy() }
        if await connect(timeout: 0.8) { return connected() }
        guard activeTunnel != nil else { return false }
        await ensureProxy()
        let deadline = Date().addingTimeInterval(wait)
        while Date() < deadline {
            if await connect(timeout: 1.5) { return connected() }
            try? await Task.sleep(nanoseconds: 400_000_000)
        }
        return false
#endif
    }

    private static func connected() -> Bool {
        if activeTunnel == .wireGuard { HelixHubHost.noteWireGuardInUse() }
        return true
    }

    /// Is this error SideStore (or minimuxer) saying it couldn't reach the device through the VPN?
    static func isConnectionError(_ error: Error) -> Bool {
        // iOS answered (and refused the profile), so the connection is fine: restarting it only makes things worse.
        if HelixHubFailure.isProfileRefused(error) { return false }
        for candidate in HelixHubFailure.chain(of: error) {
            if let muxer = candidate as? MinimuxerError {
                switch muxer {
                case .noDevice, .noConnection, .notReachable, .noVPN, .invalidVPN, .muxerNotListening: return true
                default: continue
                }
            }
            if let operation = candidate as? OperationError {
                switch operation {
                case .noVPN, .invalidVPN, .noDevice, .notReachable, .noConnection: return true
                default: continue
                }
            }
        }
        // Every Minimuxer error's domain says "Minimuxer.MinimuxerError", so only the words after it count.
        let text = HelixHubFailure.describe(error).replacingOccurrences(of: "Minimuxer.MinimuxerError", with: "")
        return ["VPN", "utun", "tunnel peer", "DeviceEndpoint", "LocalDevVPN", "minimuxer"].contains { text.localizedCaseInsensitiveContains($0) }
    }

    // MARK: - Low level

    private static func connect(timeout: TimeInterval) async -> Bool {
        await Task.detached(priority: .userInitiated) { connectOnce(timeout: timeout) }.value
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
        addr.sin_port = lockdownPort.bigEndian
        guard deviceAddress.withCString({ inet_pton(AF_INET, $0, &addr.sin_addr) }) == 1 else { return false }
        let started = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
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

    /// IPv4 addresses in 10.7.0.0/24 on VPN interfaces.
    private static func tunnelAddresses() -> Set<String> {
        var result = Set<String>()
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0, let first = list else { return result }
        defer { freeifaddrs(list) }
        for pointer in sequence(first: first, next: { $0.pointee.ifa_next }) {
            let entry = pointer.pointee
            guard let addr = entry.ifa_addr, addr.pointee.sa_family == sa_family_t(AF_INET),
                  (entry.ifa_flags & UInt32(IFF_UP)) != 0 else { continue }
            let name = String(cString: entry.ifa_name)
            guard name.hasPrefix("utun") || name.hasPrefix("ipsec") else { continue }
            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            guard getnameinfo(addr, socklen_t(addr.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST) == 0 else { continue }
            let ip = String(cString: host)
            if ip.hasPrefix("10.7.0.") { result.insert(ip) }
        }
        return result
    }
}
