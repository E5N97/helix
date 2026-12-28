//
//  HelixHubHomeView.swift
//  HelixHub
//
//  One card, one button. It always shows the single next thing to do: choose the pairing file, connect the VPN,
//  sign in, or refresh. Once everything's set up, it's just "Refresh Helix" and how long Helix has left.
//

import SwiftUI

struct HelixHubHomeView: View {
    @ObservedObject var model: HelixHubModel
    @Binding var section: HelixHubSection

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            hero.helixHubAppear(0)
            steps.helixHubAppear(1)
            if let usage = model.appIDUsage {
                HelixHubAppIDLine(usage: usage).helixHubAppear(2)
            }
            if !model.otherApps.isEmpty {
                HelixHubSectionTitle(text: String(localized: "Also kept running")).helixHubAppear(3)
                HelixHubCard(padding: 6, tint: HelixHubStained.amethyst) {
                    ForEach(model.otherApps) { app in
                        HelixHubAppRowView(model: model, app: app)
                        if app.id != model.otherApps.last?.id { Divider().overlay(.white.opacity(0.08)).padding(.leading, 70) }
                    }
                }
                .helixHubAppear(4)
            }
            if !model.offloaded.isEmpty {
                HelixHubSectionTitle(text: String(localized: "Offloaded")).helixHubAppear(5)
                HelixHubCard(padding: 6, tint: HelixHubStained.teal) {
                    ForEach(model.offloaded) { app in
                        HelixHubOffloadedRowView(model: model, app: app)
                        if app.id != model.offloaded.last?.id { Divider().overlay(.white.opacity(0.08)).padding(.leading, 70) }
                    }
                }
                .helixHubAppear(6)
            }
        }
    }

    // MARK: - Hero

    private var hero: some View {
        HelixHubCard(padding: 20, tint: heroTint) {
            HStack(alignment: .center, spacing: 16) {
                HelixHubIcon(image: model.icons[StoreApp.altstoreAppID] ?? HelixHubHost.helixIcon, size: 64)
                    .shadow(color: heroTint.opacity(0.5), radius: 12)
                VStack(alignment: .leading, spacing: 4) {
                    Text("Helix").font(.system(size: 26, weight: .heavy)).foregroundStyle(.white)
                    Text(expiryText).font(.system(size: 14, weight: .medium)).foregroundStyle(.white.opacity(0.7))
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                HelixHubDaysRing(expiration: model.helixApp?.expiration, size: 84)
            }

            Text(explanation)
                .font(.system(size: 14))
                .foregroundStyle(.white.opacity(0.74))
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 2)
                .id(model.nextStep)
                .transition(.opacity)

            HelixHubPrimaryButton(title: buttonTitle, icon: buttonIcon, isWorking: model.isWorking) {
                switch model.nextStep {
                case .pairingFile: model.showsPairingPicker = true
                case .vpn: Task { if await model.presentVPNSetup() { if model.isSignedIn { model.refreshAll() } else { model.signIn() } } }
                case .signIn: model.signIn()
                case .refresh: model.refreshAll()
                }
            }
            .padding(.top, 4)
        }
        .animation(.spring(response: 0.45, dampingFraction: 0.85), value: model.nextStep)
    }

    /// The hero's glass follows how Helix is doing: theme colour when it's fine, amber near the end, red when expired.
    private var heroTint: Color {
        guard let expiration = model.helixApp?.expiration else { return HH.glow }
        if expiration < Date() { return HH.danger }
        return HelixHubTime.daysLeft(expiration) <= 2 ? HH.warning : HH.glow
    }

    private var expiryText: String {
        guard let expiration = model.helixApp?.expiration else {
            return model.isSignedIn ? String(localized: "Ready to refresh") : String(localized: "Not signed in yet")
        }
        if expiration < Date() { return String(localized: "Expired. Refresh to open it again.") }
        if HelixHubTime.isLastDay(expiration) {
            let hours = HelixHubTime.hoursLeft(expiration)
            return hours == 1 ? String(localized: "Keeps opening for 1 more hour") : String(localized: "Keeps opening for \(hours) more hours")
        }
        let days = HelixHubTime.daysLeft(expiration)
        return days == 1 ? String(localized: "Keeps opening for 1 more day") : String(localized: "Keeps opening for \(days) more days")
    }

    private var explanation: String {
        switch model.nextStep {
        case .pairingFile:
            return String(localized: "Choose the pairing file for this iPhone (from iloader or idevicepair). You only need to do this once.")
        case .vpn:
            return String(localized: "Signing talks to this iPhone through a small on-device VPN: WireGuard's Helix tunnel or LocalDevVPN. Switch one on.")
        case .signIn:
            return String(localized: "Sign in with your Apple Account. It signs Helix so it keeps opening. HelixHub only sends it to Apple.")
        case .refresh:
            return String(localized: "Refresh whenever you like. HelixHub checks the VPN and everything else first, and fixes what it can.")
        }
    }

    private var buttonTitle: String {
        switch model.nextStep {
        case .pairingFile: String(localized: "Choose pairing file")
        case .vpn: String(localized: "Connect the VPN")
        case .signIn: String(localized: "Sign in")
        case .refresh: String(localized: "Refresh Helix")
        }
    }

    private var buttonIcon: String {
        switch model.nextStep {
        case .pairingFile: "doc.badge.plus"
        case .vpn: "network.badge.shield.half.filled"
        case .signIn: "person.crop.circle.fill"
        case .refresh: "arrow.clockwise"
        }
    }

    // MARK: - Steps

    private var steps: some View {
        HelixHubGlassGroup(spacing: 8) {
            HStack(spacing: 8) {
                step(done: model.hasPairingFile, title: String(localized: "Pairing"), icon: "doc.text", tint: HelixHubStained.amber)
                step(done: model.vpnConnected == true, title: String(localized: "VPN"), icon: "network.badge.shield.half.filled", tint: HelixHubStained.teal)
                step(done: model.isSignedIn, title: String(localized: "Account"), icon: "person.crop.circle", tint: HelixHubStained.sapphire)
                step(done: model.isSignedIn && (model.helixApp?.expiration ?? .distantPast) > Date(),
                     title: String(localized: "Signed"), icon: "checkmark.seal", tint: HelixHubStained.emerald)
            }
        }
    }

    private func step(done: Bool, title: String, icon: String, tint: Color) -> some View {
        VStack(spacing: 6) {
            Image(systemName: done ? "checkmark.circle.fill" : icon)
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(done ? HH.ready : .white.opacity(0.5))
                .helixHubBounce(done)
            Text(title).font(.system(size: 12, weight: .semibold)).foregroundStyle(.white.opacity(done ? 0.9 : 0.55))
                .lineLimit(1).minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 12)
        .helixHubGlass(RoundedRectangle(cornerRadius: 18, style: .continuous), tint: done ? tint : nil)
        .animation(.spring(response: 0.4, dampingFraction: 0.7), value: done)
    }
}

/// "4 of 10 App IDs in use · 6 free", for free Apple Accounts. Tap for what it means.
struct HelixHubAppIDLine: View {
    let usage: HelixHubModel.AppIDUsage
    @ObservedObject private var model = HelixHubModel.shared
    @State private var explains = false

    var body: some View {
        SwiftUI.Button {
            withAnimation(.spring(response: 0.4, dampingFraction: 0.85)) { explains.toggle() }
        } label: {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 10) {
                    HStack(spacing: 3) {
                        ForEach(0..<usage.limit, id: \.self) { slot in
                            Capsule()
                                .fill(slot < usage.used ? color : .white.opacity(0.14))
                                .frame(width: 6, height: 14)
                        }
                    }
                    Text("\(usage.used) of \(usage.limit) App IDs in use")
                        .font(.system(size: 13, weight: .semibold)).foregroundStyle(.white.opacity(0.85))
                        .lineLimit(1).minimumScaleFactor(0.8)
                        .helixHubRollingNumber()
                    Text("·").foregroundStyle(.white.opacity(0.4))
                    Text(usage.left == 1 ? String(localized: "1 free") : String(localized: "\(usage.left) free"))
                        .font(.system(size: 13, weight: .semibold)).foregroundStyle(color)
                        .lineLimit(1)
                        .helixHubRollingNumber()
                    Spacer(minLength: 0)
                    Image(systemName: "info.circle").font(.system(size: 13)).foregroundStyle(.white.opacity(0.4))
                }
                if explains {
                    Text(explanation).font(.system(size: 12.5)).foregroundStyle(.white.opacity(0.65))
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                        .transition(.opacity.combined(with: .move(edge: .top)))
                    if !model.appIDEntries.isEmpty {
                        VStack(spacing: 0) {
                            ForEach(model.appIDEntries) { entry in
                                HelixHubAppIDEntryRow(entry: entry)
                                if entry.id != model.appIDEntries.last?.id { Divider().overlay(.white.opacity(0.07)) }
                            }
                        }
                        .padding(.horizontal, 10).padding(.vertical, 2)
                        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(.white.opacity(0.05)))
                        .transition(.opacity.combined(with: .move(edge: .top)))
                    }
                }
            }
            .padding(.horizontal, 14).padding(.vertical, 10)
            .helixHubGlass(RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .buttonStyle(HelixHubPressStyle())
    }

    private var color: Color {
        usage.left == 0 ? HH.danger : (usage.left <= 2 ? HH.warning : HH.ready)
    }

    private var explanation: String {
        var text = String(localized: "Free Apple Accounts can use 10 App IDs at a time. Each app takes one, plus one for each of its extensions. Refreshing an app doesn't use more.")
        if !model.appIDEntries.isEmpty {
            text += " " + String(localized: "Here's each one, and when it frees up:")
        } else if let helix = usage.helix {
            text += " " + (helix == 1 ? String(localized: "Helix uses 1 of yours.") : String(localized: "Helix uses \(helix) of yours."))
            let others = usage.used - helix
            if others > 0 {
                text += " " + (others == 1 ? String(localized: "The other 1 belongs to another app, or one you've removed: it stays in use until it runs out.")
                                           : String(localized: "The other \(others) belong to other apps, or ones you've removed: they stay in use until they run out."))
            }
        }
        if let next = usage.nextFree {
            let formatter = RelativeDateTimeFormatter()
            formatter.unitsStyle = .full
            text += " " + String(localized: "The next one frees up \(formatter.localizedString(for: next, relativeTo: Date())).")
        }
        return text
    }
}

/// One app HelixHub keeps signed: icon, name, time left, and its own refresh button.
struct HelixHubAppRowView: View {
    @ObservedObject var model: HelixHubModel
    let app: HelixHubModel.AppRow

    var body: some View {
        HStack(spacing: 14) {
            HelixHubIcon(image: model.icons[app.id], size: 46)
            VStack(alignment: .leading, spacing: 2) {
                Text(app.name).font(.system(size: 16, weight: .semibold)).foregroundStyle(.white).lineLimit(1)
                Text(HelixHubTime.leftText(app.expiration)).font(.system(size: 13)).foregroundStyle(daysColor)
            }
            Spacer(minLength: 0)
            if model.refreshingIDs.contains(app.id) {
                ProgressView().tint(HH.accent).frame(width: 38, height: 38)
            } else {
                HelixHubRoundButton(icon: "arrow.clockwise", label: String(localized: "Refresh \(app.name)")) {
                    model.refresh(appID: app.id)
                }
                .disabled(model.isWorking)
            }
        }
        .environment(\.helixHubFocusOff, true)
        .padding(.horizontal, 12).padding(.vertical, 10)
        .contentShape(Rectangle())
        .contextMenu {
            if !app.isHelix {
                SwiftUI.Button { model.refresh(appID: app.id) } label: {
                    Label(String(localized: "Refresh"), systemImage: "arrow.clockwise")
                }
                SwiftUI.Button { model.confirmOffload(app) } label: {
                    Label(String(localized: "Offload (keeps its data)"), systemImage: "icloud.and.arrow.up")
                }
                SwiftUI.Button(role: .destructive) { model.confirmRemoveFromIPhone(app) } label: {
                    Label(String(localized: "Remove from iPhone"), systemImage: "trash")
                }
            }
        }
        // Controller / keyboard: A refreshes, X (or O) opens the same options as holding the row.
        .helixHubFocusable("helixhub.app." + app.id, cornerRadius: 16, options: app.isHelix ? nil : { model.showOptions(app) }) {
            if !model.isWorking { model.refresh(appID: app.id) }
        }
    }

    private var daysColor: Color {
        if app.expiration < Date() { return HH.danger }
        return HelixHubTime.daysLeft(app.expiration) <= 2 ? HH.warning : .white.opacity(0.6)
    }
}

/// An app taken off the iPhone with its data kept: turn it back on (one app slot), or remove it for good.
struct HelixHubOffloadedRowView: View {
    @ObservedObject var model: HelixHubModel
    let app: HelixHubModel.AppRow

    var body: some View {
        HStack(spacing: 14) {
            HelixHubIcon(image: model.icons[app.id], size: 46)
                .saturation(0.2).opacity(0.75)
            VStack(alignment: .leading, spacing: 2) {
                Text(app.name).font(.system(size: 16, weight: .semibold)).foregroundStyle(.white).lineLimit(1)
                Text("Offloaded · its data is kept").font(.system(size: 13)).foregroundStyle(.white.opacity(0.55))
            }
            Spacer(minLength: 0)
            HelixHubSecondaryButton(title: String(localized: "Turn on"), icon: "icloud.and.arrow.down", tint: HelixHubStained.teal) {
                model.turnOn(app)
            }
            .disabled(model.isWorking)
        }
        .environment(\.helixHubFocusOff, true)
        .padding(.horizontal, 12).padding(.vertical, 10)
        .contentShape(Rectangle())
        .contextMenu {
            SwiftUI.Button { model.turnOn(app) } label: { Label(String(localized: "Turn on"), systemImage: "icloud.and.arrow.down") }
            SwiftUI.Button(role: .destructive) { model.confirmForget(app) } label: {
                Label(String(localized: "Remove for good"), systemImage: "trash")
            }
        }
        .helixHubFocusable("helixhub.offloaded." + app.id, cornerRadius: 16, options: { model.showOffloadedOptions(app) }) {
            if !model.isWorking { model.turnOn(app) }
        }
    }
}

/// One App ID: what it belongs to and when Apple frees it.
struct HelixHubAppIDEntryRow: View {
    let entry: HelixHubModel.AppIDEntry

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: entry.isExtension ? "puzzlepiece.extension.fill" : (entry.installed ? "app.fill" : "app.dashed"))
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(entry.installed ? HH.accent : .white.opacity(0.4))
                .frame(width: 18)
            VStack(alignment: .leading, spacing: 1) {
                Text(entry.title).font(.system(size: 13, weight: .semibold)).foregroundStyle(.white.opacity(0.9)).lineLimit(1)
                Text(entry.subtitle).font(.system(size: 11.5)).foregroundStyle(.white.opacity(0.5)).lineLimit(1)
            }
            Spacer(minLength: 6)
            Text(expiryText).font(.system(size: 11.5, weight: .medium)).foregroundStyle(.white.opacity(0.6))
                .multilineTextAlignment(.trailing)
        }
        .padding(.vertical, 7)
        .accessibilityElement(children: .combine)
    }

    private var expiryText: String {
        guard let date = entry.expires else { return String(localized: "no expiry shown") }
        let days = HelixHubTime.daysLeft(date)
        if date < Date() { return String(localized: "free now") }
        let formatter = DateFormatter()
        formatter.setLocalizedDateFormatFromTemplate("d MMM")
        return days <= 1 ? String(localized: "frees tomorrow") : String(localized: "frees \(formatter.string(from: date)) · \(days)d")
    }
}
