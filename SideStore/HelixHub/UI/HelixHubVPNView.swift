//
//  HelixHubVPNView.swift
//  HelixHub
//
//  "Connect the VPN": shown when signing in or refreshing needs the VPN and it isn't answering. WireGuard (free, on
//  the App Store) with the Helix tunnel, the same one Helix's built-in JIT uses, or LocalDevVPN if it's installed.
//  HelixHub checks again by itself whenever you come back from the VPN app, and carries on once it connects.
//

import SwiftUI
import UIKit

@MainActor
final class HelixHubVPNSetup: NSObject, ObservableObject, UIDocumentInteractionControllerDelegate {
    enum Status: Equatable { case checking, connected(String), notConnected }

    @Published var status: Status = .checking
    @Published var tunnelAdded: Bool
    @Published var noOpenInApp = false
    @Published var noLocalDevVPN = false

    weak var host: UIViewController?
    var finish: (Bool) -> Void = { _ in }
    private var opener: UIDocumentInteractionController?
    private var finished = false

    /// em_proxy's published keys, the same as Helix's Helix.conf and SideStore's SideStore.conf. Only 10.7.0.1
    /// goes through the tunnel; the rest of the iPhone's traffic doesn't.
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
    static let wireGuardAppStore = URL(string: "https://apps.apple.com/app/wireguard/id1441195209")!

    override init() {
        tunnelAdded = HelixHubHost.helixDefaults?.bool(forKey: "helix.jit.wireguard.added") ?? false
        super.init()
    }

    private var checking = false

    func check() {
        guard !checking, !finished else { return }
        checking = true
        status = .checking
        Task {
            let ok = await HelixHubLoopback.check()
            checking = false
            if ok {
                status = .connected(HelixHubLoopback.activeTunnel?.name ?? "VPN")
                UINotificationFeedbackGenerator().notificationOccurred(.success)
                try? await Task.sleep(nanoseconds: 1_100_000_000)
                done(true)
            } else {
                status = .notConnected
            }
        }
    }

    func done(_ connected: Bool) {
        guard !finished else { return }
        finished = true
        finish(connected)
    }

    func getWireGuard() { UIApplication.shared.open(Self.wireGuardAppStore) }

    /// Hands Helix.conf straight to WireGuard through the "Open in" menu (WireGuard names the tunnel Helix).
    func addTunnel() {
        guard let host else { return }
        do {
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("Helix.conf")
            try Self.configuration.write(to: url, atomically: true, encoding: .utf8)
            let controller = UIDocumentInteractionController(url: url)
            controller.uti = "com.wireguard.config.quick"
            controller.delegate = self
            opener = controller
            let rect = CGRect(x: host.view.bounds.midX, y: host.view.bounds.maxY - 120, width: 1, height: 1)
            noOpenInApp = !controller.presentOpenInMenu(from: rect, in: host.view, animated: true)
        } catch {
            noOpenInApp = true
        }
    }

    nonisolated func documentInteractionController(_ controller: UIDocumentInteractionController, didEndSendingToApplication application: String?) {
        guard application?.lowercased().contains("wireguard") == true else { return }
        Task { @MainActor in
            tunnelAdded = true
            HelixHubHost.helixDefaults?.set(true, forKey: "helix.jit.wireguard.added")
        }
    }

    func openLocalDevVPN() {
        UIApplication.shared.open(URL(string: "localdevvpn://")!) { [weak self] opened in
            Task { @MainActor in self?.noLocalDevVPN = !opened }
        }
    }
}

struct HelixHubVPNView: View {
    @ObservedObject var setup: HelixHubVPNSetup
    @ObservedObject private var appearance = HelixHubAppearance.shared

    var body: some View {
        ZStack {
            HelixHubStainedBackdrop()
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 18) {
                    header.helixHubAppear(0)
                    statusPill.helixHubAppear(1)
                    wireGuardCard.helixHubAppear(2)
                    localDevVPNCard.helixHubAppear(3)
                    HStack {
                        Spacer()
                        HelixHubSecondaryButton(title: String(localized: "Check again"), icon: "arrow.clockwise") { setup.check() }
                        Spacer()
                    }
                    .helixHubAppear(4)
                }
                .padding(20)
                .frame(maxWidth: 560)
                .frame(maxWidth: .infinity)
            }
        }
        .environment(\.helixHubGlass, appearance.liquidGlass)
        .preferredColorScheme(.dark)
        .onAppear { setup.check() }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
            // Back from WireGuard or LocalDevVPN: check straight away.
            setup.check()
        }
        .helixHubFocusLayer("vpn") { setup.done(false) }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("HELIXHUB").font(.system(size: 13, weight: .heavy)).tracking(3).foregroundStyle(HH.accent)
                Spacer()
                SwiftUI.Button(String(localized: "Not now")) { setup.done(false) }
                    .buttonStyle(HelixHubPressStyle())
                    .font(.system(size: 16, weight: .semibold)).foregroundStyle(.white.opacity(0.8))
            }
            Text("Connect the VPN").font(.system(size: 32, weight: .heavy)).foregroundStyle(.white)
            Text("Signing needs a small VPN that only runs on this iPhone. It carries HelixHub's and Helix's own connection, not your internet.")
                .font(.system(size: 15)).foregroundStyle(.white.opacity(0.72))
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var statusPill: some View {
        HStack(spacing: 10) {
            switch setup.status {
            case .checking:
                ProgressView().tint(.white)
                Text("Checking the connection…")
            case .connected(let name):
                Image(systemName: "checkmark.circle.fill").foregroundStyle(HH.ready).helixHubBounce(name)
                Text("Connected through \(name)")
            case .notConnected:
                Image(systemName: "bolt.horizontal.circle").foregroundStyle(HH.warning)
                Text("Not connected yet")
            }
        }
        .font(.system(size: 15, weight: .semibold)).foregroundStyle(.white)
        .padding(.horizontal, 16).padding(.vertical, 12)
        .helixHubGlass(Capsule(), tint: tint)
        .modifier(HelixHubPulse(active: setup.status == .checking, color: HelixHubStained.teal))
        .animation(.spring(response: 0.4, dampingFraction: 0.8), value: setup.status)
    }

    private var tint: Color {
        switch setup.status {
        case .checking: HelixHubStained.teal
        case .connected: HH.ready
        case .notConnected: HH.warning
        }
    }

    private var wireGuardCard: some View {
        HelixHubCard(tint: HelixHubStained.sapphire) {
            HStack(spacing: 10) {
                Image(systemName: "shield.lefthalf.filled").font(.system(size: 18, weight: .bold)).foregroundStyle(HelixHubStained.teal)
                Text("WireGuard").font(.system(size: 19, weight: .bold)).foregroundStyle(.white)
                Text("FREE").font(.system(size: 10, weight: .heavy)).tracking(1).foregroundStyle(HH.ink)
                    .padding(.horizontal, 7).padding(.vertical, 3).background(HelixHubStained.teal, in: Capsule())
                Spacer()
            }
            step(1, done: setup.tunnelAdded, title: String(localized: "Get WireGuard"),
                 detail: String(localized: "Free on the App Store. Already have it? Skip to step 2.")) {
                HelixHubSecondaryButton(title: String(localized: "App Store"), icon: "arrow.down.app") { setup.getWireGuard() }
            }
            step(2, done: setup.tunnelAdded, title: String(localized: "Add the Helix tunnel"),
                 detail: String(localized: "Tap below and choose WireGuard (under More if it's not in the row). Tap Allow when iOS asks to add a VPN. Helix's JIT uses the same tunnel.")) {
                VStack(alignment: .leading, spacing: 6) {
                    HelixHubSecondaryButton(title: setup.tunnelAdded ? String(localized: "Add again") : String(localized: "Add to WireGuard"),
                                            icon: "plus.circle.fill", tint: HelixHubStained.sapphire) { setup.addTunnel() }
                    if setup.noOpenInApp {
                        Text("WireGuard isn't installed yet. Get it first.").font(.system(size: 13)).foregroundStyle(HH.warning)
                    }
                }
            }
            step(3, done: isConnected, title: String(localized: "Switch it on and come back"),
                 detail: String(localized: "In WireGuard, switch the Helix tunnel on, then tap ◀ at the top left. HelixHub checks by itself.")) {
                EmptyView()
            }
        }
    }

    private var localDevVPNCard: some View {
        HelixHubCard(tint: HelixHubStained.amethyst) {
            HStack(spacing: 10) {
                Image(systemName: "network").font(.system(size: 17, weight: .bold)).foregroundStyle(HelixHubStained.amethyst)
                Text("Have LocalDevVPN?").font(.system(size: 17, weight: .bold)).foregroundStyle(.white)
                Spacer()
            }
            Text("It works too. Switch it on, then come back.").font(.system(size: 14)).foregroundStyle(.white.opacity(0.7))
            HelixHubSecondaryButton(title: String(localized: "Open LocalDevVPN"), icon: "arrow.up.forward.app", tint: HelixHubStained.amethyst) { setup.openLocalDevVPN() }
            if setup.noLocalDevVPN {
                Text("LocalDevVPN isn't installed. Use WireGuard above.").font(.system(size: 13)).foregroundStyle(HH.warning)
            }
        }
    }

    private var isConnected: Bool { if case .connected = setup.status { true } else { false } }

    @ViewBuilder
    private func step<Content: View>(_ n: Int, done: Bool, title: String, detail: String, @ViewBuilder content: () -> Content) -> some View {
        HStack(alignment: .top, spacing: 12) {
            ZStack {
                Circle().fill(done ? HH.ready : .white.opacity(0.14))
                if done {
                    Image(systemName: "checkmark").font(.system(size: 12, weight: .heavy)).foregroundStyle(HH.ink)
                        .transition(.scale.combined(with: .opacity))
                } else {
                    Text("\(n)").font(.system(size: 13, weight: .bold)).foregroundStyle(.white)
                }
            }
            .frame(width: 26, height: 26)
            .animation(.spring(response: 0.35, dampingFraction: 0.6), value: done)
            VStack(alignment: .leading, spacing: 8) {
                Text(title).font(.system(size: 16, weight: .semibold)).foregroundStyle(.white)
                Text(detail).font(.system(size: 13.5)).foregroundStyle(.white.opacity(0.65)).fixedSize(horizontal: false, vertical: true)
                content()
            }
        }
        .padding(.top, 4)
    }
}
