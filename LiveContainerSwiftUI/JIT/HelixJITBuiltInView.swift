//
//  HelixJITBuiltInView.swift
//  Helix
//
//  Settings for built-in JIT, and the card shown while it attaches.
//

import SwiftUI
import UniformTypeIdentifiers

/// One built-in JIT launch: get ready before the game starts, then attach once it has a PID.
@MainActor
final class HelixBuiltInJIT: ObservableObject {
    static let shared = HelixBuiltInJIT()

    enum Phase: Equatable { case preparing, attaching, failed(String) }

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
            return true
        } catch {
            await fail(error.localizedDescription)
            return false
        }
    }

    /// Attaches to the game. The card closes once the debugger is attached; the script
    /// keeps running in the background until the game tells it it's done.
    func attach(pid: Int, script: String?) {
        phase = .attaching
        status = "Enabling JIT…"
        let data = HelixDebugger.scriptData(for: script)
        let thread = Thread {
            do {
                try HelixJITEngine.shared.attach(pid: Int32(pid), script: data) { line in
                    NSLog("[Helix JIT] %@", line)
                    if line.hasPrefix("attach_response") || line.hasPrefix("Attached") {
                        Task { @MainActor in HelixBuiltInJIT.shared.close() }
                    }
                }
                Task { @MainActor in HelixBuiltInJIT.shared.close() }
            } catch {
                let message = error.localizedDescription
                Task { @MainActor in await HelixBuiltInJIT.shared.fail(message) }
            }
        }
        thread.stackSize = 4 << 20
        thread.qualityOfService = .userInitiated
        thread.start()
        // A custom script may never print an attach line; don't leave the card up.
        Task { try? await Task.sleep(for: .seconds(8)); close() }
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
                     ? "Helix enables JIT itself, so you don't need StikDebug installed. Games that need JIT open in a Helix window. Turn this off to use StikDebug instead."
                     : "Import your pairing file to let Helix enable JIT itself, without StikDebug.")
            }
            .listRowBackground(Helix.panel)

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
            } footer: {
                Text("Use the same pairing file as SideStore or StikDebug (StikDebug's is in Files → On My iPhone → StikDebug). Keep it private: it lets apps talk to this iPhone's developer services.")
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
                await MainActor.run { result = "Ready. \(last)"; testing = false }
            } catch {
                let message = error.localizedDescription
                await MainActor.run { result = message; testing = false }
            }
        }
    }
}
