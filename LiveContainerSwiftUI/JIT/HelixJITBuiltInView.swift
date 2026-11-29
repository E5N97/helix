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
        status = "Connecting…"
        do {
            try await Task.detached(priority: .userInitiated) {
                try HelixJITEngine.shared.prepare { line in Task { @MainActor in HelixBuiltInJIT.shared.status = line } }
            }.value
            status = "Starting \(appName)…"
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
                            .buttonStyle(.plain)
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

/// Settings → JIT.
struct HelixJITSettingsView: View {
    @State private var hasPairing = HelixDebugger.hasPairingFile
    @State private var enabled = HelixDebugger.isEnabled
    @State private var importing = false
    @State private var testing = false
    @State private var result: String?
    @State private var lastLog = String(HelixDebugger.lastLog.suffix(6000))
    @ObservedObject private var pairing = HelixPairing.shared

    var body: some View {
        Form {
            Section {
                Toggle("Built-in JIT", isOn: Binding(get: { enabled && hasPairing }, set: { on in
                    enabled = on
                    HelixDebugger.isEnabled = on
                }))
                .disabled(!hasPairing)
            } footer: {
                Text(hasPairing
                     ? "Helix enables JIT itself, so you don't need StikDebug installed. Games open full screen as usual. Turn this off to use StikDebug instead."
                     : "Pair this device below to let Helix enable JIT itself, without StikDebug.")
            }
            .listRowBackground(Helix.panel)

            Section {
                pairingRow
            } header: {
                Text("Pair this device")
            } footer: {
                Text("Needs iOS or iPadOS 27. Developer Mode must be on (it is if you use SideStore). Pairing again after a passcode change or reset is normal.")
            }
            .listRowBackground(Helix.panel)
            .onChange(of: pairing.phase) { _, phase in
                if phase == .done {
                    hasPairing = true
                    enabled = HelixDebugger.isEnabled
                    lastLog = String(HelixDebugger.lastLog.suffix(6000))
                }
            }

            Section {
                HStack {
                    Label("Pairing file", systemImage: "key.horizontal")
                    Spacer()
                    Text(hasPairing ? "Imported" : "Not imported").foregroundStyle(hasPairing ? .green : .secondary)
                }
                if hasPairing {
                    HStack {
                        Text("Type").foregroundStyle(.secondary)
                        Spacer()
                        Text(HelixDebugger.pairingKind).foregroundStyle(.secondary)
                    }.font(.footnote)
                }
                Button("Import from SideStore") {
                    do {
                        if try HelixDebugger.importFromSideStore() {
                            hasPairing = true
                            enabled = HelixDebugger.isEnabled
                            result = "Imported SideStore's pairing file."
                        } else {
                            result = "Couldn't find SideStore's pairing file. Import it from Files instead."
                        }
                    } catch {
                        result = error.localizedDescription
                    }
                }
                Button(hasPairing ? "Replace from Files" : "Import from Files") { importing = true }
                if hasPairing {
                    Button("Remove pairing file", role: .destructive) {
                        HelixDebugger.removePairingFile()
                        hasPairing = false
                    }
                }
            } header: {
                Text("Or use a pairing file")
            } footer: {
                Text("Use the same pairing file as SideStore or StikDebug (StikDebug's is in Files → On My iPhone → StikDebug). Keep it private: it lets apps talk to this device's developer services.")
            }
            .listRowBackground(Helix.panel)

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
                .disabled(!hasPairing || testing)
                if let result {
                    Text(result).font(.footnote).foregroundStyle(.secondary)
                }
            } footer: {
                Text("Built-in JIT needs LocalDevVPN (free on the App Store) connected. The first test downloads Apple's developer disk image, about 18 MB.")
            }
            .listRowBackground(Helix.panel)

            if !lastLog.isEmpty {
                Section {
                    Text(lastLog).font(.caption.monospaced()).foregroundStyle(.secondary).textSelection(.enabled)
                    Button("Copy log") { UIPasteboard.general.string = lastLog }
                } header: {
                    Text("Last JIT log")
                }
                .listRowBackground(Helix.panel)
            }

            Section {
                Text("Built-in JIT is based on StikDebug (github.com/StikDebug/StikDebug, AGPL-3.0) and idevice (github.com/jkcoxson/idevice).")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            .listRowBackground(Helix.panel)
        }
        .scrollContentBackground(.hidden)
        .fileImporter(isPresented: $importing, allowedContentTypes: [.propertyList, .data, .item]) { picked in
            switch picked {
            case .success(let url):
                do {
                    try HelixDebugger.importPairingFile(from: url)
                    hasPairing = true
                    enabled = HelixDebugger.isEnabled
                    result = "Pairing file imported."
                } catch {
                    result = error.localizedDescription
                }
            case .failure(let error):
                result = error.localizedDescription
            }
        }
    }

    @ViewBuilder private var pairingRow: some View {
        switch pairing.phase {
        case .idle:
            Button { pairing.start() } label: { Label(hasPairing ? "Pair again" : "Pair this device", systemImage: "link") }
        case .waiting, .connected:
            VStack(alignment: .leading, spacing: 8) {
                HStack { ProgressView(); Text(pairing.phase == .connected ? "Connected. Getting the code…" : "Waiting for Settings…").foregroundStyle(.secondary) }
                step(1, "Leave Helix and open Settings.")
                step(2, "Go to Privacy & Security → Developer Mode.")
                step(3, "Tap Pair with \(pairing.hostname).")
                step(4, "Enter the code Helix shows here and in a notification.")
            }
            Button("Cancel", role: .cancel) { pairing.cancel() }
        case .pin(let pin):
            VStack(alignment: .leading, spacing: 6) {
                Text("Enter this code in Settings").font(.footnote).foregroundStyle(.secondary)
                Text(pin).font(.system(size: 40, weight: .bold, design: .monospaced)).tracking(6).foregroundStyle(Helix.cream)
                    .textSelection(.enabled)
            }
            Button("Cancel", role: .cancel) { pairing.cancel() }
        case .done:
            Label("Paired. Built-in JIT is ready.", systemImage: "checkmark.seal.fill").foregroundStyle(.green)
            Button("Done") { pairing.reset() }
        case .failed(let message):
            Label(message, systemImage: "xmark.octagon.fill").foregroundStyle(.orange)
            Button("Try again") { pairing.reset(); pairing.start() }
        }
    }

    private func step(_ n: Int, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text("\(n)").font(.footnote.weight(.bold)).foregroundStyle(Helix.ink)
                .frame(width: 20, height: 20).background(Helix.cream, in: Circle())
            Text(text).font(.subheadline)
        }
    }

    private func test() {
        testing = true
        result = "Connecting…"
        Task.detached {
            var last = ""
            do {
                try HelixJITEngine.shared.prepare { line in
                    last = line
                    Task { @MainActor in result = line }
                }
                await MainActor.run { result = "Ready. \(last)"; testing = false; lastLog = String(HelixDebugger.lastLog.suffix(6000)) }
            } catch {
                let message = error.localizedDescription
                await MainActor.run { result = message; testing = false; lastLog = String(HelixDebugger.lastLog.suffix(6000)) }
            }
        }
    }
}
