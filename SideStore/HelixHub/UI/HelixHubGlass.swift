//
//  HelixHubGlass.swift
//  HelixHub
//
//  HelixHub's Liquid Glass look: panels of tinted "stained" glass over slowly moving colour, on iOS 26 and later
//  with Apple's own glass (glassEffect); on older systems a frosted stand-in. One switch, kept in Helix's
//  settings, turns it on for Helix and HelixHub together; with it off both keep the flat Helix look.
//

import SwiftUI
import Combine

/// The Liquid Glass switch, shared with Helix (helix.liquidGlass in Helix's settings).
@MainActor
final class HelixHubAppearance: ObservableObject {
    static let shared = HelixHubAppearance()
    @Published var liquidGlass: Bool = HelixHubHost.liquidGlass {
        didSet { HelixHubHost.liquidGlass = liquidGlass }
    }

    /// "helix" to follow Helix's theme, or one of HelixHubTheme.all.
    @Published var theme: String = HelixHubLook.themeChoice {
        didSet { UserDefaults.standard.set(theme, forKey: HelixHubLook.themeKey); changed() }
    }

    /// An accent colour of the user's own, over the theme's.
    @Published var accent: Color? = HelixHubLook.customAccent {
        didSet {
            if let accent { UserDefaults.standard.set(accent.helixHubRGB, forKey: HelixHubLook.accentKey) }
            else { UserDefaults.standard.removeObject(forKey: HelixHubLook.accentKey) }
            changed()
        }
    }

    /// The slowly moving light behind everything.
    @Published var motion: Bool = HelixHubLook.motion {
        didSet { UserDefaults.standard.set(motion, forKey: HelixHubLook.motionKey); changed() }
    }

    /// Coloured panes behind the glass (and tinted cards); off matches the theme's colours instead.
    @Published var panes: Bool = HelixHubLook.panes {
        didSet { UserDefaults.standard.set(panes, forKey: HelixHubLook.panesKey); changed() }
    }

    /// Bumped on every change, so the whole interface redraws in the new colours.
    @Published private(set) var revision = 0

    private func changed() {
        HelixHubLook.reload()
        revision += 1
    }

    /// Back to Helix's theme and colours.
    func reset() {
        theme = "helix"
        accent = nil
        UserDefaults.standard.removeObject(forKey: HelixHubLook.motionKey)
        motion = HelixHubLook.motion
        UserDefaults.standard.removeObject(forKey: HelixHubLook.panesKey)
        panes = HelixHubLook.panes
    }
}

private struct HelixHubGlassKey: EnvironmentKey { static let defaultValue = true }
extension EnvironmentValues {
    /// Liquid Glass is on (HelixHubAppearance.liquidGlass), passed down from the root view.
    var helixHubGlass: Bool {
        get { self[HelixHubGlassKey.self] }
        set { self[HelixHubGlassKey.self] = newValue }
    }
}

/// Jewel tones for the glass, picked to sit with every Helix theme.
enum HelixHubStained {
    static let sapphire = Color(red: 0.25, green: 0.47, blue: 1.0)
    static let amethyst = Color(red: 0.62, green: 0.36, blue: 1.0)
    static let emerald = Color(red: 0.18, green: 0.82, blue: 0.62)
    static let amber = Color(red: 1.0, green: 0.68, blue: 0.24)
    static let rose = Color(red: 1.0, green: 0.36, blue: 0.56)
    static let teal = Color(red: 0.2, green: 0.78, blue: 0.95)

    /// The panes behind the glass: shades of the accent colour chosen in Appearance, with the theme's glow.
    static var backdrop: [Color] {
        let a = HH.accent
        return [a, HH.glow, a.helixHubMix(with: .white, by: 0.35), a.helixHubMix(with: HH.ink, by: 0.35),
                a.helixHubMix(with: HH.glow, by: 0.5), a.helixHubMix(with: .black, by: 0.5)]
    }
}

// MARK: - Surfaces

extension View {
    /// A glass panel tinted with `tint`. Flat Helix panel when Liquid Glass is off.
    /// `prominent` tints it strongly, for the one main button on a screen.
    func helixHubGlass<S: InsettableShape>(_ shape: S, tint: Color? = nil, interactive: Bool = false, prominent: Bool = false) -> some View {
        modifier(HelixHubGlassSurface(shape: shape, rawTint: tint, interactive: interactive, prominent: prominent))
    }
}

struct HelixHubGlassSurface<S: InsettableShape>: ViewModifier {
    let shape: S
    let rawTint: Color?
    let interactive: Bool
    var prominent = false
    @Environment(\.helixHubGlass) private var glass

    /// Ordinary panels lose their colour when coloured panes are off; the main button keeps the accent.
    private var tint: Color? { prominent || HelixHubLook.panes ? rawTint : nil }

    func body(content: Content) -> some View {
        if glass {
            if #available(iOS 26.0, *) {
                content.glassEffect(glassStyle, in: shape)
            } else {
                content
                    .background((tint ?? .clear).opacity(prominent ? 0.85 : 0.22), in: shape)
                    .background(.ultraThinMaterial, in: shape)
                    .overlay(shape.strokeBorder(LinearGradient(colors: [.white.opacity(0.42), .white.opacity(0.05), (tint ?? .white).opacity(0.3)],
                                                               startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 1))
            }
        } else if prominent, let tint {
            content.background(tint, in: shape)
        } else {
            content
                .background(.ultraThinMaterial.opacity(0.7), in: shape)
                .overlay(shape.strokeBorder(.white.opacity(0.12)))
        }
    }

    @available(iOS 26.0, *)
    private var glassStyle: Glass {
        var style = Glass.regular
        if let tint { style = style.tint(tint.opacity(prominent ? 0.9 : 0.32)) }
        if interactive { style = style.interactive() }
        return style
    }
}

/// Groups glass shapes so they blend and morph into each other as they move (iOS 26+).
struct HelixHubGlassGroup<Content: View>: View {
    var spacing: CGFloat = 16
    @ViewBuilder var content: Content
    @Environment(\.helixHubGlass) private var glass

    var body: some View {
        if glass, #available(iOS 26.0, *) {
            GlassEffectContainer(spacing: spacing) { content }
        } else {
            content
        }
    }
}

// MARK: - Backdrop

/// The colour behind everything. With Liquid Glass: slow-moving stained-glass panes of colour for the glass to
/// bend; without: Helix's drifting lights.
struct HelixHubStainedBackdrop: View {
    @Environment(\.helixHubGlass) private var glass

    var body: some View {
        if glass, HelixHubLook.panes {
            TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !HelixHubTheme.animates)) { context in
                panes(at: HelixHubTheme.animates ? context.date.timeIntervalSinceReferenceDate : 0)
            }
            .ignoresSafeArea()
            .allowsHitTesting(false)
        } else {
            HelixHubBackdrop()
        }
    }

    private func panes(at t: Double) -> some View {
        let colors = HelixHubStained.backdrop
        return ZStack {
            HH.ink
            if #available(iOS 18.0, *) {
                MeshGradient(width: 3, height: 3, points: [
                    [0, 0], [Float(0.5 + 0.2 * sin(t / 3.3)), 0], [1, 0],
                    [0, Float(0.5 + 0.2 * cos(t / 3.9))],
                    [Float(0.5 + 0.28 * sin(t / 2.7)), Float(0.5 + 0.26 * cos(t / 3.1))],
                    [1, Float(0.5 + 0.2 * sin(t / 4.1))],
                    [0, 1], [Float(0.5 + 0.22 * cos(t / 3.6)), 1], [1, 1],
                ], colors: [
                    colors[0].opacity(0.75), HH.ink, colors[1].opacity(0.55),
                    HH.ink, colors[2].opacity(0.4), HH.ink,
                    colors[3].opacity(0.5), HH.ink, colors[4].opacity(0.45),
                ])
                .opacity(0.8)
            }
            ForEach(0..<2, id: \.self) { i in
                let phase = Double(i) * 2.4
                Circle()
                    .fill((i == 0 ? colors[0] : colors[4]).opacity(0.4))
                    .frame(width: 300, height: 300)
                    .blur(radius: 80)
                    .offset(x: 150 * sin(t / (2.8 + Double(i)) + phase), y: 240 * cos(t / (3.4 + Double(i)) + phase))
            }
            LinearGradient(colors: [.clear, HH.ink.opacity(0.55)], startPoint: .top, endPoint: .bottom)
        }
    }
}

// MARK: - Motion

extension View {
    /// Fades and floats in, `order` steps after the screen appears, for a staggered entrance.
    func helixHubAppear(_ order: Int = 0) -> some View { modifier(HelixHubAppear(order: order)) }

    /// A gentle bounce on an SF Symbol whenever `value` changes (iOS 17+).
    @ViewBuilder func helixHubBounce<V: Equatable>(_ value: V) -> some View {
        if #available(iOS 17.0, *) { symbolEffect(.bounce, value: value) } else { self }
    }

    /// Numbers roll rather than jump (iOS 16+).
    @ViewBuilder func helixHubRollingNumber() -> some View {
        if #available(iOS 16.0, *) { contentTransition(.numericText()) } else { self }
    }
}

struct HelixHubAppear: ViewModifier {
    let order: Int
    @State private var shown = false

    func body(content: Content) -> some View {
        content
            .opacity(shown ? 1 : 0)
            .offset(y: shown ? 0 : 18)
            .scaleEffect(shown ? 1 : 0.97)
            .onAppear {
                guard !shown else { return }
                guard HelixHubTheme.animates else { shown = true; return }
                withAnimation(.spring(response: 0.55, dampingFraction: 0.82).delay(0.06 * Double(order))) { shown = true }
            }
    }
}

/// A soft breathing glow, for things that are working.
struct HelixHubPulse: ViewModifier {
    var active: Bool
    var color: Color
    @State private var on = false

    func body(content: Content) -> some View {
        content
            .shadow(color: color.opacity(active ? (on ? 0.7 : 0.15) : 0), radius: on ? 14 : 4)
            .onAppear { animate() }
            .onChange(of: active) { _ in animate() }
    }

    private func animate() {
        guard active, HelixHubTheme.animates else { on = false; return }
        withAnimation(.easeInOut(duration: 1.1).repeatForever(autoreverses: true)) { on = true }
    }
}
