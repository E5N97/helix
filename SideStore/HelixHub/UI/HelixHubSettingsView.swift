//
//  HelixHubSettingsView.swift
//  HelixHub
//
//  Only what a normal user needs: who's signed in, the pairing file, one "fix sign-in problems" button, and
//  details for a bug report. Servers, headers and provisioning are handled automatically, so they aren't here.
//

import SwiftUI

struct HelixHubSettingsView: View {
    @ObservedObject var model: HelixHubModel
    @ObservedObject private var appearance = HelixHubAppearance.shared
    @ObservedObject private var doctor = HelixHubDoctor.shared
    @State private var confirmingSignOut = false
    @State private var confirmingFix = false

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HelixHubSectionTitle(text: String(localized: "Apple Account")).helixHubAppear(0)
            HelixHubCard(tint: HelixHubStained.sapphire) {
                if model.isSignedIn {
                    row(icon: "person.crop.circle.fill", title: model.accountName ?? "", detail: model.appleID)
                    if let usage = model.appIDUsage {
                        HelixHubAppIDLine(usage: usage)
                    }
                    HelixHubSecondaryButton(title: String(localized: "Sign out"), icon: "rectangle.portrait.and.arrow.right") {
                        confirmingSignOut = true
                    }
                } else {
                    row(icon: "person.crop.circle", title: String(localized: "Not signed in"),
                        detail: String(localized: "Sign in to keep Helix signed."))
                    HelixHubSecondaryButton(title: String(localized: "Sign in"), icon: "person.crop.circle.badge.plus", tint: HH.accent) { model.signIn() }
                }
            }
            .helixHubAppear(1)

            HelixHubSectionTitle(text: String(localized: "Connection")).helixHubAppear(2)
            HelixHubCard(tint: HelixHubStained.teal) {
                row(icon: vpnIcon, title: vpnTitle,
                    detail: String(localized: "WireGuard's Helix tunnel or LocalDevVPN. HelixHub starts what WireGuard needs by itself; Helix's JIT uses the same tunnel."),
                    tint: model.vpnConnected == true ? HH.ready : HH.warning)
                HelixHubSecondaryButton(title: model.vpnConnected == true ? String(localized: "VPN setup") : String(localized: "Connect the VPN"),
                                        icon: "network.badge.shield.half.filled", tint: HelixHubStained.teal) {
                    Task { _ = await model.presentVPNSetup() }
                }
                Divider().overlay(.white.opacity(0.08))
                row(icon: model.hasPairingFile ? "checkmark.seal.fill" : "doc.badge.plus",
                    title: model.hasPairingFile ? String(localized: "Pairing file ready") : String(localized: "No pairing file yet"),
                    detail: String(localized: "From iloader or idevicepair. Helix's built-in JIT uses the same one, and a new one dropped into Helix's folder is picked up by itself."),
                    tint: model.hasPairingFile ? HH.ready : HH.warning)
                HelixHubSecondaryButton(title: model.hasPairingFile ? String(localized: "Choose a new one") : String(localized: "Choose pairing file"),
                                        icon: "doc.badge.plus") { model.showsPairingPicker = true }
            }
            .helixHubAppear(3)

            HelixHubSectionTitle(text: String(localized: "Sign-in helper")).helixHubAppear(4)
            HelixHubCard(tint: HelixHubStained.emerald) {
                row(icon: "wand.and.stars", title: String(localized: "Automatic"),
                    detail: String(localized: "Before signing in or refreshing, HelixHub checks the internet, Apple's sign-in, the sign-in server (\(HelixHubAnisette.currentSourceName)), the pairing file and the VPN, and fixes what it can. If something still fails, it looks into it and tries again by itself."))
                HStack(spacing: 10) {
                    HelixHubSecondaryButton(title: String(localized: "Check everything"), icon: "checklist", tint: HelixHubStained.emerald) { model.runHelper() }
                        .disabled(doctor.isRunning)
                    HelixHubSecondaryButton(title: String(localized: "Start afresh"), icon: "arrow.counterclockwise") { confirmingFix = true }
                        .disabled(doctor.isRunning)
                }
            }
            .helixHubAppear(5)

            HelixHubSectionTitle(text: String(localized: "Refreshing")).helixHubAppear(6)
            HelixHubCard(tint: HelixHubStained.sapphire) {
                toggle(icon: "arrow.clockwise.circle", tint: HelixHubStained.sapphire, title: String(localized: "Refresh when HelixHub opens"),
                       detail: String(localized: "If an app has 2 days or less left, HelixHub refreshes everything as soon as it opens."),
                       isOn: $model.autoRefreshOnOpen, id: "helixhub.settings.autoRefresh")
                toggle(icon: "bell.badge", tint: HelixHubStained.sapphire, title: String(localized: "Remind me before apps expire"),
                       detail: String(localized: "A notification the day before the first app runs out."),
                       isOn: $model.expiryReminders, id: "helixhub.settings.reminders")
                Divider().overlay(.white.opacity(0.08))
                row(icon: "square.stack.3d.up", title: String(localized: "Shortcuts and Lock Screen"),
                    detail: String(localized: "In Shortcuts, Helix has \"Refresh All Apps\": add it to an automation (for example when you plug in to charge, after WireGuard's \"Set Tunnel\" turns the Helix tunnel on) and HelixHub refreshes everything in the background. Helix's widget can go on the Lock Screen too: it counts down your apps' days and has a refresh button."),
                    tint: HelixHubStained.sapphire)
                HelixHubSecondaryButton(title: String(localized: "Open Shortcuts"), icon: "square.on.square", tint: HelixHubStained.sapphire) {
                    if let url = URL(string: "shortcuts://") { UIApplication.shared.open(url) }
                }
            }
            .helixHubAppear(7)

            HelixHubSectionTitle(text: String(localized: "Appearance")).helixHubAppear(8)
            HelixHubAppearanceCard()
                .helixHubAppear(9)

            HelixHubSectionTitle(text: String(localized: "Help")).helixHubAppear(10)
            HelixHubCard(tint: HelixHubStained.amber) {
                row(icon: "lifepreserver", title: String(localized: "Something not working?"),
                    detail: String(localized: "Copy the details and paste them in Helix's Discord. They don't include your Apple Account or password."))
                HelixHubSecondaryButton(title: String(localized: "Copy details"), icon: "doc.on.doc") { model.copyDetails() }
            }
            .helixHubAppear(11)

            Text(versionText)
                .font(.system(size: 12)).foregroundStyle(.white.opacity(0.4))
                .frame(maxWidth: .infinity)
                .padding(.top, 4)
        }
        .confirmationDialog(String(localized: "Sign out of HelixHub?"), isPresented: $confirmingSignOut, titleVisibility: .visible) {
            SwiftUI.Button(String(localized: "Sign out"), role: .destructive) { model.signOut() }
        } message: {
            Text("Helix keeps working until its 7 days are up. Sign in again to refresh it.")
        }
        .confirmationDialog(String(localized: "Start the sign-in helper afresh?"), isPresented: $confirmingFix, titleVisibility: .visible) {
            SwiftUI.Button(String(localized: "Start afresh")) { model.fixSignInProblems() }
        } message: {
            Text("Only needed if signing in keeps failing. Apple may email you that a Mac signed in to your account: that's this.")
        }
        .task { await model.checkVPN() }
    }

    private var vpnIcon: String {
        switch model.vpnConnected {
        case true?: "checkmark.shield.fill"
        case false?: "exclamationmark.shield"
        case nil: "shield"
        }
    }

    private var vpnTitle: String {
        switch model.vpnConnected {
        case true?: String(localized: "VPN connected\(HelixHubLoopback.activeTunnel.map { " · " + $0.name } ?? "")")
        case false?: String(localized: "VPN not connected")
        case nil: String(localized: "Checking the VPN…")
        }
    }

    private func row(icon: String, title: String, detail: String?, tint: Color = HH.accent) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon).font(.system(size: 20, weight: .semibold)).foregroundStyle(tint).frame(width: 28)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.system(size: 16, weight: .semibold)).foregroundStyle(.white)
                if let detail {
                    Text(detail).font(.system(size: 13)).foregroundStyle(.white.opacity(0.6))
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 0)
        }
    }

    private func toggle(icon: String, tint: Color, title: String, detail: String, isOn: Binding<Bool>, id: String) -> some View {
        Toggle(isOn: isOn.animation(.easeInOut(duration: 0.3))) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: icon).font(.system(size: 20, weight: .semibold)).foregroundStyle(tint).frame(width: 28)
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).font(.system(size: 16, weight: .semibold)).foregroundStyle(.white)
                    Text(detail).font(.system(size: 13)).foregroundStyle(.white.opacity(0.6))
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .tint(tint)
        .helixHubFocusable(id, cornerRadius: 14) { isOn.wrappedValue.toggle() }
    }

    private var versionText: String {
        let hub = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"
        let helix = HelixHubHost.helixBundle?.infoDictionary?["CFBundleShortVersionString"] as? String
        return helix.map { "HelixHub · based on SideStore \(hub) · Helix \($0)" } ?? "HelixHub · based on SideStore \(hub)"
    }
}

/// Colours: follow Helix or pick a theme, an accent of your own, the moving light, and Liquid Glass.
struct HelixHubAppearanceCard: View {
    @ObservedObject private var appearance = HelixHubAppearance.shared

    /// Accents to pick from with a tap (or a controller); the colour wheel offers any other.
    private let accents: [(String, Color)] = [
        ("sapphire", HelixHubStained.sapphire), ("amethyst", HelixHubStained.amethyst), ("rose", HelixHubStained.rose),
        ("amber", HelixHubStained.amber), ("emerald", HelixHubStained.emerald), ("teal", HelixHubStained.teal),
        ("pearl", Color(white: 0.95)),
    ]

    var body: some View {
        HelixHubCard(tint: HelixHubStained.amethyst) {
            VStack(alignment: .leading, spacing: 8) {
                label(String(localized: "Theme"), String(localized: "Helix's theme, or one just for HelixHub."))
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 12) {
                        swatch(id: "helix", theme: HelixHubTheme.helix, name: String(localized: "Helix's"))
                        ForEach(HelixHubTheme.all, id: \.id) { theme in
                            swatch(id: theme.id, theme: theme, name: theme.id.capitalized)
                        }
                    }
                    .padding(.vertical, 6).padding(.horizontal, 2)
                }
            }

            VStack(alignment: .leading, spacing: 8) {
                label(String(localized: "Accent colour"), String(localized: "Buttons, highlights and the glow behind."))
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 10) {
                        accentChip(nil, name: String(localized: "Theme's"))
                        ForEach(accents, id: \.0) { accent in accentChip(accent.1, name: accent.0.capitalized) }
                        ColorPicker(String(localized: "Any colour"), selection: Binding(
                            get: { appearance.accent ?? HH.accent },
                            set: { appearance.accent = $0 }), supportsOpacity: false)
                            .labelsHidden()
                            .frame(width: 34, height: 34)
                    }
                    .padding(.vertical, 6).padding(.horizontal, 2)
                }
            }

            Divider().overlay(.white.opacity(0.08))
            toggle(icon: "sparkles", title: String(localized: "Moving light"),
                   detail: String(localized: "The colours behind drift around. Off keeps them still (and saves a little battery)."),
                   isOn: $appearance.motion, id: "helixhub.look.motion")
            toggle(icon: "drop.halffull", title: String(localized: "Liquid Glass"),
                   detail: String(localized: "Glass panels, in Helix and HelixHub. Helix picks it up next time it opens."),
                   isOn: $appearance.liquidGlass, id: "helixhub.look.glass")
            if appearance.liquidGlass {
                toggle(icon: "square.stack.3d.up.fill", title: String(localized: "Coloured panes"),
                       detail: String(localized: "Tinted glass over light in your accent colour. Off keeps the glass clear over the theme's own colours."),
                       isOn: $appearance.panes, id: "helixhub.look.panes")
            }

            if appearance.theme != "helix" || appearance.accent != nil || !appearance.panes {
                HelixHubSecondaryButton(title: String(localized: "Match Helix again"), icon: "arrow.uturn.backward") {
                    withAnimation { appearance.reset() }
                }
                .transition(.opacity)
            }
        }
    }

    private func label(_ title: String, _ detail: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.system(size: 16, weight: .semibold)).foregroundStyle(.white)
            Text(detail).font(.system(size: 13)).foregroundStyle(.white.opacity(0.6))
        }
    }

    private func swatch(id: String, theme: HelixHubTheme, name: String) -> some View {
        let picked = appearance.theme == id
        return SwiftUI.Button {
            UISelectionFeedbackGenerator().selectionChanged()
            withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) { appearance.theme = id }
        } label: {
            VStack(spacing: 6) {
                ZStack {
                    Circle().fill(LinearGradient(colors: [theme.glow, theme.ink], startPoint: .topTrailing, endPoint: .bottomLeading))
                    Circle().fill(theme.accent).frame(width: 18, height: 18).offset(x: 9, y: -9)
                    Circle().fill(theme.ready).frame(width: 9, height: 9).offset(x: -10, y: 10)
                    if id == "helix" {
                        Image(systemName: "gamecontroller.fill").font(.system(size: 11, weight: .bold)).foregroundStyle(theme.accent).offset(x: -6, y: 4)
                    }
                }
                .frame(width: 50, height: 50)
                .overlay(Circle().strokeBorder(picked ? Color.white : .white.opacity(0.15), lineWidth: picked ? 2.5 : 1))
                .scaleEffect(picked ? 1.06 : 1)
                Text(name).font(.system(size: 11.5, weight: picked ? .bold : .medium))
                    .foregroundStyle(.white.opacity(picked ? 1 : 0.65))
            }
        }
        .buttonStyle(HelixHubPressStyle())
        .accessibilityLabel(Text(name))
        .accessibilityAddTraits(picked ? .isSelected : [])
    }

    private func accentChip(_ color: Color?, name: String) -> some View {
        let picked = color.map { c in appearance.accent.map { $0.helixHubRGB.elementsEqual(c.helixHubRGB) { abs($0 - $1) < 0.01 } } ?? false }
            ?? (appearance.accent == nil)
        let shown = color ?? (HelixHubTheme.all.first { $0.id == appearance.theme } ?? HelixHubTheme.helix).accent
        return SwiftUI.Button {
            UISelectionFeedbackGenerator().selectionChanged()
            withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) { appearance.accent = color }
        } label: {
            Circle().fill(shown)
                .overlay(color == nil ? Image(systemName: "paintpalette.fill").font(.system(size: 12, weight: .bold)).foregroundStyle(HH.ink) : nil)
                .frame(width: 34, height: 34)
                .overlay(Circle().strokeBorder(picked ? Color.white : .white.opacity(0.15), lineWidth: picked ? 2.5 : 1).padding(-3))
        }
        .buttonStyle(HelixHubPressStyle())
        .accessibilityLabel(Text(name))
        .accessibilityAddTraits(picked ? .isSelected : [])
    }

    private func toggle(icon: String, title: String, detail: String, isOn: Binding<Bool>, id: String) -> some View {
        Toggle(isOn: isOn.animation(.easeInOut(duration: 0.4))) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: icon).font(.system(size: 20, weight: .semibold)).foregroundStyle(HelixHubStained.amethyst).frame(width: 28)
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).font(.system(size: 16, weight: .semibold)).foregroundStyle(.white)
                    Text(detail).font(.system(size: 13)).foregroundStyle(.white.opacity(0.6))
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .tint(HelixHubStained.amethyst)
        .helixHubFocusable(id, cornerRadius: 14) { isOn.wrappedValue.toggle() }
    }
}
