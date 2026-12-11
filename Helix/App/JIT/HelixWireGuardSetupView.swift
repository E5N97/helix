//
//  HelixWireGuardSetupView.swift
//  Helix
//
//  Setting up WireGuard as built-in JIT's VPN, in three steps: get WireGuard, add the Helix tunnel (Helix hands
//  the file straight to WireGuard), turn it on and come back. Helix checks the connection itself when you return.
//

import SwiftUI

struct HelixWireGuardSetupView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage("helix.jit.wireguard.added") private var added = false
    @State private var checking = false
    @State private var connected: Bool?
    @State private var notInstalled = false
    @State private var problem: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Text("LocalDevVPN is no longer on the App Store. WireGuard does the same job for Helix: it's free, and it only carries Helix's JIT connection, not the rest of your internet.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                .listRowBackground(Color.clear)

                Section {
                    // 1. Get WireGuard
                    step(1, done: added || connected == true,
                         title: String(localized: "Get WireGuard"),
                         detail: String(localized: "Free on the App Store. Already have it? Go to step 2.")) {
                        Button { UIApplication.shared.open(HelixWireGuard.appStoreURL) } label: {
                            Label("Open the App Store", systemImage: "arrow.down.app")
                        }
                        if notInstalled {
                            Text("WireGuard isn't installed yet. Get it, then come back here.")
                                .font(.footnote).foregroundStyle(.orange)
                        }
                    }

                    // 2. Add the Helix tunnel
                    step(2, done: added || connected == true,
                         title: String(localized: "Add the Helix tunnel"),
                         detail: String(localized: "Tap below, then choose WireGuard. If WireGuard isn't in the row, tap More. WireGuard opens and adds a tunnel called Helix: tap Allow when iOS asks to add a VPN configuration.")) {
                        Button { addTunnel() } label: {
                            Label(added ? String(localized: "Add again") : String(localized: "Add to WireGuard"), systemImage: "plus.circle.fill")
                                .fontWeight(.semibold)
                        }
                    }

                    // 3. Turn it on
                    step(3, done: connected == true,
                         title: String(localized: "Turn it on and come back"),
                         detail: String(localized: "In WireGuard, switch the Helix tunnel on. Then tap ◀ Helix at the top left of the screen. Helix checks the connection when you're back.")) {
                        status
                    }
                }
                .listRowBackground(Helix.panel)

                if connected == true {
                    Section {
                        Button { dismiss() } label: {
                            Label("All set", systemImage: "checkmark.circle.fill").fontWeight(.semibold)
                        }
                    } footer: {
                        Text("Before playing a game that uses JIT, make sure the Helix tunnel is on in WireGuard. You can leave it on all the time.")
                    }
                    .listRowBackground(Helix.panel)
                }

                Section {
                    DisclosureGroup("Using SideStore too?") {
                        Text("SideStore can refresh apps through the same Helix tunnel. In SideStore:")
                            .font(.footnote).foregroundStyle(.secondary)
                        bullet(String(localized: "Settings → User customisations: turn on EMI WireGuard proxy server."))
                        bullet(String(localized: "Settings → Connection config: turn on Local VPN, then under User configuration enter Device IP 10.7.0.1, Remote pair port 59152, Bind host 127.0.0.1 and Bind port 51820."))
                        Text("Helix doesn't need these for JIT.").font(.footnote).foregroundStyle(.secondary)
                    }
                }
                .listRowBackground(Helix.panel)
            }
            .scrollContentBackground(.hidden)
            .background(Color(red: 0.085, green: 0.08, blue: 0.075))
            .navigationTitle("Set up WireGuard")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
            .onChange(of: scenePhase) { _, phase in
                // Back from WireGuard: check straight away.
                if phase == .active, added, connected != true { runCheck() }
            }
            .onAppear { if added { runCheck() } }
        }
    }

    @ViewBuilder private var status: some View {
        if checking {
            HStack(spacing: 8) { ProgressView(); Text("Checking the connection…").font(.footnote).foregroundStyle(.secondary) }
        } else if connected == true {
            Label("Connected. Built-in JIT will use WireGuard.", systemImage: "checkmark.circle.fill")
                .font(.footnote.weight(.semibold)).foregroundStyle(.green)
        } else {
            if let problem {
                Text(problem).font(.footnote).foregroundStyle(.orange)
            }
            Button { runCheck() } label: { Label("Check connection", systemImage: "arrow.clockwise") }
        }
    }

    private func addTunnel() {
        problem = nil
        do {
            if try HelixWireGuard.openInWireGuard(sentToWireGuard: { added = true; notInstalled = false }) {
                notInstalled = false
            } else {
                notInstalled = true
            }
        } catch {
            problem = error.localizedDescription
        }
    }

    private func runCheck() {
        guard !checking else { return }
        checking = true
        Task {
            let ok = await HelixVPN.isReachable(timeout: 3)
            await MainActor.run {
                connected = ok.helixRecordVPN()
                checking = false
                problem = ok ? nil
                    : HelixWireGuard.portTaken
                        ? String(localized: "No answer yet. SideStore is also running a WireGuard proxy: open SideStore once so it can answer, then check again.")
                        : String(localized: "No answer yet. Open WireGuard, make sure the Helix tunnel is switched on, then come back.")
            }
        }
    }

    private func bullet(_ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text("•").foregroundStyle(.secondary)
            Text(text).font(.footnote)
        }
    }

    @ViewBuilder
    private func step<Content: View>(_ n: Int, done: Bool, title: String, detail: String, @ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 12) {
                ZStack {
                    Circle().fill(done ? Color.green : Helix.cream)
                    if done { Image(systemName: "checkmark").font(.caption.weight(.bold)).foregroundStyle(.white) }
                    else { Text("\(n)").font(.footnote.weight(.bold)).foregroundStyle(Helix.ink) }
                }
                .frame(width: 24, height: 24)
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).font(.subheadline.weight(.semibold))
                    Text(detail).font(.footnote).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            content().padding(.leading, 36)
        }
        .padding(.vertical, 6)
    }
}
