//
//  HelixPairing.swift
//  Helix
//
//  Pair this device without a computer (iOS/iPadOS 27): Helix advertises itself as a
//  pairable host, you tap "Pair with Helix-…" in Settings → Privacy & Security →
//  Developer Mode and enter the code Helix shows. The result is a RemotePairing file
//  that built-in JIT uses.
//
//  Ported from StikDebug's on-device pairing (AGPL-3.0, github.com/StikDebug/StikDebug).
//

import AVFoundation
import Foundation
import UserNotifications
#if !targetEnvironment(simulator)
import idevice
#endif

@MainActor
final class HelixPairing: ObservableObject {
    static let shared = HelixPairing()

    enum Phase: Equatable { case idle, waiting, connected, pin(String), done, failed(String) }

    @Published private(set) var phase: Phase = .idle
    private(set) var hostname = "Helix"

    private var netService: NetService?
    private var listenerFD: Int32 = -1
    private var active = false
    private let keepAlive = SilentAudio()

    var isRunning: Bool {
        switch phase { case .waiting, .connected, .pin: true; default: false }
    }

    func start() {
#if targetEnvironment(simulator)
        phase = .failed(String(localized: "Pairing only works on a real device."))
#else
        guard !isRunning else { return }
        hostname = String(localized: "Helix-") + String((0..<4).map { _ in "abcdefghjkmnpqrstuvwxyz23456789".randomElement()! })
        phase = .waiting
        active = true
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
        keepAlive.start()   // Helix keeps running while you're in Settings
        HelixDebugger.log("Pairing: waiting as \(hostname).", reset: true)

        let name = hostname
        let context = UInt(bitPattern: Unmanaged.passUnretained(self).toOpaque())
        DispatchQueue.global(qos: .userInitiated).async {
            let result = Self.perform(name: name, context: context, listenerReady: { fd, serviceID, txt in
                DispatchQueue.main.sync {
                    guard self.active else { return false }
                    self.listenerFD = Darwin.dup(fd)
                    self.advertise(serviceID: serviceID, port: Self.port(of: fd), txt: txt)
                    return true
                }
            }, connected: {
                DispatchQueue.main.async { if self.active { self.phase = .connected } }
            })
            DispatchQueue.main.async { self.finish(result) }
        }
#endif
    }

    func cancel() {
        active = false
        stopListening()
        keepAlive.stop()
        if isRunning { phase = .idle }
    }

    func reset() { if !isRunning { phase = .idle } }

    fileprivate func showPIN(_ pin: String) {
        guard active else { return }
        phase = .pin(pin)
        let content = UNMutableNotificationContent()
        content.title = String(localized: "Helix pairing code")
        content.body = String(localized: "Enter \(pin) in Settings to finish pairing.")
        content.sound = .default
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "helix.pairing.pin", content: content, trigger: nil))
    }

    private func finish(_ result: Result<Void, HelixDebuggerError>) {
        let wasActive = active
        active = false
        stopListening()
        keepAlive.stop()
        UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: ["helix.pairing.pin"])
        guard wasActive else { return }
        switch result {
        case .success:
            HelixDebugger.isEnabled = true
            HelixDebugger.log("Pairing: done. Pairing file saved.")
            phase = .done
        case .failure(let error):
            HelixDebugger.log("Pairing failed: \(error.message)")
            phase = .failed(error.message)
        }
    }

    private func advertise(serviceID: String, port: UInt16, txt: [String: Data]) {
        let service = NetService(domain: "", type: "_remotepairing-pairable-host._tcp.", name: serviceID, port: Int32(port))
        service.setTXTRecord(NetService.data(fromTXTRecord: txt))
        service.publish()
        netService = service
    }

    private func stopListening() {
        netService?.stop()
        netService = nil
        if listenerFD >= 0 {
            Darwin.shutdown(listenerFD, SHUT_RDWR)   // wakes the blocked accept()
            Darwin.close(listenerFD)
            listenerFD = -1
        }
    }

#if !targetEnvironment(simulator)
    nonisolated private static func perform(
        name: String, context: UInt,
        listenerReady: (Int32, String, [String: Data]) -> Bool,
        connected: () -> Void
    ) -> Result<Void, HelixDebuggerError> {
        var host: OpaquePointer?
        var serviceIDPointer: UnsafeMutablePointer<CChar>?
        var txtPointer: UnsafeMutablePointer<UInt8>?
        var txtLength: UInt = 0
        var irk = [UInt8](repeating: 0, count: 16)
        let prepareError = irk.withUnsafeMutableBufferPointer { buffer in
            name.withCString { n in
                String(localized: "Mac17,7").withCString { model in
                    pairable_host_prepare(n, model, false, &host, &serviceIDPointer, &txtPointer, &txtLength, buffer.baseAddress)
                }
            }
        }
        if let prepareError { return .failure(HelixDebuggerError(message(prepareError, String(localized: "Couldn't start pairing")))) }
        guard let host, let serviceIDPointer, let txtPointer else {
            pairable_host_free(host)
            return .failure(HelixDebuggerError(String(localized: "Couldn't start pairing.")))
        }
        defer {
            pairable_host_free(host)
            idevice_string_free(serviceIDPointer)
            idevice_data_free(txtPointer, UInt(txtLength))
        }
        let serviceID = String(cString: serviceIDPointer)
        let txtData = Data(bytes: txtPointer, count: Int(txtLength))
        guard let plist = (try? PropertyListSerialization.propertyList(from: txtData, format: nil)) as? [String: Any] else {
            return .failure(HelixDebuggerError(String(localized: "Couldn't start pairing (bad service record).")))
        }
        let txt = plist.reduce(into: [String: Data]()) { out, entry in
            if let v = entry.value as? String { out[entry.key] = Data(v.utf8) }
            else if let v = entry.value as? Data { out[entry.key] = v }
            else if let v = entry.value as? NSNumber { out[entry.key] = Data(v.stringValue.utf8) }
        }

        let listener = Darwin.socket(AF_INET, SOCK_STREAM, 0)
        guard listener >= 0 else { return .failure(HelixDebuggerError(String(localized: "Couldn't open a pairing socket."))) }
        defer { Darwin.close(listener) }
        var reuse: Int32 = 1
        setsockopt(listener, SOL_SOCKET, SO_REUSEADDR, &reuse, socklen_t(MemoryLayout<Int32>.size))
        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_addr = in_addr(s_addr: INADDR_ANY)
        let bound = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.bind(listener, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
        }
        guard bound == 0, Darwin.listen(listener, 1) == 0 else { return .failure(HelixDebuggerError(String(localized: "Couldn't open a pairing socket."))) }
        guard listenerReady(listener, serviceID, txt) else { return .failure(HelixDebuggerError(String(localized: "Pairing was cancelled."))) }

        let connection = Darwin.accept(listener, nil, nil)
        guard connection >= 0 else { return .failure(HelixDebuggerError(String(localized: "Pairing was cancelled."))) }
        defer { Darwin.close(connection) }
        guard isLocal(connection) else {
            return .failure(HelixDebuggerError(String(localized: "Another device tried to pair. Pair from this device's own Settings.")))
        }
        connected()

        var peer: UnsafeMutablePointer<RpPairingPeerDeviceC>?
        var pairingFile: OpaquePointer?
        if let e = pairable_host_accept_fd(host, connection, helixPairingPINCallback, UnsafeMutableRawPointer(bitPattern: context), &peer, &pairingFile) {
            return .failure(HelixDebuggerError(message(e, String(localized: "Pairing failed"))))
        }
        defer { rppairing_peer_device_free(peer) }
        guard let pairingFile else { return .failure(HelixDebuggerError(String(localized: "Pairing finished without a pairing file."))) }
        defer { rp_pairing_file_free(pairingFile) }

        let temp = FileManager.default.temporaryDirectory.appendingPathComponent("helix-pairing-\(UUID().uuidString).plist")
        defer { try? FileManager.default.removeItem(at: temp) }
        if let e = temp.path.withCString({ rp_pairing_file_write(pairingFile, $0) }) {
            return .failure(HelixDebuggerError(message(e, String(localized: "Couldn't save the pairing file"))))
        }
        do {
            let data = try Data(contentsOf: temp)
            try FileManager.default.createDirectory(at: HelixDebugger.directory, withIntermediateDirectories: true)
            try data.write(to: HelixDebugger.pairingFileURL, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        } catch {
            return .failure(HelixDebuggerError(String(localized: "Couldn't save the pairing file: \(error.localizedDescription)")))
        }
        return .success(())
    }

    /// The connection is from this device when both ends share an address.
    nonisolated private static func isLocal(_ fd: Int32) -> Bool {
        var peer = sockaddr_in(), local = sockaddr_in()
        var pl = socklen_t(MemoryLayout<sockaddr_in>.size), ll = pl
        let a = withUnsafeMutablePointer(to: &peer) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.getpeername(fd, $0, &pl) } }
        let b = withUnsafeMutablePointer(to: &local) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.getsockname(fd, $0, &ll) } }
        return a == 0 && b == 0 && peer.sin_addr.s_addr == local.sin_addr.s_addr
    }

    nonisolated private static func message(_ e: UnsafeMutablePointer<IdeviceFfiError>, _ fallback: String) -> String {
        let detail = e.pointee.message.map { String(cString: $0) }
        idevice_error_free(e)
        return detail.map { "\(fallback): \($0)" } ?? fallback
    }
#endif

    nonisolated private static func port(of fd: Int32) -> UInt16 {
        var address = sockaddr_in()
        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        let r = withUnsafeMutablePointer(to: &address) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.getsockname(fd, $0, &length) } }
        return r == 0 ? UInt16(bigEndian: address.sin_port) : 0
    }
}

#if !targetEnvironment(simulator)
private let helixPairingPINCallback: PairableHostPinCb = { pin, context in
    guard let pin, let context else { return }
    let pairing = Unmanaged<HelixPairing>.fromOpaque(context).takeUnretainedValue()
    let value = String(cString: pin)
    DispatchQueue.main.async { pairing.showPIN(value) }
}
#endif

/// Plays silence so Helix keeps running in the background while you enter the code in Settings.
private final class SilentAudio {
    private var engine: AVAudioEngine?

    func start() {
        guard engine == nil else { return }
        let engine = AVAudioEngine()
        let player = AVAudioPlayerNode()
        do {
            try AVAudioSession.sharedInstance().setCategory(.playback, options: .mixWithOthers)
            try AVAudioSession.sharedInstance().setActive(true)
            engine.attach(player)
            let format = engine.mainMixerNode.outputFormat(forBus: 0)
            engine.connect(player, to: engine.mainMixerNode, format: format)
            if let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(format.sampleRate)) {
                buffer.frameLength = buffer.frameCapacity
                player.scheduleBuffer(buffer, at: nil, options: .loops)
            }
            try engine.start()
            player.play()
            self.engine = engine
        } catch {
            HelixDebugger.log("Pairing: background audio didn't start (\(error.localizedDescription)). Keep Helix open in Split View if pairing stops.")
        }
    }

    func stop() {
        engine?.stop()
        engine = nil
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }
}
