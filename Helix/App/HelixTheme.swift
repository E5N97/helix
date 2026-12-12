//
//  HelixTheme.swift
//  Helix
//
//  Colour themes (Settings → Theme) and the motion switch. Helix.cream / .ink / .ready read the
//  current theme, and SwiftUI's observation redraws every view that used them when it changes,
//  so a new theme applies at once, with nothing reset.
//

import SwiftUI
import Observation
import UIKit

struct HelixTheme: Identifiable, Equatable {
    let id: String
    let name: String
    /// Highlights, buttons, selection and the wordmark (Helix.cream).
    let accent: Color
    /// The background (Helix.ink).
    let ink: Color
    /// "Ready to play" and running (Helix.ready).
    let ready: Color
    /// The warm light in the backdrop.
    let glow: Color

    static let all: [HelixTheme] = [
        HelixTheme(id: "classic", name: String(localized: "Classic"),
                   accent: Color(red: 1.0, green: 0.94, blue: 0.84), ink: Color(red: 0.05, green: 0.045, blue: 0.04),
                   ready: Color(red: 0.32, green: 0.85, blue: 0.5), glow: Color(red: 0.55, green: 0.38, blue: 0.2)),
        HelixTheme(id: "midnight", name: String(localized: "Midnight"),
                   accent: Color(red: 0.78, green: 0.88, blue: 1.0), ink: Color(red: 0.025, green: 0.04, blue: 0.075),
                   ready: Color(red: 0.35, green: 0.85, blue: 0.95), glow: Color(red: 0.2, green: 0.3, blue: 0.62)),
        HelixTheme(id: "ember", name: String(localized: "Ember"),
                   accent: Color(red: 1.0, green: 0.72, blue: 0.45), ink: Color(red: 0.07, green: 0.035, blue: 0.025),
                   ready: Color(red: 0.62, green: 0.9, blue: 0.35), glow: Color(red: 0.72, green: 0.28, blue: 0.1)),
        HelixTheme(id: "neon", name: String(localized: "Neon"),
                   accent: Color(red: 1.0, green: 0.55, blue: 0.88), ink: Color(red: 0.045, green: 0.025, blue: 0.07),
                   ready: Color(red: 0.3, green: 0.95, blue: 0.92), glow: Color(red: 0.55, green: 0.15, blue: 0.62)),
        HelixTheme(id: "arcade", name: String(localized: "Arcade"),
                   accent: Color(red: 1.0, green: 0.88, blue: 0.35), ink: Color(red: 0.035, green: 0.035, blue: 0.075),
                   ready: Color(red: 0.3, green: 0.88, blue: 1.0), glow: Color(red: 0.28, green: 0.2, blue: 0.72)),
        HelixTheme(id: "forest", name: String(localized: "Forest"),
                   accent: Color(red: 0.76, green: 1.0, blue: 0.82), ink: Color(red: 0.025, green: 0.055, blue: 0.04),
                   ready: Color(red: 0.93, green: 0.9, blue: 0.42), glow: Color(red: 0.15, green: 0.45, blue: 0.3)),
        HelixTheme(id: "sakura", name: String(localized: "Sakura"),
                   accent: Color(red: 1.0, green: 0.82, blue: 0.88), ink: Color(red: 0.07, green: 0.04, blue: 0.055),
                   ready: Color(red: 0.55, green: 0.9, blue: 0.62), glow: Color(red: 0.62, green: 0.3, blue: 0.42)),
        HelixTheme(id: "mono", name: String(localized: "Mono"),
                   accent: Color(white: 0.95), ink: Color(white: 0.035),
                   ready: Color(red: 0.72, green: 0.95, blue: 0.75), glow: Color(white: 0.35)),
    ]

    static func named(_ id: String?) -> HelixTheme { all.first { $0.id == id } ?? all[0] }
}

@Observable
final class HelixThemeStore {
    static let shared = HelixThemeStore()
    private static let themeKey = "helix.theme"
    private static let motionKey = "helix.motion"

    private(set) var current = HelixTheme.named(UserDefaults.standard.string(forKey: HelixThemeStore.themeKey))
    /// Animated backgrounds, light sweeps and floating cartridges (Settings → Theme).
    private(set) var motion = UserDefaults.standard.object(forKey: HelixThemeStore.motionKey) as? Bool ?? true

    /// Motion is on, and iOS isn't asking for less of it (Reduce Motion, Low Power Mode).
    var animates: Bool {
        motion && !UIAccessibility.isReduceMotionEnabled && !ProcessInfo.processInfo.isLowPowerModeEnabled
    }

    func select(_ theme: HelixTheme) {
        current = theme
        UserDefaults.standard.set(theme.id, forKey: Self.themeKey)
    }

    func setMotion(_ on: Bool) {
        motion = on
        UserDefaults.standard.set(on, forKey: Self.motionKey)
    }
}

// MARK: - Settings

/// Settings → Theme: a row of live previews, and the motion switch.
struct HelixThemeSection: View {
    private var store = HelixThemeStore.shared
    @AppStorage(HelixLandscapeStyle.key) private var landscapeStyle = HelixLandscapeStyle.console.rawValue

    var body: some View {
        Section {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 14) {
                    ForEach(HelixTheme.all) { theme in
                        Button {
                            UISelectionFeedbackGenerator().selectionChanged()
                            withAnimation(.easeInOut(duration: 0.4)) { store.select(theme) }
                        } label: {
                            HelixThemeSwatch(theme: theme, selected: theme.id == store.current.id)
                        }
                        .buttonStyle(HelixPressStyle())
                        .helixFocusable("theme." + theme.id, .button {
                            UISelectionFeedbackGenerator().selectionChanged()
                            withAnimation(.easeInOut(duration: 0.4)) { store.select(theme) }
                        })
                    }
                }
                .padding(.vertical, 6)
            }
            .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))
            Toggle("Motion effects", isOn: Binding(get: { store.motion }, set: { store.setMotion($0) }))
                .helixFocusable("motion", .toggle(Binding(get: { store.motion }, set: { store.setMotion($0) })))
            Picker("Landscape Library", selection: Binding(get: { HelixLandscapeStyle.resolved(landscapeStyle).rawValue }, set: { landscapeStyle = $0 })) {
                ForEach(HelixLandscapeStyle.offered, id: \.rawValue) { Text($0.title).tag($0.rawValue) }
            }
            .helixFocusable("landscapeLibrary", .cycling(HelixLandscapeStyle.offered.map(\.rawValue), get: { HelixLandscapeStyle.resolved(landscapeStyle).rawValue }, set: { landscapeStyle = $0 }))
        } header: {
            Text("Theme")
        } footer: {
            Text("Motion effects are the moving backgrounds, light sweeps and floating cartridges. They pause by themselves when Reduce Motion or Low Power Mode is on.")
                + Text(UIDevice.current.userInterfaceIdiom == .pad
                       ? String(localized: " Landscape Library: Console has a row of games along the top; Cartridges has the cartridge shelf.")
                       : String(localized: " Landscape Library: Console has a row of games along the top; Cartridges has the cartridge shelf; Classic is the original Cover Flow."))
        }
        .listRowBackground(Helix.panel)
    }
}

/// A tiny Helix screen in the theme's colours: the backdrop, a "ready" light, a game and a Play button.
private struct HelixThemeSwatch: View {
    let theme: HelixTheme
    let selected: Bool

    var body: some View {
        VStack(spacing: 7) {
            ZStack(alignment: .bottomLeading) {
                theme.ink
                RadialGradient(colors: [theme.glow.opacity(0.7), .clear], center: .topTrailing, startRadius: 0, endRadius: 90)
                VStack(alignment: .leading, spacing: 5) {
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .fill(LinearGradient(colors: [theme.accent.opacity(0.9), theme.glow], startPoint: .topLeading, endPoint: .bottomTrailing))
                        .frame(width: 26, height: 26)
                    HStack(spacing: 3) {
                        Circle().fill(theme.ready).frame(width: 4, height: 4)
                        Capsule().fill(theme.ready.opacity(0.8)).frame(width: 22, height: 3)
                    }
                    Capsule().fill(theme.accent).frame(width: 34, height: 10)
                }
                .padding(9)
            }
            .frame(width: 76, height: 92)
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(selected ? theme.accent : .white.opacity(0.12), lineWidth: selected ? 2.5 : 1)
            }
            .overlay(alignment: .topTrailing) {
                if selected {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 16, weight: .bold))
                        .foregroundStyle(theme.ink, theme.accent)
                        .padding(5)
                        .transition(.scale.combined(with: .opacity))
                }
            }
            .shadow(color: selected ? theme.accent.opacity(0.35) : .clear, radius: 10)
            Text(theme.name)
                .font(.system(size: 12, weight: selected ? .bold : .medium))
                .foregroundStyle(selected ? theme.accent : .white.opacity(0.7))
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(theme.name)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

// MARK: - Motion

/// A soft band of light that sweeps across whatever it overlays every few seconds.
/// Shows nothing while motion is off.
struct HelixSweep: View {
    var active = true
    var strength = 0.32
    var pause = 2.4

    var body: some View {
        let on = active && HelixThemeStore.shared.animates
        GeometryReader { g in
            if on {
                Rectangle()
                    .fill(LinearGradient(colors: [.clear, .white.opacity(strength), .clear], startPoint: .leading, endPoint: .trailing))
                    .frame(width: max(g.size.width * 0.45, 30), height: g.size.height * 1.8 + 40)
                    .rotationEffect(.degrees(18))
                    .phaseAnimator([false, true]) { band, crossed in
                        band.offset(x: crossed ? g.size.width * 1.2 : -g.size.width * 0.75 - 40, y: -g.size.height * 0.4 - 20)
                    } animation: { crossed in
                        crossed ? .easeInOut(duration: 1.1).delay(pause) : nil
                    }
            }
        }
        .clipped()
        .allowsHitTesting(false)
    }
}
