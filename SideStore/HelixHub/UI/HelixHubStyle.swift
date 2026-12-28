//
//  HelixHubStyle.swift
//  HelixHub
//
//  Helix's look, so HelixHub feels like part of Helix: the same themes (it follows the one picked in Helix),
//  the same drifting backdrop, cards, round buttons and section bar.
//

import SwiftUI

struct HelixHubTheme {
    let id: String
    let accent: Color
    let ink: Color
    let ready: Color
    let glow: Color

    /// The same table as Helix's HelixTheme.all (Helix/App/HelixTheme.swift).
    static let all: [HelixHubTheme] = [
        HelixHubTheme(id: "classic", accent: Color(red: 1.0, green: 0.94, blue: 0.84), ink: Color(red: 0.05, green: 0.045, blue: 0.04),
                      ready: Color(red: 0.32, green: 0.85, blue: 0.5), glow: Color(red: 0.55, green: 0.38, blue: 0.2)),
        HelixHubTheme(id: "midnight", accent: Color(red: 0.78, green: 0.88, blue: 1.0), ink: Color(red: 0.025, green: 0.04, blue: 0.075),
                      ready: Color(red: 0.35, green: 0.85, blue: 0.95), glow: Color(red: 0.2, green: 0.3, blue: 0.62)),
        HelixHubTheme(id: "ember", accent: Color(red: 1.0, green: 0.72, blue: 0.45), ink: Color(red: 0.07, green: 0.035, blue: 0.025),
                      ready: Color(red: 0.62, green: 0.9, blue: 0.35), glow: Color(red: 0.72, green: 0.28, blue: 0.1)),
        HelixHubTheme(id: "neon", accent: Color(red: 1.0, green: 0.55, blue: 0.88), ink: Color(red: 0.045, green: 0.025, blue: 0.07),
                      ready: Color(red: 0.3, green: 0.95, blue: 0.92), glow: Color(red: 0.55, green: 0.15, blue: 0.62)),
        HelixHubTheme(id: "arcade", accent: Color(red: 1.0, green: 0.88, blue: 0.35), ink: Color(red: 0.035, green: 0.035, blue: 0.075),
                      ready: Color(red: 0.3, green: 0.88, blue: 1.0), glow: Color(red: 0.28, green: 0.2, blue: 0.72)),
        HelixHubTheme(id: "forest", accent: Color(red: 0.76, green: 1.0, blue: 0.82), ink: Color(red: 0.025, green: 0.055, blue: 0.04),
                      ready: Color(red: 0.93, green: 0.9, blue: 0.42), glow: Color(red: 0.15, green: 0.45, blue: 0.3)),
        HelixHubTheme(id: "sakura", accent: Color(red: 1.0, green: 0.82, blue: 0.88), ink: Color(red: 0.07, green: 0.04, blue: 0.055),
                      ready: Color(red: 0.55, green: 0.9, blue: 0.62), glow: Color(red: 0.62, green: 0.3, blue: 0.42)),
        HelixHubTheme(id: "mono", accent: Color(white: 0.95), ink: Color(white: 0.035),
                      ready: Color(red: 0.72, green: 0.95, blue: 0.75), glow: Color(white: 0.35)),
    ]

    /// The theme in use: Helix's own, or the one picked in HelixHub's Appearance settings, with the accent
    /// colour picked there (if any).
    static var current: HelixHubTheme { HelixHubLook.theme }
    static var animates: Bool { HelixHubLook.animates }

    static var helix: HelixHubTheme { all.first { $0.id == HelixHubHost.helixThemeID } ?? all[0] }

    func with(accent: Color) -> HelixHubTheme {
        // The glow behind follows the accent, darker, so a custom colour lights the whole screen.
        HelixHubTheme(id: id, accent: accent, ink: ink, ready: ready, glow: accent.helixHubMix(with: ink, by: 0.45))
    }
}

/// HelixHub's Appearance settings, read where colours are drawn (kept here, not in an actor, so any view can).
enum HelixHubLook {
    static let themeKey = "helixhub.look.theme"         // "helix" (follow Helix) or a theme id
    static let accentKey = "helixhub.look.accent"       // [r, g, b], or nothing for the theme's own
    static let motionKey = "helixhub.look.motion"
    static let panesKey = "helixhub.look.panes"
    /// Liquid Glass with coloured panes behind it and tinted cards. Off: plain glass over the theme's own light.
    static var panes: Bool { UserDefaults.standard.object(forKey: panesKey) as? Bool ?? true }

    nonisolated(unsafe) private(set) static var theme = make()
    nonisolated(unsafe) private(set) static var animates = makeAnimates()

    static var themeChoice: String { UserDefaults.standard.string(forKey: themeKey) ?? "helix" }
    static var customAccent: Color? {
        guard let rgb = UserDefaults.standard.array(forKey: accentKey) as? [Double], rgb.count == 3 else { return nil }
        return Color(red: rgb[0], green: rgb[1], blue: rgb[2])
    }
    /// Off by default when the iPhone's Reduce Motion is on; the switch in Appearance always wins after that.
    static var motion: Bool {
        UserDefaults.standard.object(forKey: motionKey) as? Bool
            ?? (HelixHubHost.helixMotion && !UIAccessibility.isReduceMotionEnabled)
    }

    static func reload() {
        theme = make()
        animates = makeAnimates()
    }

    private static func make() -> HelixHubTheme {
        let choice = themeChoice
        let base = choice == "helix" ? HelixHubTheme.helix : (HelixHubTheme.all.first { $0.id == choice } ?? HelixHubTheme.helix)
        return customAccent.map(base.with(accent:)) ?? base
    }

    private static func makeAnimates() -> Bool { motion }
}

extension Color {
    /// Blends towards another colour (Color.mix needs iOS 18).
    func helixHubMix(with other: Color, by amount: Double) -> Color {
        var r1: CGFloat = 0, g1: CGFloat = 0, b1: CGFloat = 0, a1: CGFloat = 0
        var r2: CGFloat = 0, g2: CGFloat = 0, b2: CGFloat = 0, a2: CGFloat = 0
        UIColor(self).getRed(&r1, green: &g1, blue: &b1, alpha: &a1)
        UIColor(other).getRed(&r2, green: &g2, blue: &b2, alpha: &a2)
        let t = CGFloat(amount)
        return Color(red: Double(r1 + (r2 - r1) * t), green: Double(g1 + (g2 - g1) * t), blue: Double(b1 + (b2 - b1) * t))
    }

    var helixHubRGB: [Double] {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        UIColor(self).getRed(&r, green: &g, blue: &b, alpha: &a)
        return [r, g, b].map { Double(min(max($0, 0), 1)) }
    }
}

enum HH {
    static var accent: Color { HelixHubTheme.current.accent }
    static var ink: Color { HelixHubTheme.current.ink }
    static var ready: Color { HelixHubTheme.current.ready }
    static var glow: Color { HelixHubTheme.current.glow }
    static let warning = Color(red: 1.0, green: 0.72, blue: 0.3)
    static let danger = Color(red: 1.0, green: 0.42, blue: 0.42)
}

/// The slow drifting lights behind Helix, in the theme's colours.
struct HelixHubBackdrop: View {
    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !HelixHubTheme.animates)) { context in
            lights(at: HelixHubTheme.animates ? context.date.timeIntervalSinceReferenceDate : 0)
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
    }

    private func lights(at t: Double) -> some View {
        ZStack {
            HH.ink
            RadialGradient(colors: [HH.glow.opacity(0.6), .clear],
                           center: UnitPoint(x: 0.75 + 0.35 * sin(t / 2.6), y: 0.15 + 0.3 * cos(t / 3.4)), startRadius: 0, endRadius: 600)
            RadialGradient(colors: [HH.accent.opacity(0.3), .clear],
                           center: UnitPoint(x: 0.25 + 0.35 * cos(t / 3.1), y: 0.85 + 0.25 * sin(t / 2.4)), startRadius: 0, endRadius: 540)
            RadialGradient(colors: [HH.accent.helixHubMix(with: .white, by: 0.3).opacity(0.14), .clear],
                           center: UnitPoint(x: 0.5 + 0.4 * sin(t / 3.7), y: 0.5 + 0.35 * cos(t / 4.3)), startRadius: 0, endRadius: 420)
        }
    }
}

/// A frosted card, like Helix's panels.
struct HelixHubCard<Content: View>: View {
    var padding: CGFloat = 18
    /// The colour of this pane of glass (Liquid Glass only).
    var tint: Color? = nil
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 12) { content }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(padding)
            .helixHubGlass(RoundedRectangle(cornerRadius: 24, style: .continuous), tint: tint)
    }
}

struct HelixHubSectionTitle: View {
    let text: String
    var body: some View {
        Text(text.uppercased())
            .font(.system(size: 12, weight: .bold)).tracking(1.3)
            .foregroundStyle(.white.opacity(0.55))
            .padding(.horizontal, 4)
    }
}

/// Helix's main button: a bright capsule in the accent colour.
struct HelixHubPrimaryButton: View {
    let title: String
    var icon: String? = nil
    var isWorking = false
    let action: () -> Void

    var body: some View {
        SwiftUI.Button(action: action) {
            HStack(spacing: 8) {
                if isWorking {
                    ProgressView().tint(HH.ink)
                } else if let icon {
                    Image(systemName: icon).font(.system(size: 16, weight: .bold))
                }
                Text(title).font(.system(size: 17, weight: .bold))
            }
            .foregroundStyle(HH.ink)
            .frame(maxWidth: .infinity, minHeight: 52)
            .contentShape(Capsule())
            .helixHubGlass(Capsule(), tint: HH.accent, interactive: true, prominent: true)
            .shadow(color: HH.accent.opacity(0.35), radius: 12, y: 4)
        }
        .buttonStyle(HelixHubPressStyle())
        .disabled(isWorking)
    }
}

struct HelixHubSecondaryButton: View {
    let title: String
    var icon: String? = nil
    var tint: Color? = nil
    let action: () -> Void

    var body: some View {
        SwiftUI.Button(action: action) {
            HStack(spacing: 7) {
                if let icon { Image(systemName: icon).font(.system(size: 14, weight: .semibold)) }
                Text(title).font(.system(size: 15, weight: .semibold))
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 16).frame(minHeight: 40)
            .contentShape(Capsule())
            .helixHubGlass(Capsule(), tint: tint, interactive: true)
        }
        .buttonStyle(HelixHubPressStyle())
    }
}

struct HelixHubRoundButton: View {
    let icon: String
    var label: String
    let action: () -> Void

    var body: some View {
        SwiftUI.Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 38, height: 38)
                .contentShape(Circle())
                .helixHubGlass(Circle(), interactive: true)
        }
        .buttonStyle(HelixHubPressStyle())
        .accessibilityLabel(label)
    }
}


/// A rounded app icon from a UIImage or a placeholder.
struct HelixHubIcon: View {
    let image: UIImage?
    var size: CGFloat = 52

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image).resizable().scaledToFill()
            } else {
                ZStack {
                    LinearGradient(colors: [HH.glow, HH.ink], startPoint: .topLeading, endPoint: .bottomTrailing)
                    Image(systemName: "app.fill").font(.system(size: size * 0.4)).foregroundStyle(.white.opacity(0.7))
                }
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: size * 0.225, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: size * 0.225, style: .continuous).strokeBorder(.white.opacity(0.12)))
    }
}

/// Time left on a signature, counted the way people read it: a signature made just now has 7 days left, not 6.
enum HelixHubTime {
    static func daysLeft(_ expiration: Date) -> Int {
        max(0, Int((expiration.timeIntervalSinceNow / 86_400).rounded(.up)))
    }

    static func hoursLeft(_ expiration: Date) -> Int {
        max(0, Int((expiration.timeIntervalSinceNow / 3_600).rounded(.up)))
    }

    /// Under a day, hours count down instead.
    static func isLastDay(_ expiration: Date) -> Bool { expiration.timeIntervalSinceNow < 86_400 }

    /// "7 days left", "1 day left", "5 hours left", "Expired".
    static func leftText(_ expiration: Date) -> String {
        guard expiration.timeIntervalSinceNow > 0 else { return String(localized: "Expired") }
        if isLastDay(expiration) {
            let hours = hoursLeft(expiration)
            return hours == 1 ? String(localized: "1 hour left") : String(localized: "\(hours) hours left")
        }
        let days = daysLeft(expiration)
        return days == 1 ? String(localized: "1 day left") : String(localized: "\(days) days left")
    }
}

/// How long an app stays signed, as a ring that empties over the 7 days.
struct HelixHubDaysRing: View {
    let expiration: Date?
    var size: CGFloat = 92

    private var daysLeft: Double {
        guard let expiration else { return 0 }
        return max(0, expiration.timeIntervalSinceNow / 86_400)
    }

    private var color: Color {
        daysLeft >= 3 ? HH.ready : (daysLeft >= 1 ? HH.warning : HH.danger)
    }

    private var number: String {
        guard let expiration else { return "–" }
        return HelixHubTime.isLastDay(expiration) ? "\(HelixHubTime.hoursLeft(expiration))" : "\(HelixHubTime.daysLeft(expiration))"
    }

    private var unit: String {
        guard let expiration else { return String(localized: "days") }
        if HelixHubTime.isLastDay(expiration) {
            return HelixHubTime.hoursLeft(expiration) == 1 ? String(localized: "hour") : String(localized: "hours")
        }
        return HelixHubTime.daysLeft(expiration) == 1 ? String(localized: "day") : String(localized: "days")
    }

    var body: some View {
        ZStack {
            Circle().stroke(.white.opacity(0.1), lineWidth: 8)
            Circle()
                .trim(from: 0, to: min(1, daysLeft / 7))
                .stroke(color, style: StrokeStyle(lineWidth: 8, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .shadow(color: color.opacity(0.5), radius: 6)
            VStack(spacing: 0) {
                Text(number)
                    .font(.system(size: size * 0.34, weight: .heavy).monospacedDigit())
                    .foregroundStyle(.white)
                    .helixHubRollingNumber()
                Text(unit)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.6))
            }
        }
        .frame(width: size, height: size)
        .animation(.easeInOut(duration: 0.6), value: daysLeft)
    }
}
