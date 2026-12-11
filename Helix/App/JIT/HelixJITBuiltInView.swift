//
//  HelixJITBuiltInView.swift
//  Helix
//
//  Settings for built-in JIT, and the card shown while it attaches.
//

import SwiftUI
import UniformTypeIdentifiers

/// Gets built-in JIT ready before a full-screen launch. Helix then restarts into the
/// game, and its helper attaches as the debugger (see helixStartBuiltInJIT).
@MainActor
final class HelixBuiltInJIT: ObservableObject {
    static let shared = HelixBuiltInJIT()

    enum Phase: Equatable { case preparing, failed(String) }

    @Published private(set) var appName: String?
    @Published private(set) var phase: Phase = .preparing
    @Published private(set) var status = ""
    private var dismissal: CheckedContinuation<Void, Never>?

    var isVisible: Bool { appName != nil }

    /// Connects and mounts the disk image. Returns false (after showing why) if it can't.
    func prepare(appName: String) async -> Bool {
        self.appName = appName
        phase = .preparing
        status = String(localized: "Connecting…")
        do {
            try await Task.detached(priority: .userInitiated) {
                try HelixJITEngine.shared.prepare { line in Task { @MainActor in HelixBuiltInJIT.shared.status = line } }
            }.value
            status = String(localized: "Starting \(appName)…")
            // Helix restarts into the game; if that doesn't happen, don't leave the card up.
            Task { try? await Task.sleep(for: .seconds(6)); close() }
            return true
        } catch {
            await fail(error.localizedDescription)
            return false
        }
    }

    func close() {
        if case .failed = phase { return }
        appName = nil
    }

    func dismissFailure() {
        appName = nil
        dismissal?.resume()
        dismissal = nil
    }

    private func fail(_ message: String) async {
        if appName == nil { appName = "JIT" }
        phase = .failed(message)
        await withCheckedContinuation { dismissal = $0 }
    }
}

struct HelixBuiltInJITCard: View {
    @ObservedObject var jit = HelixBuiltInJIT.shared

    var body: some View {
        if let name = jit.appName {
            ZStack {
                Color.black.opacity(0.6).ignoresSafeArea()
                VStack(spacing: 14) {
                    if case .failed(let message) = jit.phase {
                        Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 28)).foregroundStyle(.orange)
                        Text("JIT couldn't start").font(.system(size: 18, weight: .bold)).foregroundStyle(.white)
                        Text(message).font(.footnote).foregroundStyle(.white.opacity(0.7)).multilineTextAlignment(.center)
                        Button("OK") { jit.dismissFailure() }
                            .buttonStyle(HelixPlainStyle())
                            .font(.system(size: 15, weight: .semibold)).foregroundStyle(Helix.ink)
                            .padding(.horizontal, 22).frame(height: 40)
                            .background(Helix.cream, in: Capsule())
                    } else {
                        ProgressView().tint(Helix.cream).scaleEffect(1.2)
                        Text("JIT for \(name)").font(.system(size: 18, weight: .bold)).foregroundStyle(.white)
                        Text(jit.status).font(.footnote).foregroundStyle(.white.opacity(0.65)).multilineTextAlignment(.center)
                    }
                }
                .padding(24)
                .frame(maxWidth: 320)
                .background(Helix.panel, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
            }
            .transition(.opacity)
        }
    }
}

/// Settings → JIT. Pairing first, everything else tucked away.
struct HelixJITSettingsView: View {
    @State private var hasPairing = HelixDebugger.hasPairingFile
    @State private var enabled = HelixDebugger.isEnabled
    @State private var importing = false
    @State private var testing = false
    @State private var result: String?
    @State private var lastLog = String(HelixDebugger.lastLog.suffix(6000))
    @State private var showFileOptions = false
    @State private var showLog = false
    @AppStorage("helix.jit.autoReattach") private var autoReattach = false
    @AppStorage("helix.jit.keyboardShortcut") private var keyboardShortcut = true
    @State private var wireGuard = HelixWireGuard.isEnabled
    @State private var showWireGuardSetup = false
    @ObservedObject private var pairing = HelixPairing.shared

    var body: some View {
        Form {
            // 1. Status
            Section {
                Toggle("Built-in JIT", isOn: Binding(get: { enabled && hasPairing }, set: { on in
                    enabled = on
                    HelixDebugger.isEnabled = on
                }))
                .disabled(!hasPairing)
                if enabled && hasPairing {
                    Toggle("Reconnect automatically", isOn: $autoReattach)
                    Toggle("Keyboard shortcut (⌘J)", isOn: $keyboardShortcut)
                }
            } footer: {
                Text(hasPairing
                     ? (enabled
                        ? String(localized: "Helix turns on JIT itself; games open full screen. If a game loses JIT, hold L3 + R3 for 5 seconds on a controller, or press ⌘J (or ⌃J) on a keyboard, to reconnect it without relaunching. Turn Keyboard shortcut off if a game's own keyboard controls stop working. Reconnect automatically does this for you if the helper stops. Turn Built-in JIT off to use StikDebug instead.")
                        : String(localized: "Helix turns on JIT itself; games open full screen. Turn this off to use StikDebug instead."))
                     : String(localized: "Pair this device once to let Helix turn on JIT itself, without StikDebug."))
            }
            .listRowBackground(Helix.panel)

            // 2. Pairing
            Section {
                pairingRows
            } header: {
                Text(hasPairing && pairing.phase == .idle ? String(localized: "This device") : String(localized: "Pair this device"))
            } footer: {
                if !hasPairing || pairing.isRunning {
                    Text("Needs iOS or iPadOS 27 and LocalDevVPN or WireGuard (see VPN below). On iPad, put Settings and Helix side by side so you can see the code.")
                }
            }
            .listRowBackground(Helix.panel)
            .onChange(of: pairing.phase) { _, phase in
                if phase == .done {
                    hasPairing = true
                    enabled = HelixDebugger.isEnabled
                    test()   // check the connection straight away, so you know it's ready
                }
            }

            // 3. VPN: LocalDevVPN, or WireGuard now LocalDevVPN is off the App Store
            Section {
                Toggle("Use WireGuard", isOn: Binding(get: { wireGuard }, set: { on in
                    wireGuard = on
                    HelixWireGuard.isEnabled = on
                    result = nil
                    if on { showWireGuardSetup = true }
                }))
                if wireGuard {
                    Button { showWireGuardSetup = true } label: { Label("Set up WireGuard", systemImage: "list.number") }
                }
            } header: {
                Text("VPN")
            } footer: {
                Text(wireGuard
                     ? String(localized: "Built-in JIT reaches this device through WireGuard and a loopback built into Helix. Keep the Helix tunnel on in WireGuard while you play.")
                     : String(localized: "Built-in JIT reaches this device through LocalDevVPN. If you don't have LocalDevVPN, turn on WireGuard instead: it's free on the App Store."))
            }
            .listRowBackground(Helix.panel)

            // 4. Connection
            if hasPairing {
                Section {
                    Button {
                        test()
                    } label: {
                        HStack {
                            Text("Test connection")
                            Spacer()
                            if testing { ProgressView() }
                        }
                    }
                    .disabled(testing)
                    if let result {
                        Text(result).font(.footnote).foregroundStyle(.secondary)
                    }
                } footer: {
                    Text(HelixWireGuard.named(String(localized: "Needs LocalDevVPN connected. The first test downloads Apple's developer disk image, about 18 MB.")))
                }
                .listRowBackground(Helix.panel)
            }

            // 4. Pairing file (alternative)
            Section {
                DisclosureGroup("Use a pairing file instead", isExpanded: $showFileOptions) {
                    if hasPairing {
                        HStack {
                            Text("Current file").foregroundStyle(.secondary)
                            Spacer()
                            Text(HelixDebugger.pairingKind).foregroundStyle(.secondary)
                        }.font(.footnote)
                    }
                    Button("Import from SideStore") {
                        do {
                            if try HelixDebugger.importFromSideStore() {
                                hasPairing = true
                                enabled = HelixDebugger.isEnabled
                                result = String(localized: "Imported SideStore's pairing file.")
                            } else {
                                result = String(localized: "Couldn't find SideStore's pairing file. Import it from Files instead.")
                            }
                        } catch {
                            result = error.localizedDescription
                        }
                    }
                    Button("Import from Files") { importing = true }
                    if hasPairing {
                        Button("Remove pairing", role: .destructive) {
                            HelixDebugger.removePairingFile()
                            hasPairing = false
                            result = nil
                        }
                    }
                    Text("StikDebug's file is in Files → On My iPad/iPhone → StikDebug. Keep pairing files private: they let apps talk to this device's developer services.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
            .listRowBackground(Helix.panel)

            // 5. Log
            if !lastLog.isEmpty {
                Section {
                    DisclosureGroup("Last JIT log", isExpanded: $showLog) {
                        Text(lastLog).font(.caption.monospaced()).foregroundStyle(.secondary).textSelection(.enabled)
                        Button("Copy log") { UIPasteboard.general.string = lastLog }
                    }
                }
                .listRowBackground(Helix.panel)
            }

            Section {
                Text("Built-in JIT is based on StikDebug (github.com/StikDebug/StikDebug, AGPL-3.0), idevice (github.com/jkcoxson/idevice) and, for WireGuard, em_proxy (github.com/SideStore/em_proxy, AGPL-3.0).")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            .listRowBackground(Helix.panel)
        }
        .scrollContentBackground(.hidden)
        .animation(.easeInOut(duration: 0.2), value: pairing.phase)
        .sheet(isPresented: $showWireGuardSetup) {
            HelixWireGuardSetupView()
                .preferredColorScheme(.dark)
                .helixFocusScope("sheet", onBack: { showWireGuardSetup = false })
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.propertyList, .data, .item]) { picked in
            switch picked {
            case .success(let url):
                do {
                    try HelixDebugger.importPairingFile(from: url)
                    hasPairing = true
                    enabled = HelixDebugger.isEnabled
                    result = String(localized: "Pairing file imported.")
                } catch {
                    result = error.localizedDescription
                }
            case .failure(let error):
                result = error.localizedDescription
            }
        }
    }

    @ViewBuilder private var pairingRows: some View {
        switch pairing.phase {
        case .idle:
            if hasPairing {
                Label("Paired. Built-in JIT is set up.", systemImage: "checkmark.seal.fill").foregroundStyle(.green)
                Button("Pair again") { pairing.start() }
            } else {
                VStack(alignment: .leading, spacing: 10) {
                    step(1, String(localized: "Tap Start pairing below."))
                    step(2, String(localized: "Open Settings → Privacy & Security."))
                    step(3, String(localized: "Scroll to the bottom and tap Developer Mode."))
                    step(4, String(localized: "Tap Pair with Helix…"))
                    step(5, String(localized: "Type the 6-digit code Helix shows."))
                }
                .padding(.vertical, 4)
                Button { pairing.start() } label: { Label("Start pairing", systemImage: "link") }
                    .fontWeight(.semibold)
            }
        case .waiting, .connected:
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    ProgressView()
                    Text(pairing.phase == .connected ? String(localized: "Settings found Helix. Getting the code…") : String(localized: "Helix is ready to pair."))
                        .foregroundStyle(.secondary)
                }
                step(1, String(localized: "Open Settings → Privacy & Security."))
                step(2, String(localized: "Scroll to the bottom and tap Developer Mode."))
                step(3, String(localized: "Tap Pair with \(pairing.hostname)."))
                step(4, String(localized: "Type the code Helix shows here."))
            }
            .padding(.vertical, 4)
            Button { HelixJITSettingsView.openPrivacySettings() } label: { Label("Open Settings", systemImage: "gear") }
            Button("Cancel", role: .cancel) { pairing.cancel() }
        case .pin(let pin):
            VStack(alignment: .leading, spacing: 6) {
                Text("Type this code in Settings").font(.footnote).foregroundStyle(.secondary)
                Text(pin).font(.system(size: 44, weight: .bold, design: .monospaced)).tracking(8).foregroundStyle(Helix.cream)
                    .textSelection(.enabled)
                Text("It's also in a notification, if you switched away.").font(.caption).foregroundStyle(.secondary)
            }
            .padding(.vertical, 4)
            Button("Cancel", role: .cancel) { pairing.cancel() }
        case .done:
            Label("Paired. Checking the connection…", systemImage: "checkmark.seal.fill").foregroundStyle(.green)
                .onAppear { DispatchQueue.main.asyncAfter(deadline: .now() + 2) { pairing.reset() } }
        case .failed(let message):
            Label(message, systemImage: "xmark.octagon.fill").foregroundStyle(.orange)
            Button("Try again") { pairing.reset(); pairing.start() }
        }
    }

    /// Opens Settings at Privacy & Security where iOS allows it; otherwise the Settings app.
    static func openPrivacySettings() {
        for link in ["App-prefs:Privacy", "prefs:root=Privacy"] {
            if let url = URL(string: link), UIApplication.shared.canOpenURL(url) {
                UIApplication.shared.open(url)
                return
            }
        }
        UIApplication.shared.open(URL(string: "App-prefs:")!) { ok in
            if !ok { UIApplication.shared.open(URL(string: UIApplication.openSettingsURLString)!) }
        }
    }

    private func step(_ n: Int, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text("\(n)").font(.footnote.weight(.bold)).foregroundStyle(Helix.ink)
                .frame(width: 22, height: 22).background(Helix.cream, in: Circle())
            Text(text).font(.subheadline)
        }
    }

    private func test() {
        testing = true
        result = String(localized: "Connecting…")
        Task.detached {
            do {
                try HelixJITEngine.shared.prepare { line in
                    Task { @MainActor in result = line }
                }
                await MainActor.run { result = String(localized: "Ready. Games that need JIT will get it."); testing = false; lastLog = String(HelixDebugger.lastLog.suffix(6000)) }
            } catch {
                let message = error.localizedDescription
                await MainActor.run { result = message; testing = false; lastLog = String(HelixDebugger.lastLog.suffix(6000)) }
            }
        }
    }
}
