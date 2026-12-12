//
//  HelixDebugger.swift
//  Helix
//
//  Built-in JIT: Helix attaches the debugger itself instead of handing off to
//  StikDebug. It talks to this iPhone's developer services over the LocalDevVPN
//  loopback (10.7.0.1) with the pairing file you import, mounts the Developer
//  Disk Image when needed, and runs the same JIT scripts StikDebug uses.
//
//  The game runs in the LiveProcess helper (a separate process), and Helix's main
//  app is the debugger, because a process can't debug itself.
//
//  Ported from StikDebug (AGPL-3.0, https://github.com/StikDebug/StikDebug),
//  built on idevice (https://github.com/jkcoxson/idevice).
//

import Foundation
import JavaScriptCore
import Network
#if !targetEnvironment(simulator)
import idevice
#endif

// MARK: - Settings and pairing file

enum HelixDebugger {
    static let enabledKey = "helix.builtinJIT.enabled"
    static let vpnAddress = "10.7.0.1"

    static var directory: URL {
        FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Helix/JIT", isDirectory: true)
    }
    static var pairingFileURL: URL { pairingFileOverride ?? directory.appendingPathComponent("pairingFile.plist") }

    // Set in the helper process, which has its own container.
    static var pairingFileOverride: URL?
    static var portOverride: UInt16?
    /// The RemotePairing port that last worked, handed to the helper.
    static var lastResolvedPort: UInt16?

    /// Log shared between Helix and its helper, so failures on device can be read back.
    static var logURL: URL? { LCSharedUtils.appGroupPath()?.appendingPathComponent("Helix/JIT.log") }

    static func log(_ line: String, reset: Bool = false) {
        NSLog("[Helix JIT] %@", line)
        guard let url = logURL else { return }
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let stamp = DateFormatter.localizedString(from: Date(), dateStyle: .none, timeStyle: .medium)
        let data = Data("[\(stamp)] \(line)\n".utf8)
        if reset || !FileManager.default.fileExists(atPath: url.path) {
            try? data.write(to: url)
            return
        }
        if let size = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.size] as? Int, size > 256_000 { return }
        if let handle = try? FileHandle(forWritingTo: url) {
            handle.seekToEndOfFile()
            handle.write(data)
            try? handle.close()
        }
    }

    // MARK: Stuck JIT (the script stopped a game whose JIT can't run here)

    private static var stuckURL: URL? { LCSharedUtils.appGroupPath()?.appendingPathComponent("Helix/JIT-stuck.txt") }

    /// Written by the helper when the script stops a game stuck on JIT code iOS won't run.
    static func markStuck(_ line: String) {
        guard let url = stuckURL else { return }
        try? Data(line.utf8).write(to: url, options: .atomic)
    }

    /// Read once by Helix after the game ends: true if the last JIT session ended that way.
    static func takeStuck() -> Bool {
        guard let url = stuckURL, FileManager.default.fileExists(atPath: url.path) else { return false }
        try? FileManager.default.removeItem(at: url)
        return true
    }

    static var lastLog: String {
        guard let url = logURL, let text = try? String(contentsOf: url, encoding: .utf8) else { return "" }
        return text
    }

    /// Hands the next full-screen launch what the helper needs. Read once, by the game
    /// process at startup (see helixStartBuiltInJIT in LCBootstrap.m).
    static func setPendingLaunch(script: String?) {
        var pending: [String: Any] = ["date": Date()]
        if let data = try? Data(contentsOf: pairingFileURL) { pending["helixPairing"] = data }
        if let data = scriptData(for: script) { pending["helixScript"] = data }
        if let port = lastResolvedPort { pending["helixPort"] = Int(port) }
        if HelixWireGuard.isEnabled { pending["helixWireGuard"] = true }
        UserDefaults.standard.set(pending, forKey: "helix.jit.pending")
        log("Launching with built-in JIT (\(script.map { $0.hasPrefix("name:") ? String($0.dropFirst(5)) : "imported script" } ?? "no script")).")
    }
    static var ddiDirectory: URL { directory.appendingPathComponent("DDI", isDirectory: true) }

    static var hasPairingFile: Bool { FileManager.default.fileExists(atPath: pairingFileURL.path) }

    /// SideStore, Jitterbug and older StikJIT files are lockdown pairing records.
    static var isLockdownPairingFile: Bool {
        guard let data = try? Data(contentsOf: pairingFileURL),
              let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else { return false }
        return plist["DeviceCertificate"] != nil || plist["HostID"] != nil
    }

    static var pairingKind: String { isLockdownPairingFile ? "SideStore-style" : "RemotePairing" }

    /// On unless you turned it off; only used once a pairing file is imported.
    static var isEnabled: Bool {
        get { UserDefaults.standard.object(forKey: enabledKey) as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: enabledKey) }
    }

    /// Built-in JIT handles launches only when it's on and has a pairing file.
    static var isReady: Bool {
#if targetEnvironment(simulator)
        false
#else
        isEnabled && hasPairingFile
#endif
    }

    static func importPairingFile(from url: URL) throws {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let data = try Data(contentsOf: url)
        guard let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              !plist.isEmpty else {
            throw HelixDebuggerError(String(localized: "That file isn't a pairing file."))
        }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try data.write(to: pairingFileURL, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        var target = pairingFileURL
        try? target.setResourceValues(values)
    }

    /// Copies SideStore's pairing file out of the shared app group. Returns false when
    /// none is found (SideStore doesn't always keep one where Helix can see it).
    static func importFromSideStore() throws -> Bool {
        guard let group = LCSharedUtils.appGroupPath() else { return false }
        let app = group.appendingPathComponent("Apps/com.SideStore.SideStore/App.app")
        var candidates: [Data] = []
        if let info = NSDictionary(contentsOf: app.appendingPathComponent("Info.plist")),
           let embedded = info["ALTPairingFile"] as? String, let data = embedded.data(using: .utf8) {
            candidates.append(data)
        }
        for url in [group.appendingPathComponent("ALTPairingFile.mobiledevicepairing"),
                    app.appendingPathComponent("ALTPairingFile.mobiledevicepairing")] {
            if let data = try? Data(contentsOf: url) { candidates.append(data) }
        }
        guard let data = candidates.first(where: {
            ((try? PropertyListSerialization.propertyList(from: $0, format: nil)) as? [String: Any])?["DeviceCertificate"] != nil
        }) else { return false }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try data.write(to: pairingFileURL, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        return true
    }

    static func removePairingFile() {
        try? FileManager.default.removeItem(at: pairingFileURL)
    }

    /// The bundled script for a "name:<file>" parameter, decoded data for base64,
    /// or nil for attach only.
    static func scriptData(for param: String?) -> Data? {
        guard let param, !param.isEmpty else { return nil }
        if param.hasPrefix("name:") {
            let name = (String(param.dropFirst(5)) as NSString).deletingPathExtension
            let bundle = Bundle(for: HelixJITEngine.self)
            guard let url = bundle.url(forResource: name, withExtension: "js") ?? bundle.url(forResource: name, withExtension: "js", subdirectory: String(localized: "Scripts")) else { return nil }
            return try? Data(contentsOf: url)
        }
        return Data(base64Encoded: param)
    }

    /// True on devices with TXM, where JIT scripts are required (every iOS 27
    /// device except the 2018 iPad Pro 12.9" 3rd gen variants).
    static var hasTXM: Bool {
        var info = utsname()
        uname(&info)
        let model = withUnsafeBytes(of: &info.machine) { String(decoding: $0.prefix(while: { $0 != 0 }), as: UTF8.self) }
        return model != "iPad8,11" && model != "iPad8,12"
    }
}

struct HelixDebuggerError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = HelixWireGuard.named(message) }
    var errorDescription: String? { message }
}

// MARK: - Engine

final class HelixJITEngine: @unchecked Sendable {
    static let shared = HelixJITEngine()
    typealias Log = (String) -> Void

    private init() {}

    /// Checks the VPN, pairing file and disk image. Mounts the disk image (downloading
    /// it the first time) when it isn't mounted yet. Blocking: call off the main thread.
    func prepare(log report: @escaping Log) throws {
#if targetEnvironment(simulator)
        throw HelixDebuggerError(String(localized: "Built-in JIT only works on a real device."))
#else
        guard HelixDebugger.hasPairingFile else { throw HelixDebuggerError(String(localized: "Import your pairing file first (Settings → JIT).")) }
        let log: Log = { line in HelixDebugger.log(line); report(line) }
        HelixDebugger.log("Preparing (\(HelixDebugger.pairingKind) pairing file).", reset: true)
        log("Connecting…")
        if try isDiskImageMounted() {
            log("Developer disk image is mounted.")
            return
        }
        log("Downloading the developer disk image…")
        try downloadDiskImage(log: log)
        log("Mounting the developer disk image…")
        try withTunnel(label: "HelixDDI") { adapter, handshake in
            var assets: OpaquePointer?
            if let e = cryptex1_assets_load(HelixDebugger.ddiDirectory.path, &assets) { throw consume(e, String(localized: "Couldn't load the disk image")) }
            guard let assets else { throw HelixDebuggerError(String(localized: "Couldn't load the disk image.")) }
            defer { cryptex1_assets_free(assets) }
            if let e = cryptexd_install_ddi(adapter, handshake, assets, nil) { throw consume(e, String(localized: "Couldn't mount the disk image")) }
        }
        log("Developer disk image is mounted.")
#endif
    }

    /// Attaches to `pid`, runs the script (or attaches and detaches when there's none),
    /// and returns when the script finishes. Blocking: call on a background thread.
    func attach(pid: Int32, script: Data?, log: @escaping Log) throws {
#if targetEnvironment(simulator)
        throw HelixDebuggerError(String(localized: "Built-in JIT only works on a real device."))
#else
        try withTunnel(label: "HelixDebug") { adapter, handshake in
            var remoteServer: OpaquePointer?
            var debugProxy: OpaquePointer?
            defer {
                if let debugProxy { debug_proxy_free(debugProxy) }
                if let remoteServer { remote_server_free(remoteServer) }
            }
            if let e = remote_server_connect_rsd(adapter, handshake, &remoteServer) { throw consume(e, String(localized: "Couldn't reach the debugger service")) }
            if let e = debug_proxy_connect_rsd(adapter, handshake, &debugProxy) { throw consume(e, String(localized: "Couldn't start the debugger")) }
            guard let debugProxy else { throw HelixDebuggerError(String(localized: "Couldn't start the debugger.")) }

            debug_proxy_send_ack(debugProxy)
            debug_proxy_send_ack(debugProxy)
            _ = try? send("QStartNoAckMode", debugProxy)
            debug_proxy_set_ack_mode(debugProxy, 0)

            if let script, let source = String(data: script, encoding: .utf8) {
                let heartbeat = Heartbeat(engine: self, log: log)
                do { try heartbeat.start() } catch { log("Heartbeat didn't start: \(error.localizedDescription)") }
                defer { heartbeat.stop() }
                runScript(source, pid: pid, debugProxy: debugProxy, log: log)
                // The script usually detaches itself; then there's nothing left to interrupt.
                var interrupt: UInt8 = 0x03
                if let e = debug_proxy_send_raw(debugProxy, &interrupt, 1) { _ = consume(e, "") }
                usleep(500)
            } else {
                let reply = try send("vAttach;\(String(UInt32(bitPattern: pid), radix: 16))", debugProxy) ?? ""
                log("Attached (\(reply.prefix(24)))")
            }
            _ = try? send("D", debugProxy)
        }
#endif
    }

#if !targetEnvironment(simulator)
    // MARK: Script runtime (same functions StikDebug's scripts call)

    private func runScript(_ source: String, pid: Int32, debugProxy: OpaquePointer, log: @escaping Log) {
        guard let context = JSContext() else { return }
        let getPid: @convention(block) () -> Int = { Int(pid) }
        let sendCommand: @convention(block) (String?) -> String? = { [weak context] command in
            guard let command else { return "" }
            do {
                let reply = try self.send(command, debugProxy) ?? ""
                // W = the game exited, X = it was killed. Nothing left to debug: end the script.
                if reply.hasPrefix("W") || reply.hasPrefix("X") {
                    log("The game closed. Helper finished.")
                    if let context { context.exception = JSValue(object: "game exited", in: context) }
                }
                return reply
            } catch {
                if let context { context.exception = JSValue(object: error.localizedDescription, in: context) }
                return ""
            }
        }
        let prepareRegion: @convention(block) (UInt64, UInt64) -> String = { [weak context] start, size in
            do { try self.writeJITPages(start: start, size: size, debugProxy) ; return "OK" }
            catch {
                if let context { context.exception = JSValue(object: error.localizedDescription, in: context) }
                return ""
            }
        }
        let logFn: @convention(block) (String) -> Void = { log($0) }
        let hasTXM: @convention(block) () -> Bool = { HelixDebugger.hasTXM }
        let resumeApp: @convention(block) () -> String = { "OK" }   // the game is already in front, inside Helix
        let screenshot: @convention(block) (String?) -> String? = { _ in nil }

        context.setObject(getPid, forKeyedSubscript: "get_pid" as NSString)
        context.setObject(sendCommand, forKeyedSubscript: "send_command" as NSString)
        context.setObject(prepareRegion, forKeyedSubscript: "prepare_memory_region" as NSString)
        context.setObject(logFn, forKeyedSubscript: "log" as NSString)
        context.setObject(hasTXM, forKeyedSubscript: "hasTXM" as NSString)
        context.setObject(resumeApp, forKeyedSubscript: "resume_app" as NSString)
        context.setObject(screenshot, forKeyedSubscript: "take_screenshot" as NSString)
        context.evaluateScript(source)
        if let exception = context.exception, exception.toString() != "game exited" { log("Script error: \(exception)") }
    }

    /// Bulk "M<addr>,1:69" writes, one per 16 KB page, which make the region usable for JIT.
    /// The address is written in full: a fixed 9-digit form (as in StikDebug) drops the top
    /// digit of addresses at or above 0x1000000000, so regions that apps reserve high up
    /// (Henge and Kronos land at 0x70_0000_0000) were never prepared and faulted on execute.
    private func writeJITPages(start: UInt64, size: UInt64, _ debugProxy: OpaquePointer) throws {
        let page: UInt64 = 16_384
        let count = size == 0 ? 0 : Int((size - 1) / page + 1)
        var packets: [[UInt8]] = []
        packets.reserveCapacity(count)
        for i in 0..<count {
            let payload = Array(String(localized: "M\(String(start + UInt64(i) * page, radix: 16)),1:69").utf8)
            let sum = payload.reduce(UInt8(0)) { $0 &+ $1 }
            packets.append([36] + payload + Array(String(format: "#%02x", sum).utf8))   // $payload#cs
        }
        var failures = 0
        var firstFailure: String?
        for batch in stride(from: 0, to: count, by: 128) {
            let n = min(128, count - batch)
            let bytes = packets[batch..<(batch + n)].flatMap { $0 }
            let e = bytes.withUnsafeBufferPointer { debug_proxy_send_raw(debugProxy, $0.baseAddress, UInt($0.count)) }
            if let e { throw consume(e, String(localized: "JIT page write failed")) }
            for j in 0..<n {
                var response: UnsafeMutablePointer<CChar>?
                let e = debug_proxy_read_response(debugProxy, &response)
                let reply = response.map { String(cString: $0) } ?? ""
                if let response { idevice_string_free(response) }
                if let e { throw consume(e, String(localized: "JIT page write failed")) }
                if reply != "OK" {
                    failures += 1
                    if firstFailure == nil { firstFailure = "page \(batch + j) at 0x\(String(start + UInt64(batch + j) * page, radix: 16)): \(reply.isEmpty ? "no reply" : reply)" }
                }
            }
        }
        if failures > 0 {
            throw HelixDebuggerError(String(localized: "\(failures) of \(count) JIT pages couldn't be prepared (first: \(firstFailure ?? "?"))."))
        }
    }

    // MARK: Plumbing

    private func send(_ command: String, _ debugProxy: OpaquePointer) throws -> String? {
        guard let handle = debugserver_command_new(command, nil, 0) else { throw HelixDebuggerError(String(localized: "Couldn't build debugger command.")) }
        var response: UnsafeMutablePointer<CChar>?
        let e = debug_proxy_send_command(debugProxy, handle, &response)
        debugserver_command_free(handle)
        defer { if let response { idevice_string_free(response) } }
        if let e { throw consume(e, String(localized: "Debugger command failed")) }
        return response.map { String(cString: $0) }
    }

    fileprivate func consume(_ e: UnsafeMutablePointer<IdeviceFfiError>, _ fallback: String) -> NSError {
        let code = Int(e.pointee.code)
        let detail = e.pointee.message.map { String(cString: $0) }
        idevice_error_free(e)
        return NSError(domain: "Helix.JIT", code: code, userInfo: [NSLocalizedDescriptionKey: detail.map { "\(fallback): \($0)" } ?? fallback])
    }

    /// Opens a fresh tunnel over the VPN for one piece of work. SideStore-style
    /// (lockdown) pairing files go through CoreDeviceProxy on the lockdown port;
    /// RemotePairing files (iOS 27 on-device pairing, iloader) go through RPPairing.
    fileprivate func withTunnel<T>(label: String, _ body: (OpaquePointer, OpaquePointer) throws -> T) throws -> T {
        if HelixDebugger.isLockdownPairingFile {
            return try withLockdownTunnel(label: label, body)
        }
        var pairing: OpaquePointer?
        if let e = rp_pairing_file_read(HelixDebugger.pairingFileURL.path, &pairing) { throw consume(e, String(localized: "Couldn't read the pairing file")) }
        guard let pairing else { throw HelixDebuggerError(String(localized: "Couldn't read the pairing file.")) }
        defer { rp_pairing_file_free(pairing) }

        let port = HelixDebugger.portOverride.map { PairingPort.Result(port: $0, source: "from Helix", localNetworkDenied: false) } ?? PairingPort.resolve()
        var addr = Self.vpnSocketAddress(port: port.port)

        var adapter: OpaquePointer?
        var handshake: OpaquePointer?
        let e = label.withCString { name in
            withUnsafePointer(to: &addr) { p in
                p.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    tunnel_create_rppairing($0, socklen_t(MemoryLayout<sockaddr_in>.size), name, pairing, nil, nil, &adapter, &handshake)
                }
            }
        }
        defer {
            if let handshake { rsd_handshake_free(handshake) }
            if let adapter { adapter_free(adapter) }
        }
        if let e {
            let err = consume(e, String(localized: "Couldn't connect"))
            var hint = String(localized: "Tried \(HelixDebugger.vpnAddress):\(port.port) (\(port.source)). Is LocalDevVPN connected?")
            if port.localNetworkDenied { hint = String(localized: "Helix isn't allowed to find devices on your network. Turn on Settings → Privacy & Security → Local Network → Helix, then try again.") }
            throw HelixDebuggerError("\(err.localizedDescription)\n\n\(hint)")
        }
        guard let adapter, let handshake else { throw HelixDebuggerError(String(localized: "Couldn't connect. Is LocalDevVPN connected?")) }
        HelixDebugger.lastResolvedPort = port.port
        if HelixDebugger.portOverride == nil { UserDefaults.standard.set(Int(port.port), forKey: "helix.jit.port") }
        return try body(adapter, handshake)
    }

    /// The pre-iOS 27 route (what StikJIT used): lockdownd → CoreDeviceProxy → RSD.
    private func withLockdownTunnel<T>(label: String, _ body: (OpaquePointer, OpaquePointer) throws -> T) throws -> T {
        var pairing: OpaquePointer?
        if let e = idevice_pairing_file_read(HelixDebugger.pairingFileURL.path, &pairing) { throw consume(e, String(localized: "Couldn't read the pairing file")) }
        guard let pairing else { throw HelixDebuggerError(String(localized: "Couldn't read the pairing file.")) }

        var addr = Self.vpnSocketAddress(port: 62078)
        var provider: OpaquePointer?
        let pe = label.withCString { name in
            withUnsafePointer(to: &addr) { p in
                p.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    idevice_tcp_provider_new($0, pairing, name, &provider)   // consumes the pairing file
                }
            }
        }
        if let pe { throw HelixDebuggerError(String(localized: "\(consume(pe, "Couldn't connect").localizedDescription)\n\nIs LocalDevVPN connected?")) }
        guard let provider else { throw HelixDebuggerError(String(localized: "Couldn't connect. Is LocalDevVPN connected?")) }
        defer { idevice_provider_free(provider) }

        var proxy: OpaquePointer?
        if let e = core_device_proxy_connect(provider, &proxy) {
            let raw = consume(e, String(localized: "Couldn't open the device tunnel")).localizedDescription
            HelixDebugger.log("Device tunnel failed: \(raw). Checking each step…")
            if let cause = lockdownDiagnosis() { throw HelixDebuggerError("\(cause)\n\n(\(raw))") }
            throw HelixDebuggerError(String(localized: "\(raw)\n\nTried \(HelixDebugger.vpnAddress):62078 with a SideStore-style pairing file. The pairing file and Developer Mode both check out, so try again. If it keeps happening, turn LocalDevVPN off and on."))
        }
        guard let proxy else { throw HelixDebuggerError(String(localized: "Couldn't open the device tunnel.")) }
        var rsdPort: UInt16 = 0
        if let e = core_device_proxy_get_server_rsd_port(proxy, &rsdPort) {
            core_device_proxy_free(proxy)
            throw consume(e, String(localized: "Couldn't find the device services"))
        }
        var adapter: OpaquePointer?
        if let e = core_device_proxy_create_tcp_adapter(proxy, &adapter) { throw consume(e, String(localized: "Couldn't open the device tunnel")) }   // consumes proxy
        guard let adapter else { throw HelixDebuggerError(String(localized: "Couldn't open the device tunnel.")) }
        defer { adapter_free(adapter) }

        var stream: OpaquePointer?
        if let e = adapter_connect(adapter, rsdPort, &stream) { throw consume(e, String(localized: "Couldn't reach the device services")) }
        guard let stream else { throw HelixDebuggerError(String(localized: "Couldn't reach the device services.")) }
        var handshake: OpaquePointer?
        if let e = rsd_handshake_new(stream, &handshake) { throw consume(e, String(localized: "Device services handshake failed")) }   // consumes stream
        guard let handshake else { throw HelixDebuggerError(String(localized: "Device services handshake failed.")) }
        defer { rsd_handshake_free(handshake) }
        return try body(adapter, handshake)
    }

    /// When the tunnel fails, the phone has usually hung up without saying why (a broken pipe). This walks the same
    /// steps one at a time — reach lockdownd, open a session with the pairing file, check Developer Mode, ask for the
    /// developer service — so the message names the step the phone refused. Nil when every step passes.
    private func lockdownDiagnosis() -> String? {
        func failure(_ e: UnsafeMutablePointer<IdeviceFfiError>?) -> String? {
            guard let e else { return nil }
            let text = e.pointee.message.map { String(cString: $0) } ?? "code \(e.pointee.code)"
            idevice_error_free(e)
            return text
        }
        let path = HelixDebugger.pairingFileURL.path
        let address = "\(HelixDebugger.vpnAddress):62078"

        var pairing: OpaquePointer?
        if let why = failure(idevice_pairing_file_read(path, &pairing)) {
            HelixDebugger.log("Check: pairing file unreadable (\(why)).")
            return String(localized: "Helix couldn't read your pairing file (\(why)). Import it again under JIT → Pair again.")
        }
        guard let pairing else { return nil }

        // 1. Reach lockdownd over LocalDevVPN.
        var addr = Self.vpnSocketAddress(port: 62078)
        var provider: OpaquePointer?
        let providerError = withUnsafePointer(to: &addr) { p in
            p.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                idevice_tcp_provider_new($0, pairing, "HelixCheck", &provider)   // consumes the pairing file
            }
        }
        if let why = failure(providerError) { HelixDebugger.log("Check: provider failed (\(why))."); return nil }
        guard let provider else { return nil }
        defer { idevice_provider_free(provider) }

        var client: OpaquePointer?
        if let why = failure(lockdownd_connect(provider, &client)) {
            HelixDebugger.log("Check: lockdownd unreachable (\(why)).")
            return HelixWireGuard.named(String(localized: "Helix can't reach your phone at \(address) (\(why)). Turn LocalDevVPN off and on, make sure it says Connected, then try again."))
        }
        guard let client else { return nil }
        defer { lockdownd_client_free(client) }
        HelixDebugger.log("Check: reached lockdownd.")

        // 2. Open a session with the pairing file. This is where a stale or wrong pairing file is refused.
        var sessionPairing: OpaquePointer?
        if let why = failure(idevice_pairing_file_read(path, &sessionPairing)) { HelixDebugger.log("Check: pairing file unreadable (\(why))."); return nil }
        guard let sessionPairing else { return nil }
        defer { idevice_pairing_file_free(sessionPairing) }
        if let why = failure(lockdownd_start_session(client, sessionPairing)) {
            HelixDebugger.log("Check: session refused (\(why)).")
            return String(localized: "Your phone doesn't accept this pairing file (\(why)). Usually the phone has forgotten it (Trust was reset, or the phone was restored), the file is for another device, or the tool that made it wrote one the phone won't take (iloader's files often don't work). Make a new pairing file with idevice_pair on a computer, tap Validate, then import it here under JIT → Use a pairing file instead. If Validate fails, your computer is reusing an old pairing: reset Trust on the phone (Settings → General → Transfer or Reset → Reset → Reset Location & Privacy) and pair again, then give SideStore the new file too.")
        }
        HelixDebugger.log("Check: pairing file accepted.")

        // 3. Developer Mode. Installing apps works without it; JIT doesn't.
        var value: plist_t?
        if failure(lockdownd_get_value(client, "DeveloperModeStatus", "com.apple.security.mac.amfi", &value)) == nil, let value {
            var on: UInt8 = 1
            if plist_get_node_type(value) == PLIST_BOOLEAN { plist_get_bool_val(value, &on) }
            plist_free(value)
            HelixDebugger.log("Check: Developer Mode \(on != 0 ? "on" : "off").")
            if on == 0 {
                return String(localized: "Developer Mode is off, so your phone won't let Helix enable JIT (installing apps still works without it). Turn it on in Settings → Privacy & Security → Developer Mode, let the phone restart, then try again.")
            }
        }

        // 4. The developer service the JIT tunnel runs over.
        var port: UInt16 = 0
        var ssl = false
        if let why = failure(lockdownd_start_service(client, "com.apple.internal.devicecompute.CoreDeviceProxy", &port, &ssl)) {
            HelixDebugger.log("Check: developer service refused (\(why)).")
            return String(localized: "Your phone accepted the pairing file but refused the developer service JIT needs (\(why)). Check Developer Mode is on in Settings → Privacy & Security, restart the phone, then try again.")
        }
        HelixDebugger.log("Check: developer service available.")
        return nil
    }

    private static func vpnSocketAddress(port: UInt16) -> sockaddr_in {
        if HelixWireGuard.isEnabled {
            HelixWireGuard.ensureProxy()
            // Started just now in this process: wait for WireGuard to reach it before connecting.
            if HelixWireGuard.justStarted, !HelixVPN.probe(timeout: 1) { HelixDebugger.log("WireGuard: no answer from 10.7.0.1 yet. Is the Helix tunnel on in WireGuard?") }
        }
        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        _ = HelixDebugger.vpnAddress.withCString { inet_pton(AF_INET, $0, &addr.sin_addr) }
        addr.sin_port = port.bigEndian
        return addr
    }

    private func isDiskImageMounted() throws -> Bool {
        try withTunnel(label: "HelixDDICheck") { adapter, handshake in
            var installed: UnsafeMutablePointer<InstalledCryptexC>?
            defer { cryptexd_free_installed_cryptex(installed) }
            if let e = cryptexd_installed_ddi(adapter, handshake, &installed) {
                _ = consume(e, "")
            } else if installed != nil {
                return true
            }
            var client: OpaquePointer?
            if let e = image_mounter_connect_rsd(adapter, handshake, &client) { throw consume(e, String(localized: "Couldn't check the disk image")) }
            guard let client else { return false }
            defer { image_mounter_free(client) }
            var devices: UnsafeMutablePointer<plist_t?>?
            var count = 0
            if let e = image_mounter_copy_devices(client, &devices, &count) { throw consume(e, String(localized: "Couldn't check the disk image")) }
            if let devices {
                for i in 0..<count { plist_free(devices[i]) }
                idevice_data_free(UnsafeMutableRawPointer(devices).assumingMemoryBound(to: UInt8.self), UInt(count * MemoryLayout<plist_t?>.stride))
            }
            return count > 0
        }
    }

    private func downloadDiskImage(log: Log) throws {
        let base = "https://github.com/doronz88/DeveloperDiskImage/raw/refs/heads/main/PersonalizedImages/Xcode_iOS_DDI_Cryptex/"
        let files = ["BuildManifest.plist", "Image.dmg", "Image.dmg.trustcache", "Image.dmg.cryptex_info", "Image.dmg.root_hash"]
        try FileManager.default.createDirectory(at: HelixDebugger.ddiDirectory, withIntermediateDirectories: true)
        for name in files {
            let dest = HelixDebugger.ddiDirectory.appendingPathComponent(name)
            if FileManager.default.fileExists(atPath: dest.path) { continue }
            log("Downloading \(name)…")
            let done = DispatchSemaphore(value: 0)
            var failure: Error?
            URLSession.shared.downloadTask(with: URL(string: base + name)!) { tmp, response, error in
                defer { done.signal() }
                if let error { failure = error; return }
                guard let tmp, let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
                    failure = HelixDebuggerError(String(localized: "Download of \(name) failed.")); return
                }
                do { try FileManager.default.moveItem(at: tmp, to: dest) } catch { failure = error }
            }.resume()
            done.wait()
            if let failure { throw failure }
        }
    }
#endif
}

#if !targetEnvironment(simulator)
// MARK: - Heartbeat (keeps the debug session from timing out)

private final class Heartbeat: @unchecked Sendable {
    private let engine: HelixJITEngine
    private let log: HelixJITEngine.Log
    private let lock = NSLock()
    private var stopping = false
    private let started = DispatchSemaphore(value: 0)
    private let stopped = DispatchSemaphore(value: 0)
    private var startError: Error?

    init(engine: HelixJITEngine, log: @escaping HelixJITEngine.Log) {
        self.engine = engine
        self.log = log
    }

    func start() throws {
        Thread.detachNewThread { [self] in run() }
        started.wait()
        if let startError { throw startError }
    }

    func stop() {
        lock.lock(); stopping = true; lock.unlock()
        _ = stopped.wait(timeout: .now() + 4)
    }

    private var shouldStop: Bool { lock.lock(); defer { lock.unlock() }; return stopping }

    private func run() {
        defer { stopped.signal() }
        do {
            try engine.withTunnel(label: "HelixHeartbeat") { adapter, handshake in
                var client: OpaquePointer?
                if let e = heartbeat_connect_rsd(adapter, handshake, &client) { throw engine.consume(e, String(localized: "Heartbeat failed")) }
                guard let client else { throw HelixDebuggerError(String(localized: "Heartbeat failed.")) }
                defer { heartbeat_client_free(client) }
                started.signal()
                var interval: UInt64 = 2
                while !shouldStop {
                    var suggested: UInt64 = 0
                    if let e = heartbeat_get_marco(client, interval, &suggested) {
                        let message = engine.consume(e, String(localized: "Heartbeat")).localizedDescription
                        if message.contains("SleepyTime") { break }
                        interval = 2
                        continue
                    }
                    if shouldStop { break }
                    interval = min(max(suggested, 1), 3)
                    if let e = heartbeat_send_polo(client) { _ = engine.consume(e, "") }
                }
            }
        } catch {
            startError = error
            started.signal()
        }
    }
}
#endif

// MARK: - RemotePairing port (found over Bonjour on the loopback, else the default)

private final class PairingPort: @unchecked Sendable {
    static let fallback: UInt16 = 49152

    private let queue = DispatchQueue(label: "helix.jit.port")
    private let done = DispatchSemaphore(value: 0)
    private var browser: NWBrowser?
    private var connection: NWConnection?
    private var port: UInt16?
    private var finished = false

    struct Result { let port: UInt16; let source: String; let localNetworkDenied: Bool }
    private var denied = false

    static func resolve(timeout: TimeInterval = 4) -> Result {
        let worker = PairingPort()
        worker.queue.async { worker.browse() }
        _ = worker.done.wait(timeout: .now() + timeout)
        return worker.queue.sync {
            worker.finish()
            if let p = worker.port { return Result(port: p, source: "found", localNetworkDenied: false) }
            return Result(port: fallback, source: "default port", localNetworkDenied: worker.denied)
        }
    }

    private func browse() {
        let params = NWParameters.tcp
        params.includePeerToPeer = true
        let browser = NWBrowser(for: .bonjour(type: "_remotepairing._tcp", domain: "local."), using: params)
        self.browser = browser
        browser.browseResultsChangedHandler = { [weak self] results, _ in
            guard let self, !self.finished, self.connection == nil else { return }
            let services = results.filter { if case .service = $0.endpoint { return true }; return false }
            guard let pick = services.first(where: { $0.interfaces.contains { $0.name.hasPrefix("lo") } }) ?? services.first else { return }
            let connection = NWConnection(to: pick.endpoint, using: params)
            self.connection = connection
            connection.stateUpdateHandler = { [weak self, weak connection] state in
                guard let self, let connection, !self.finished else { return }
                switch state {
                case .ready, .waiting:
                    if case .hostPort(_, let p) = connection.currentPath?.remoteEndpoint, p.rawValue != 0 {
                        self.port = p.rawValue
                        self.finish()
                    }
                case .failed: self.finish()
                default: break
                }
            }
            connection.start(queue: self.queue)
        }
        browser.stateUpdateHandler = { [weak self] state in
            switch state {
            case .failed: self?.finish()
            case .waiting(let error):
                // Local Network permission off: NWBrowser waits with a policy-denied DNS error.
                if case .dns(let code) = error, code == -65570 { self?.denied = true; self?.finish() }
            default: break
            }
        }
        browser.start(queue: queue)
    }

    private func finish() {
        guard !finished else { return }
        finished = true
        browser?.cancel()
        connection?.cancel()
        done.signal()
    }
}

// MARK: - Helper entry point
//
// Runs inside the LiveProcess helper, which LCBootstrap starts with a custom payload
// (this framework) while the game waits. Attaches to the game and stays until the
// script finishes, then exits.

@_cdecl("helix_jit_helper_main")
public func helixJITHelperMain(_ argc: Int32, _ argv: OpaquePointer?, _ envp: OpaquePointer?, _ apple: OpaquePointer?) -> Int32 {
    let handler: AnyObject? = NSClassFromString("LiveProcessHandler")
    let info = handler?.perform(NSSelectorFromString("retrievedAppInfo"))?.takeUnretainedValue() as? [String: Any] ?? [:]
    guard let pid = (info["helixJITPid"] as? NSNumber)?.int32Value, let pairing = info["helixPairing"] as? Data else {
        HelixDebugger.log("Helper: missing launch details.")
        return 1
    }
    let pairingURL = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("pairingFile.plist")
    do { try pairing.write(to: pairingURL, options: .atomic) } catch {
        HelixDebugger.log("Helper: couldn't stage the pairing file: \(error.localizedDescription)")
        return 1
    }
    HelixDebugger.pairingFileOverride = pairingURL
    if let port = (info["helixPort"] as? NSNumber)?.uint16Value { HelixDebugger.portOverride = port }
    HelixWireGuard.enabledOverride = (info["helixWireGuard"] as? Bool) == true
    let script = info["helixScript"] as? Data

    let reattach = (info["helixReattach"] as? Bool) == true
    HelixDebugger.log(reattach ? "Helper restarted: JIT had dropped. Re-attaching to the game (pid \(pid))."
                               : String(localized: "Helper started. Attaching to the game (pid \(pid))."))
    let done = DispatchSemaphore(value: 0)
    let attached = ManagedAtomicFlag()
    let thread = Thread {
        // A replacement helper can find the device still holding the old helper's debug session
        // ("E96": already being debugged) until it notices that helper is gone. Keep trying.
        let tries = reattach ? 24 : 1
        for attempt in 1...tries {
            var announced = false
            var lost = false
            do {
                try HelixJITEngine.shared.attach(pid: pid, script: script) { line in
                    HelixDebugger.log(line)
                    if line.hasPrefix("Script error"), line.contains("Socket(") { lost = true }
                    if line.hasPrefix("HELIX-JIT-STUCK") { HelixDebugger.markStuck(line) }
                    // Only a stop reply ("T…") means attached; "E…" is a refusal.
                    if !announced, line.hasPrefix("attach_response = T") || line.hasPrefix("Attached") {
                        announced = true
                        attached.set()
                        helixPostDarwin("com.E5N97.helix.jit.attached")
                    }
                }
                if announced, lost {
                    // Not the script's choice: the connection broke (iOS froze this helper too long).
                    HelixDebugger.log("Lost the connection to the device, so the game lost JIT.")
                    helixPostDarwin("com.E5N97.helix.jit.lost")
                } else if announced {
                    HelixDebugger.log("JIT session finished.")
                    // The script detached on purpose (or the game closed): the game mustn't start another helper.
                    helixPostDarwin("com.E5N97.helix.jit.finished")
                }
            } catch {
                HelixDebugger.log("JIT failed: \(error.localizedDescription)")
            }
            if announced || attempt == tries { break }
            HelixDebugger.log("The device is still holding the old JIT session. Trying again in 5 s (\(attempt)/\(tries - 1)).")
            Thread.sleep(forTimeInterval: 5)
        }
        try? FileManager.default.removeItem(at: pairingURL)
        done.signal()
    }
    thread.stackSize = 4 << 20
    thread.qualityOfService = .userInitiated
    thread.start()

    // An extension with nothing on screen can be suspended by iOS. Ask for time to finish
    // and hold it while the game still needs the debugger.
    let finished = DispatchSemaphore(value: 0)
    ProcessInfo.processInfo.performExpiringActivity(withReason: String(localized: "Helix JIT debugger")) { expired in
        if expired {
            HelixDebugger.log("Helper: iOS is ending the helper's background time.")
            return
        }
        finished.wait()
    }

    // Leave a trail while waiting, so a suspended helper shows up in the log. While attached,
    // send the game a heartbeat: if it stops (iOS paused or ended this helper), the game
    // starts a new one.
    let started = Date()
    var lastBeat = Date()
    var tick = 0
    while done.wait(timeout: .now() + 1) == .timedOut {
        tick += 1
        if attached.isSet, tick % 2 == 0 { helixPostDarwin("com.E5N97.helix.jit.alive") }
        let elapsed = Date().timeIntervalSince(started)
        // Every 5 s for the first minute, then every minute: a gap means iOS froze the helper.
        if Date().timeIntervalSince(lastBeat) >= (elapsed < 60 ? 5 : 60) {
            lastBeat = Date()
            HelixDebugger.log(attached.isSet ? "Helper still attached (\(Int(elapsed))s)."
                                             : String(localized: "Helper waiting to attach (\(Int(elapsed))s)."))
        }
    }
    finished.signal()
    exit(0)
}

private func helixPostDarwin(_ name: String) {
    CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(), CFNotificationName(name as CFString), nil, nil, true)
}

/// A flag set once from the debugger thread and read from the helper's main loop.
private final class ManagedAtomicFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false
    func set() { lock.lock(); value = true; lock.unlock() }
    var isSet: Bool { lock.lock(); defer { lock.unlock() }; return value }
}
