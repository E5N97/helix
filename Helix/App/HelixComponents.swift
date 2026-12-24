//
//  HelixComponents.swift
//  Helix
//
//  The console look, ported from Prism's ConsoleViews: glow backdrop, full-bleed
//  hero that follows the selection, shelves of tiles, Cover Flow in landscape,
//  and a slide-in card with the app's settings.
//

import SwiftUI
import PhotosUI
import UniformTypeIdentifiers

enum Helix {
    // From the theme picked in Settings → Theme (HelixTheme.swift). Views that use these redraw when it changes.
    static var cream: Color { HelixThemeStore.shared.current.accent }
    static var ink: Color { HelixThemeStore.shared.current.ink }
    static let panel = Color.white.opacity(0.07)
    static var ready: Color { HelixThemeStore.shared.current.ready }

    static func caption(_ text: String) -> some View {
        Text(text.uppercased())
            .font(.system(size: 11, weight: .semibold))
            .tracking(1.6)
            .foregroundStyle(.white.opacity(0.62))
    }
}

extension Text {
    /// Section header in the console style: small, tracked, upper case.
    func helixHeader() -> some View {
        self.font(.system(size: 11, weight: .semibold))
            .tracking(1.6)
            .foregroundStyle(.white.opacity(0.62))
            .textCase(.uppercase)
    }
}

enum HelixSafe {
    /// The window's safe-area inset on the trailing side: non-zero in landscape next to the notch.
    static var trailing: CGFloat {
        (UIApplication.shared.connectedScenes.first as? UIWindowScene)?.windows.first(where: \.isKeyWindow)?.safeAreaInsets.right ?? 0
    }
}

/// Helix's springy press, and reachable with a controller or keyboard inside a focus scope.
struct HelixPressStyle: PrimitiveButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        HelixAutoFocus(content: Button(role: configuration.role, action: configuration.trigger) { configuration.label }
                        .buttonStyle(HelixPressVisual()),
                       kind: .button(configuration.trigger))
    }
}

private struct HelixPressVisual: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.94 : 1)
            .opacity(configuration.isPressed ? 0.85 : 1)
            // Quick in, springy out, like a real button.
            .animation(configuration.isPressed ? .easeOut(duration: 0.1) : .spring(response: 0.3, dampingFraction: 0.5),
                       value: configuration.isPressed)
    }
}

/// Remembers when each app was last launched from Helix (for the Recent shelf).
enum HelixRecents {
    private static let key = "helix.lastLaunched.v1"

    static func all() -> [String: Date] {
        (UserDefaults.standard.dictionary(forKey: key) as? [String: Date]) ?? [:]
    }

    static func mark(_ bundleId: String) {
        var d = all()
        d[bundleId] = Date()
        UserDefaults.standard.set(d, forKey: key)
    }
}

/// LiveContainer's own icon has a border and mask baked in (a pale ring on a dark
/// page), so Helix generates a plain copy and rounds the corners itself.
///
/// It's rendered at 9x the Home Screen's 60 pt (540 px), not at the screen's scale (120-180 px),
/// because Cover Flow shows icons at up to ~420 px on iPad; apps ship a 1024 px original.
enum HelixIcons {
    /// Bump the file name when the render size changes, so older, smaller copies get replaced.
    private static let fileName = "HelixIcon-540.png"
    private static let renderScale: CGFloat = 9

    private static var memory: [String: UIImage] = [:]

    static func icon(for info: LCAppInfo) -> UIImage {
        if let cover = HelixCovers.image(for: HelixCovers.key(info)) { return cover }
        guard let bundle = info.bundlePath() else { return info.iconIsDarkIcon(false) ?? UIImage() }
        let folder = URL(fileURLWithPath: bundle)
        let file = folder.appendingPathComponent(fileName)
        // An update replaces the app's folder, taking the saved icon with it: then make it again from the new app.
        if let cached = memory[bundle], FileManager.default.fileExists(atPath: file.path) { return cached }
        if let data = try? Data(contentsOf: file), let image = UIImage(data: data) {
            memory[bundle] = image
            return image
        }
        let generated = UIImage.generateIcon(forBundleURL: folder, style: .Light, hasBorder: false, scale: renderScale)
        if let generated, generated.cgImage != nil {
            try? generated.pngData()?.write(to: file)
            try? FileManager.default.removeItem(at: folder.appendingPathComponent("HelixIcon.png"))
            memory[bundle] = generated
            return generated
        }
        return info.iconIsDarkIcon(false) ?? UIImage()
    }
}

extension LCAppModel {
    /// Unique per install. Two copies of the same app share a bundle ID, so key on the folder instead.
    var helixId: String { appInfo.relativeBundlePath ?? appInfo.bundleIdentifier() ?? appInfo.displayName() }
    var helixBundleId: String { appInfo.bundleIdentifier() ?? "" }
    var helixIcon: UIImage { HelixIcons.icon(for: appInfo) }
    var helixName: String { appInfo.displayName() ?? String(localized: "App") }
}

/// Bundle IDs installed more than once, so copies can be told apart on tiles and cards.
@MainActor
final class HelixDuplicates: ObservableObject {
    static let shared = HelixDuplicates()
    @Published private(set) var ids: Set<String> = []

    func update(_ apps: [HelixGame]) {
        var seen: [String: Int] = [:]
        for app in apps where !app.bundleId.isEmpty { seen[app.bundleId, default: 0] += 1 }
        let next = Set(seen.filter { $0.value > 1 }.keys)
        if next != ids { ids = next }
    }

    /// Short label like "v1.2 · installed 3 Nov" for a duplicate, nil otherwise.
    func label(for app: HelixGame) -> String? {
        guard ids.contains(app.bundleId) else { return nil }
        var parts: [String] = []
        if let v = app.version, !v.isEmpty { parts.append("v\(v)") }
        if let d = app.installedOn {
            parts.append("added " + d.formatted(.dateTime.day().month(.abbreviated)))
        }
        return parts.isEmpty ? String(localized: "Copy") : parts.joined(separator: " · ")
    }
}

// MARK: - Top bar

struct HelixRoundLabel: View {
    let icon: String
    var body: some View {
        Image(systemName: icon)
            .font(.system(size: 15, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: 38, height: 38)
            .helixGlass(Circle()) {
                Circle().fill(.black.opacity(0.45)).overlay(Circle().strokeBorder(.white.opacity(0.14)))
            }
    }
}

struct HelixRoundButton: View {
    let icon: String
    let action: () -> Void
    var body: some View {
        Button(action: action) { HelixRoundLabel(icon: icon) }
            .buttonStyle(HelixPressStyle())
    }
}

struct HelixSectionBar: View {
    @Binding var tab: LCTabIdentifier
    @Namespace private var ns
    /// A finger is on the bar: the pill grows into a lens over the option under it.
    @State private var pressing = false
    /// The section under the finger while it slides along the bar.
    @State private var hovered: LCTabIdentifier?
    @State private var frames: [LCTabIdentifier: CGRect] = [:]

    private static let items: [(LCTabIdentifier, String)] = [
        (.library, String(localized: "Library")), (.settings, String(localized: "Settings"))
    ]

    var body: some View {
        if HelixGlass.isOn { glassBar } else { flatBar }
    }

    /// Liquid Glass: the sections in a small glass capsule with a tinted pill on the open one. Slide a finger along
    /// it to switch; holding magnifies the option under the finger, like Apple's tab bars.
    private var glassBar: some View {
        HStack {
            HStack(spacing: 1) {
                ForEach(Self.items, id: \.0) { item in
                    let lit = (hovered ?? tab) == item.0
                    // Never "Settin…": each label keeps its full width, sized for bold so it doesn't jump when picked.
                    ZStack {
                        Text(item.1).font(.system(size: 12, weight: .bold)).hidden()
                        Text(item.1)
                            .font(.system(size: 12, weight: lit ? .bold : .medium))
                            .foregroundStyle(lit ? .white : .white.opacity(0.65))
                    }
                        .lineLimit(1)
                        .fixedSize()
                        .scaleEffect(pressing && lit ? 1.14 : 1)
                        .padding(.horizontal, 11).frame(minHeight: 25)
                        .background {
                            if lit {
                                Capsule()
                                    .fill(LinearGradient(colors: [Helix.cream.opacity(pressing ? 0.28 : 0.42), HelixGlass.amethyst.opacity(pressing ? 0.2 : 0.3)],
                                                         startPoint: .topLeading, endPoint: .bottomTrailing))
                                    .overlay(Capsule().strokeBorder(.white.opacity(pressing ? 0.45 : 0.25), lineWidth: pressing ? 1.2 : 1))
                                    .shadow(color: Helix.cream.opacity(0.3), radius: pressing ? 10 : 6)
                                    .matchedGeometryEffect(id: "pill", in: ns)
                                    .scaleEffect(x: pressing ? 1.1 : 1, y: pressing ? 1.34 : 1)
                            }
                        }
                        .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("helixSections")) } action: { frames[item.0] = $0 }
                        .accessibilityElement()
                        .accessibilityLabel(Text(item.1))
                        .accessibilityAddTraits(tab == item.0 ? [.isButton, .isSelected] : .isButton)
                        .accessibilityAction { select(item.0) }
                }
            }
            .padding(2.5)
            .coordinateSpace(.named("helixSections"))
            .contentShape(Capsule())
            .gesture(
                DragGesture(minimumDistance: 0, coordinateSpace: .named("helixSections"))
                    .onChanged { value in
                        if !pressing { withAnimation(.spring(response: 0.28, dampingFraction: 0.68)) { pressing = true } }
                        let under = frames.min { abs($0.value.midX - value.location.x) < abs($1.value.midX - value.location.x) }?.key
                        if let under, under != hovered {
                            if hovered != nil { UISelectionFeedbackGenerator().selectionChanged() }
                            withAnimation(.spring(response: 0.3, dampingFraction: 0.75)) { hovered = under }
                        }
                    }
                    .onEnded { _ in
                        let target = hovered
                        withAnimation(.spring(response: 0.36, dampingFraction: 0.72)) { pressing = false; hovered = nil }
                        if let target { select(target) }
                    }
            )
            .glassEffect(.regular.interactive(), in: Capsule())
            Spacer(minLength: 0)
        }
    }

    private func select(_ section: LCTabIdentifier) {
        guard tab != section else { return }
        UISelectionFeedbackGenerator().selectionChanged()
        withAnimation(.spring(response: 0.4, dampingFraction: 0.78)) { tab = section }
    }

    private var flatBar: some View {
        HStack(spacing: 22) {
            ForEach(Self.items, id: \.0) { item in
                Button {
                    UISelectionFeedbackGenerator().selectionChanged()
                    withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) { tab = item.0 }
                } label: {
                    VStack(spacing: 5) {
                        Text(item.1)
                            .font(.system(size: 15, weight: tab == item.0 ? .bold : .medium))
                            .foregroundStyle(tab == item.0 ? Helix.cream : .white.opacity(0.6))
                        Capsule().fill(tab == item.0 ? Helix.cream : .clear).frame(height: 2)
                            .shadow(color: tab == item.0 ? Helix.cream.opacity(0.7) : .clear, radius: 5)
                            .matchedGeometryEffect(id: tab == item.0 ? "bar" : item.1, in: ns)
                    }
                    .fixedSize()
                    .shadow(color: .black.opacity(0.6), radius: 6)
                    // A bigger target than the word itself, without changing the layout.
                    .padding(.vertical, 10).padding(.horizontal, 8)
                    .contentShape(Rectangle())
                    .padding(.vertical, -10).padding(.horizontal, -8)
                }
                .buttonStyle(HelixPlainStyle())
            }
            Spacer(minLength: 0)
        }
    }
}

struct HelixTopBar<Actions: View>: View {
    @Binding var tab: LCTabIdentifier
    @ViewBuilder var actions: Actions

    var body: some View {
        VStack(spacing: 10) {
            HStack(spacing: 10) {
                Text("HELIX").font(.system(size: 15, weight: .heavy)).tracking(3).foregroundStyle(Helix.cream)
                    .overlay {
                        HelixSweep(strength: 0.9, pause: 6)
                            .mask { Text("HELIX").font(.system(size: 15, weight: .heavy)).tracking(3) }
                    }
                    .shadow(color: Helix.cream.opacity(0.35), radius: 8)
                HelixDeviceBadge().padding(.leading, 6)
                Spacer()
                actions
            }
            // As tall as the Library's round buttons, so HELIX sits at the same height on every page.
            .frame(minHeight: 38)
            HelixSectionBar(tab: $tab)
        }
        .padding(.horizontal, 18)
        // L1 / R1 switch tabs; the header stays out of controller focus so Up scrolls the list instead.
        .environment(\.helixFocusManaged, true)
        // Taps that miss a button stop here instead of reaching the artwork behind the header.
        .background {
            Rectangle().fill(.clear).contentShape(Rectangle()).onTapGesture {}
                .padding(.bottom, -14)
        }
    }
}

/// Install and update progress, in the console style: what's happening, a real percentage when Helix knows it,
/// a moving bar when it doesn't, then a clear finish.
struct HelixInstallHUD: View {
    let title: String
    let stage: String
    let progress: Double
    let determinate: Bool
    let result: (ok: Bool, text: String)?
    @State private var sweep = false

    var body: some View {
        HStack(spacing: 14) {
            ZStack {
                if let result {
                    Image(systemName: result.ok ? "checkmark.circle.fill" : "xmark.octagon.fill")
                        .font(.system(size: 26)).foregroundStyle(result.ok ? Helix.ready : .red)
                        .symbolEffect(.bounce, value: result.text)
                        .transition(.scale(scale: 0.4).combined(with: .opacity))
                        .transition(.scale.combined(with: .opacity))
                } else if determinate {
                    Text("\(Int((progress * 100).rounded()))%").font(.system(size: 13, weight: .bold).monospacedDigit()).foregroundStyle(.white)
                } else {
                    ProgressView().tint(Helix.cream)
                }
            }
            .frame(width: 44)
            VStack(alignment: .leading, spacing: 7) {
                Text(result?.text ?? title).font(.system(size: 15, weight: .semibold)).foregroundStyle(.white).lineLimit(1)
                if result == nil {
                    GeometryReader { g in
                        ZStack(alignment: .leading) {
                            Capsule().fill(.white.opacity(0.12))
                            if determinate {
                                Capsule().fill(Helix.cream).frame(width: max(6, g.size.width * min(1, max(0, progress))))
                                    .animation(.easeOut(duration: 0.25), value: progress)
                            } else {
                                Capsule().fill(Helix.cream.opacity(0.85)).frame(width: g.size.width * 0.3)
                                    .offset(x: sweep ? g.size.width * 0.7 : 0)
                                    .animation(.easeInOut(duration: 0.9).repeatForever(autoreverses: true), value: sweep)
                            }
                        }
                        .clipShape(Capsule())
                    }
                    .frame(height: 6)
                    Text(stage).font(.caption).foregroundStyle(.white.opacity(0.6))
                }
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 14)
        .background(.black.opacity(0.72), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(.white.opacity(0.1)))
        .shadow(color: .black.opacity(0.5), radius: 20, y: 8)
        .onAppear { sweep = true }
    }
}

// MARK: - Backdrop and hero

struct HelixBackdrop: View {
    let seed: String

    private var hue: Double {
        Double(seed.unicodeScalars.reduce(UInt32(7)) { ($0 &* 31) &+ $1.value } % 360) / 360
    }

    var body: some View {
        let animates = HelixThemeStore.shared.animates
        // With motion on, each light drifts on its own slow loop, so the background breathes without
        // drawing the eye. 20 redraws a second is plenty for something this slow.
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !animates)) { context in
            lights(at: animates ? context.date.timeIntervalSinceReferenceDate : 0)
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .animation(.easeInOut(duration: 0.7), value: seed)
    }

    private func lights(at t: Double) -> some View {
        let second = (hue + 0.12).truncatingRemainder(dividingBy: 1)
        let theme = HelixThemeStore.shared.current
        return ZStack {
            Helix.ink
            RadialGradient(colors: [Color(hue: hue, saturation: 0.6, brightness: 0.5).opacity(0.75), .clear],
                           center: UnitPoint(x: 0.9 + 0.22 * sin(t / 5), y: 0.08 + 0.16 * cos(t / 6.5)), startRadius: 0, endRadius: 640)
            RadialGradient(colors: [Color(hue: second, saturation: 0.55, brightness: 0.42).opacity(0.5), .clear],
                           center: UnitPoint(x: 0.1 + 0.22 * cos(t / 6), y: 0.92 + 0.14 * sin(t / 4.5)), startRadius: 0, endRadius: 600)
            RadialGradient(colors: [theme.glow.opacity(0.28), .clear],
                           center: UnitPoint(x: 0.5 + 0.3 * sin(t / 7), y: 0.5 + 0.24 * cos(t / 8)), startRadius: 0, endRadius: 460)
            HelixAmbience(t: t, accent: theme.accent, glow: theme.glow)
        }
    }
}

/// Ambient life behind Helix: a few large soft orbs in the theme's colours drifting on slow loops,
/// and fine dust rising and twinkling. Drawn in one Canvas, so it's cheap.
struct HelixAmbience: View {
    let t: Double
    let accent: Color
    let glow: Color

    var body: some View {
        Canvas { ctx, size in
            let w = size.width, h = size.height
            // Orbs: big, faint, each on its own figure-of-eight.
            for i in 0..<5 {
                let k = Double(i)
                let x = w * (0.5 + 0.42 * sin(t / (9 + k * 2.3) + k * 1.7))
                let y = h * (0.5 + 0.38 * sin(t / (7 + k * 1.9) * 2 + k))
                let r = min(w, h) * (0.18 + 0.06 * k.truncatingRemainder(dividingBy: 3))
                let color = i % 2 == 0 ? glow : accent
                ctx.fill(Path(ellipseIn: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2)),
                         with: .radialGradient(Gradient(colors: [color.opacity(0.18), color.opacity(0)]),
                                               center: CGPoint(x: x, y: y), startRadius: 0, endRadius: r))
            }
            // Dust: rises slowly, sways, wraps round, and twinkles.
            for i in 0..<34 {
                let seed = Double(i) * 12.9898
                let rx = (sin(seed) * 43758.5453).truncatingRemainder(dividingBy: 1)
                let ry = (sin(seed * 1.7) * 23421.631).truncatingRemainder(dividingBy: 1)
                let speed = 8 + 14 * abs(ry)
                let x = w * abs(rx) + 18 * sin(t / 3 + seed)
                let rise = (h * abs(ry) - t * speed).truncatingRemainder(dividingBy: h + 20)
                let y = rise < 0 ? rise + h + 20 : rise
                let twinkle = 0.25 + 0.75 * (0.5 + 0.5 * sin(t * (1.2 + abs(rx)) + seed))
                let d = 1.8 + 2.6 * abs(rx * ry)
                ctx.fill(Path(ellipseIn: CGRect(x: x, y: y, width: d, height: d)), with: .color(accent.opacity(0.5 * twinkle)))
            }
        }
        .blendMode(.plusLighter)
        .allowsHitTesting(false)
    }
}

/// The selected app, full bleed: its icon blown up and blurred as key art, the
/// crisp icon on top, and the title, status and Play at the bottom.
struct HelixHero: View {
    @ObservedObject var app: HelixGame
    @Environment(\.horizontalSizeClass) private var sizeClass
    private var heroHeight: CGFloat { sizeClass == .regular ? 560 : 470 }
    private var iconSize: CGFloat { sizeClass == .regular ? 180 : 138 }   // cartridge width
    @ObservedObject private var stats = HelixStats.shared
    var topInset: CGFloat = 0
    let onPlay: () -> Void

    private var subline: String { Self.subline(app, stats) }

    static func subline(_ app: HelixGame, _ stats: HelixStats) -> String {
        var parts: [String] = []
        if let v = app.version { parts.append("v\(v)") }
        if let size = stats.sizes[app.id], size.total > 0 { parts.append(HelixStats.bytes(size.total)) }
        if let ago = HelixStats.ago(app.lastLaunched) { parts.append(String(localized: "played \(ago)")) }
        else { parts.append(String(localized: "not played yet")) }
        return parts.joined(separator: " · ")
    }

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            ZStack {
                Color.clear
                    .overlay {
                        Image(uiImage: app.icon)
                            .resizable().scaledToFill()
                            .blur(radius: 38)
                            .saturation(1.25)
                            .opacity(0.62)
                    }
                    .clipped()
                HelixCartridge(app: app, width: iconSize, selected: false)
                    .modifier(HelixCartridgeFloat(active: true))
                    .modifier(HelixDropEffect(id: app.id, distance: 90))
                    .offset(y: -14 + topInset * 0.3)
            }
            .id(app.id)
            .transition(.opacity)
            .frame(height: heroHeight + topInset).frame(maxWidth: .infinity)
            .clipped()
            .mask(LinearGradient(stops: [.init(color: .black, location: 0), .init(color: .black, location: 0.5),
                                         .init(color: .clear, location: 0.98)], startPoint: .top, endPoint: .bottom))

            LinearGradient(colors: [.black.opacity(0.55), .clear], startPoint: .top, endPoint: .init(x: 0.5, y: 0.3))
                .allowsHitTesting(false)

            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    Circle().fill(Helix.ready).frame(width: 7, height: 7)
                    Text(app.isRunning ? "RUNNING" : String(localized: "READY TO PLAY"))
                        .font(.system(size: 11, weight: .bold)).tracking(1.4).foregroundStyle(Helix.ready)
                }
                Text(app.name).font(.system(size: 30, weight: .bold)).foregroundStyle(.white).lineLimit(2)
                Text(subline)
                    .font(.footnote).foregroundStyle(.white.opacity(0.65)).lineLimit(1)
                Button(action: onPlay) {
                    Label(app.isRunning ? "Resume" : "Play", systemImage: "play.fill")
                        .font(.system(size: 16, weight: .semibold))
                        .padding(.horizontal, 30).frame(height: 44)
                }
                .buttonStyle(HelixPressStyle())
                .foregroundStyle(Helix.ink)
                .background(Helix.cream, in: Capsule())
                .overlay { HelixSweep(strength: 0.55, pause: 3.5).clipShape(Capsule()) }
                .shadow(color: Helix.cream.opacity(0.35), radius: 14, y: 4)
                .padding(.top, 4)
            }
            .padding(.horizontal, 18)
            .id(app.id)
            .transition(.opacity.combined(with: .offset(y: 8)))
        }
        .frame(height: heroHeight + topInset)
        .animation(.easeOut(duration: 0.3), value: app.id)
        .task(id: app.id) { await stats.refresh(app) }
    }
}

// MARK: - Shelves

struct HelixTile: View {
    @ObservedObject var app: HelixGame
    @ObservedObject private var dupes = HelixDuplicates.shared
    let isSelected: Bool
    let action: () -> Void

    @Environment(\.horizontalSizeClass) private var sizeClass
    /// Cartridge width; its name is printed on the label.
    private var size: CGFloat { sizeClass == .regular ? 128 : 100 }

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 7) {
                HelixCartridge(app: app, width: size, selected: isSelected)
                    .overlay(alignment: .topTrailing) {
                        if app.isRunning {
                            Circle().fill(Helix.ready).frame(width: 12, height: 12)
                                .overlay(Circle().stroke(Helix.ink, lineWidth: 2))
                                .padding(8)
                        }
                    }
                    .overlay(alignment: .topLeading) { HelixUpdateBadge(app: app, size: 22).offset(x: -6, y: -6) }
                if let dup = dupes.label(for: app) {
                    Text(dup)
                        .font(.system(size: 10, weight: .medium)).foregroundStyle(Helix.cream.opacity(0.75))
                        .lineLimit(1).frame(width: size, alignment: .leading)
                }
            }
            .offset(y: isSelected ? -6 : 0)
            .scaleEffect(isSelected ? 1.04 : 1)
            .animation(.spring(response: 0.35, dampingFraction: 0.6), value: isSelected)
        }
        .buttonStyle(HelixPressStyle())
    }
}

struct HelixShelfView<Menu: View>: View {
    let title: String
    let apps: [HelixGame]
    @Binding var selectedID: String?
    let onOpen: (HelixGame) -> Void
    @ViewBuilder let menu: (HelixGame) -> Menu

    private var collapseKey: String { "helix.collapsed.\(title)" }
    @State private var collapsed = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Button {
                withAnimation(.smooth(duration: 0.25)) { collapsed.toggle() }
                UserDefaults.standard.set(collapsed, forKey: collapseKey)
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "chevron.down")
                        .font(.system(size: 9, weight: .bold)).foregroundStyle(.white.opacity(0.5))
                        .rotationEffect(.degrees(collapsed ? -90 : 0))
                    Helix.caption(title)
                    Spacer()
                    Text("\(apps.count)").font(.system(size: 11, weight: .semibold)).foregroundStyle(.white.opacity(0.45))
                }
                .padding(.horizontal, 18)
                .contentShape(Rectangle())
            }
            .buttonStyle(HelixPlainStyle())
            .accessibilityLabel("\(title), \(apps.count) apps, \(collapsed ? "collapsed" : "expanded")")
            if !collapsed {
            ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 12) {
                    ForEach(apps, id: \.id) { app in
                        HelixTile(app: app, isSelected: selectedID == app.id) {
                            // First tap selects, so the hero and glow get their moment; the next opens the card.
                            if selectedID == app.id {
                                onOpen(app)
                            } else {
                                UISelectionFeedbackGenerator().selectionChanged()
                                withAnimation(.spring(response: 0.3, dampingFraction: 0.75)) { selectedID = app.id }
                            }
                        }
                        .contextMenu { menu(app) }
                        .modifier(HelixDropEffect(id: app.id, distance: 40))
                        .modifier(HelixCascade(index: apps.firstIndex { $0.id == app.id } ?? 0))
                        .transition(.scale(scale: 0.6).combined(with: .opacity))
                        .id(app.id)
                    }
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 12)   // room for the selected cartridge's lift and glow
            }
            .onChange(of: selectedID) { _, id in
                if let id, apps.contains(where: { $0.id == id }) {
                    withAnimation(.easeOut(duration: 0.25)) { proxy.scrollTo(id, anchor: .center) }
                }
            }
            }
            .transition(.opacity.combined(with: .scale(scale: 0.98, anchor: .top)))
            }
        }
        .onAppear { collapsed = UserDefaults.standard.bool(forKey: collapseKey) }
    }
}

// MARK: - Cover Flow (landscape)

/// The landscape Library: a console home screen, the cartridge Cover Flow with a shelf along the bottom,
/// or (iPhone) the classic Cover Flow with the name and Play under it.
enum HelixLandscapeStyle: String, CaseIterable {
    case console, shelf, classic
    static let key = "helix.ipadLandscape"
    var title: String {
        switch self {
        case .console: String(localized: "Console")
        case .shelf: String(localized: "Cartridges")
        case .classic: String(localized: "Classic")
        }
    }
    /// The styles this device offers: Classic is the iPhone's original layout.
    static var offered: [HelixLandscapeStyle] {
        UIDevice.current.userInterfaceIdiom == .pad ? [.console, .shelf] : [.console, .shelf, .classic]
    }
    static func resolved(_ raw: String) -> HelixLandscapeStyle {
        let style = HelixLandscapeStyle(rawValue: raw) ?? .console
        return offered.contains(style) ? style : .console
    }
    /// How far above the bottom the Play Together pill sits, clear of the layout's own bottom row.
    static func pillLift(_ raw: String, wide: Bool) -> CGFloat {
        switch resolved(raw) {
        case .console: wide ? 150 : 18
        case .shelf: wide ? 130 : 92
        case .classic: 18
        }
    }
}


struct HelixCoverFlow<Menu: View, Bar: View>: View {
    @ObservedObject private var input = HelixInput.shared
    @ObservedObject private var stats = HelixStats.shared
    @Environment(\.horizontalSizeClass) private var sizeClass
    let apps: [HelixGame]
    @Binding var selectedID: String?
    let onPlay: (HelixGame) -> Void
    let onDetails: (HelixGame) -> Void
    @ViewBuilder let topBar: Bar
    @ViewBuilder let menu: (HelixGame) -> Menu
    @State private var position: String?
    @AppStorage(HelixLandscapeStyle.key) private var styleRaw = HelixLandscapeStyle.console.rawValue
    private var style: HelixLandscapeStyle { HelixLandscapeStyle.resolved(styleRaw) }
    /// iPhone: the console and shelf layouts in their smaller sizes.
    @State private var compact = false

    private var current: HelixGame? { apps.first { $0.id == position } ?? apps.first { $0.id == selectedID } ?? apps.first }

    var body: some View {
        GeometryReader { g in
            // iPad: a bigger shelf with a proper info block under it.
            let wide = sizeClass == .regular && g.size.width > 900
            // Cartridge width. On iPhone it's sized from what's left after the top bar and the
            // name and Play row (about 174 pt, with room for the lift), so it fits on smaller phones.
            let card = wide ? min(g.size.height * 0.29, 280.0)
                            : min(g.size.height * 0.4, 190.0, max(110.0, (g.size.height - 174) / HelixCartridge.aspect))
            let cardHeight = card * HelixCartridge.aspect
            ZStack {
                Helix.ink.ignoresSafeArea()
                if let current { HelixBackdrop(seed: current.id) }
                if let current {
                    Color.clear
                        .overlay {
                            Image(uiImage: current.icon)
                                .resizable().scaledToFill()
                                .blur(radius: wide || style == .console ? 80 : 46)
                                .saturation(wide || style == .console ? 1.5 : 1)
                                .opacity(style == .console ? 0.62 : (wide ? 0.3 : 0.42))
                        }
                        .clipped()
                        .id(current.id)
                        .transition(.opacity)
                        .ignoresSafeArea()
                }
                LinearGradient(colors: [.black.opacity(0.1), Helix.ink.opacity(0.85)], startPoint: .top, endPoint: .bottom)
                    .ignoresSafeArea()

                if style == .console {
                    wideLayout(g)
                } else if style == .shelf {
                    shelfLayout(g)
                } else {
                VStack(spacing: 0) {
                    topBar
                    shelf(card: card, cardHeight: cardHeight, width: g.size.width, wide: false)
                        .frame(height: cardHeight + 30)
                        .frame(maxHeight: .infinity)
                    Text(current?.name ?? "").font(.title3.weight(.bold)).foregroundStyle(.white).lineLimit(1)
                    HStack(spacing: 20) {
                        hint(.select, "play.fill", String(localized: "Play")) { if let current { play(current) } }
                        hint(.details, "ellipsis", String(localized: "Details")) { if let current { onDetails(current) } }
                        if HelixInput.shared.showsHints {
                            hint(.left, "", String(localized: "Browse")) {}.allowsHitTesting(false)
                            hint(.tabNext, "", String(localized: "Settings")) {}.allowsHitTesting(false)
                        }
                    }
                    .padding(.top, 6)
                    .padding(.bottom, 10)
                }
                }
            }
            .animation(.easeInOut(duration: 0.35), value: current?.id)
            .task(id: current?.id) { if let current { await stats.refresh(current) } }
            .onChange(of: position) { old, id in
                if let id { selectedID = id }
                if old != nil, id != nil, old != id { UISelectionFeedbackGenerator().selectionChanged() }
            }
            .onChange(of: selectedID) { _, id in
                if let id, id != position { withAnimation(.spring(response: 0.4, dampingFraction: 0.82)) { position = id } }
            }
            .onAppear { position = selectedID ?? apps.first?.id; compact = !wide }
            .onChange(of: wide) { _, w in compact = !w }
        }
    }

    /// The Cover Flow of cartridges, centred in `width`.
    private func shelf(card: CGFloat, cardHeight: CGFloat, width: CGFloat, wide: Bool) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            LazyHStack(spacing: card * 0.14) {
                ForEach(apps, id: \.id) { app in
                    let selected = app.id == current?.id
                    let slotting = HelixLaunchDrop.shared.dropping == app.id
                    Button {
                        if selected {
                            onDetails(app)
                        } else {
                            withAnimation(.spring(response: 0.4, dampingFraction: 0.82)) { position = app.id }
                        }
                    } label: {
                        HelixCartridge(app: app, width: card, selected: selected)
                            .overlay(alignment: .topTrailing) { HelixUpdateBadge(app: app, size: 30).offset(x: 8, y: -8) }
                            .modifier(HelixCartridgeFloat(active: selected && !slotting))
                            // The selected cartridge sits a little higher; Play slides it down into the slot.
                            .offset(y: slotting ? cardHeight * 0.5 : (selected ? -10 : 0))
                            .scaleEffect(slotting ? 0.9 : 1)
                            .opacity(slotting ? 0 : 1)
                            .animation(.spring(response: 0.45, dampingFraction: 0.75), value: selected)
                    }
                    .buttonStyle(HelixPressStyle())
                    .contextMenu { menu(app) }
                    .scrollTransition(.interactive, axis: .horizontal) { content, phase in
                        content
                            .rotation3DEffect(.degrees(phase.value * -34), axis: (x: 0, y: 1, z: 0), perspective: 0.5)
                            .scaleEffect(phase.isIdentity ? 1 : 0.84)
                            .opacity(phase.isIdentity ? 1 : 0.7)
                    }
                }
            }
            .scrollTargetLayout()
        }
        .contentMargins(.horizontal, (width - card) / 2, for: .scrollContent)
        .scrollTargetBehavior(.viewAligned)
        .scrollPosition(id: $position, anchor: .center)
        .scrollClipDisabled()
    }

    /// Play: the launch itself drops the cartridge into the slot first (HelixLaunchDrop).
    private func play(_ app: HelixGame) { onPlay(app) }

    // MARK: iPad landscape

    /// iPad landscape, a console home screen: a row of game tiles across the top (the selected one large),
    /// the game's name big on the left with Play, its cartridge tilted on the right, and glass cards along the bottom.
    private func wideLayout(_ g: GeometryProxy) -> some View {
        let cartWidth = compact ? min(g.size.height * 0.3, 150) : min(g.size.width * 0.24, g.size.height * 0.3, 330)
        return ZStack {
            // Darken the left and the bottom so the text reads over the game's colours.
            LinearGradient(stops: [.init(color: Helix.ink.opacity(0.92), location: 0), .init(color: Helix.ink.opacity(0.55), location: 0.4),
                                   .init(color: .clear, location: 0.7)], startPoint: .leading, endPoint: .trailing)
                .ignoresSafeArea()
            LinearGradient(colors: [Helix.ink, .clear], startPoint: .bottom, endPoint: .center)
                .ignoresSafeArea()
            VStack(alignment: .leading, spacing: 0) {
                topBar
                wideTiles
                    .padding(.top, compact ? 0 : 6)
                ZStack {
                    if let current {
                        HStack(alignment: .center, spacing: 0) {
                            wideHero(current)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            wideCartridge(current, width: cartWidth)
                                .padding(.trailing, g.size.width * 0.06)
                        }
                        .padding(.leading, compact ? 28 : 48)
                    }
                }
                .frame(maxHeight: .infinity)
                // iPhone: no room for the cards; the line under the name has the same facts.
                if let current, !compact {
                    wideCards(current)
                        .padding(.horizontal, 48)
                        .padding(.bottom, 30)
                }
            }
        }
        // Two fingers (or a trackpad) swiped sideways anywhere: the next or previous game.
        .gesture(HelixTwoFingerSwipe { step($0) })
    }

    private func step(_ by: Int) {
        guard let current, let i = apps.firstIndex(where: { $0.id == current.id }), apps.indices.contains(i + by) else { return }
        withAnimation(.spring(response: 0.42, dampingFraction: 0.8)) { position = apps[i + by].id }
    }

    /// The selected game's cartridge, turned a little towards the text, floating over a glow.
    /// Play drops it down out of sight (HelixLaunchDrop), as on the iPhone's shelf.
    private func wideCartridge(_ app: HelixGame, width: CGFloat) -> some View {
        let slotting = HelixLaunchDrop.shared.dropping == app.id
        return HelixCartridge(app: app, width: width, selected: false)
            .rotation3DEffect(.degrees(-16), axis: (x: 0.15, y: 1, z: 0), perspective: 0.6)
            .modifier(HelixCartridgeFloat(active: !slotting))
            .offset(y: slotting ? width * 0.7 : 0)
            .opacity(slotting ? 0 : 1)
            .scaleEffect(slotting ? 0.9 : 1)
            .animation(.spring(response: 0.45, dampingFraction: 0.8), value: slotting)
            .background(alignment: .bottom) {
                Ellipse()
                    .fill(RadialGradient(colors: [HelixCartridgeTint.color(for: app).opacity(0.55), .clear], center: .center, startRadius: 0, endRadius: width * 0.7))
                    .frame(width: width * 1.4, height: width * 0.24)
                    .blur(radius: 10)
                    .offset(y: width * 0.22)
            }
            .shadow(color: .black.opacity(0.55), radius: 40, y: 26)
            .onTapGesture { onDetails(app) }
            .contextMenu { menu(app) }
            .id(app.id)
            .transition(.asymmetric(insertion: .scale(scale: 0.85).combined(with: .opacity).combined(with: .offset(x: 60)),
                                    removal: .opacity))
    }

    /// The left side: the name big, a line of facts, Play and more.
    private func wideHero(_ app: HelixGame) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            if app.isRunning {
                Text(String(localized: "RUNNING"))
                    .font(.system(size: 12, weight: .bold)).tracking(1.4).foregroundStyle(Helix.ready)
                    .padding(.bottom, 10)
            }
            Text(app.name)
                .font(.system(size: compact ? 34 : 76, weight: .heavy))
                .tracking(compact ? -0.5 : -1.5)
                .foregroundStyle(.white)
                .lineLimit(2).minimumScaleFactor(0.45)
                .fixedSize(horizontal: false, vertical: true)
                .shadow(color: .black.opacity(0.45), radius: 24, y: 6)
            Text(HelixHero.subline(app, stats))
                .font(.system(size: compact ? 13 : 18)).foregroundStyle(.white.opacity(0.72)).lineLimit(1)
                .padding(.top, compact ? 6 : 14)
            HStack(spacing: 14) {
                Button { play(app) } label: {
                    HStack(spacing: 10) {
                        Text(app.isRunning ? String(localized: "Resume") : String(localized: "Play"))
                        if input.showsHints { HelixKeyGlyph(key: .select, size: 17, tint: Helix.ink.opacity(0.85), ink: .white) }
                    }
                    .font(.system(size: compact ? 16 : 21, weight: .bold))
                    .padding(.horizontal, compact ? 34 : 56).frame(height: compact ? 42 : 60)
                    .foregroundStyle(Helix.ink)
                    .background(.white, in: Capsule())
                    .overlay { HelixSweep(strength: 0.5, pause: 3.5).clipShape(Capsule()) }
                    .shadow(color: .white.opacity(0.25), radius: 18, y: 6)
                }
                .buttonStyle(HelixPressStyle())
                Button { onDetails(app) } label: {
                    Group {
                        if input.showsHints { HelixKeyGlyph(key: .details, size: 20, tint: .white.opacity(0.85)) }
                        else { Image(systemName: "ellipsis").font(.system(size: 22, weight: .bold)) }
                    }
                    .foregroundStyle(.white)
                    .frame(width: compact ? 42 : 60, height: compact ? 42 : 60)
                    .background(.ultraThinMaterial, in: Circle())
                    .overlay(Circle().strokeBorder(.white.opacity(0.15)))
                }
                .buttonStyle(HelixPressStyle())
            }
            .padding(.top, compact ? 14 : 30)
        }
        .id(app.id)
        .transition(.asymmetric(insertion: .move(edge: .leading).combined(with: .opacity), removal: .opacity))
    }

    /// Glass cards along the bottom: what's known about the selected game.
    private func wideCards(_ app: HelixGame) -> some View {
        HStack(spacing: 16) {
            wideCard(String(localized: "Last played"), HelixStats.ago(app.lastLaunched) ?? String(localized: "Never"))
            wideCard(String(localized: "Played"), launchesText(app))
            wideCard(String(localized: "Size"), sizeText(app))
            if app.needsJIT {
                wideCard(String(localized: "JIT"), String(localized: "Needed"))
            } else if stats.favourites.contains(app.id) {
                wideCard(String(localized: "Favourite"), String(localized: "Yes"))
            } else {
                wideCard(String(localized: "Version"), app.version ?? "—")
            }
        }
        .animation(.smooth, value: app.id)
    }

    private func wideCard(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title.uppercased()).font(.system(size: 12, weight: .bold)).tracking(1.3).foregroundStyle(.white.opacity(0.55))
            Text(value).font(.system(size: 26, weight: .heavy)).foregroundStyle(.white).lineLimit(1).minimumScaleFactor(0.6)
                .contentTransition(.numericText())
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 20).padding(.vertical, 18)
        .background(.ultraThinMaterial.opacity(0.7), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(.white.opacity(0.12)))
    }

    private func launchesText(_ app: HelixGame) -> String {
        let n = stats.launches[app.id] ?? 0
        return n == 1 ? String(localized: "Once") : String(localized: "\(n) times")
    }

    private func sizeText(_ app: HelixGame) -> String {
        if let size = stats.sizes[app.id], size.total > 0 { return HelixStats.bytes(size.total) }
        return "—"
    }

    /// The row of game tiles across the top: the selected one large with a white outline and its name under it.
    private var wideTiles: some View {
        ScrollViewReader { reader in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: 16) {
                    ForEach(apps, id: \.id) { app in
                        let selected = app.id == current?.id
                        let size: CGFloat = compact ? (selected ? 76 : 46) : (selected ? 150 : 84)
                        Button {
                            if selected { onDetails(app) }
                            else { withAnimation(.spring(response: 0.42, dampingFraction: 0.8)) { position = app.id } }
                        } label: {
                            VStack(alignment: .leading, spacing: 12) {
                                Image(uiImage: app.icon)
                                    .resizable().scaledToFill()
                                    .frame(width: size, height: size)
                                    .clipShape(RoundedRectangle(cornerRadius: size * 0.2, style: .continuous))
                                    .overlay(alignment: .topTrailing) { HelixUpdateBadge(app: app, size: 26).offset(x: 6, y: -6) }
                                    .padding(selected ? 5 : 0)
                                    .overlay {
                                        RoundedRectangle(cornerRadius: size * 0.2 + 5, style: .continuous)
                                            .strokeBorder(.white, lineWidth: selected ? 3 : 0)
                                    }
                                    .shadow(color: .black.opacity(0.45), radius: selected ? 22 : 8, y: selected ? 12 : 4)
                                    .opacity(selected ? 1 : 0.85)
                                if selected && !compact {
                                    Text(app.name).font(.system(size: 15, weight: .semibold)).foregroundStyle(.white.opacity(0.85))
                                        .lineLimit(1).frame(width: size + 10, alignment: .leading)
                                        .transition(.opacity)
                                }
                            }
                        }
                        .buttonStyle(HelixPressStyle())
                        .contextMenu { menu(app) }
                        .id(app.id)
                    }
                }
                .padding(.horizontal, compact ? 28 : 48)
                .padding(.vertical, compact ? 6 : 10)
                .animation(.spring(response: 0.42, dampingFraction: 0.8), value: current?.id)
            }
            .onChange(of: current?.id) { _, id in
                guard let id else { return }
                withAnimation(.smooth) { reader.scrollTo(id, anchor: UnitPoint(x: 0.15, y: 0.5)) }
            }
            .onAppear { if let id = current?.id { reader.scrollTo(id, anchor: UnitPoint(x: 0.15, y: 0.5)) } }
        }
    }

    // MARK: iPad landscape, cartridge shelf style

    /// iPad landscape: the game's details on the left, the Cover Flow on the right, and the whole library as a
    /// row of small cartridges along the bottom, so any game is one tap away.
    private func shelfLayout(_ g: GeometryProxy) -> some View {
        let infoWidth = compact ? min(g.size.width * 0.4, 340) : min(max(g.size.width * 0.36, 360), 470)
        let flowWidth = g.size.width - infoWidth - (compact ? 28 : 40)
        let libraryHeight: CGFloat = compact ? 74 : 118
        let flowHeight = compact ? max(150, g.size.height - 96 - libraryHeight) : max(240, g.size.height - 150 - libraryHeight)
        let card = min(flowHeight * (compact ? 0.78 : 0.66) / HelixCartridge.aspect, flowWidth * 0.4, 300)
        let cardHeight = card * HelixCartridge.aspect
        return VStack(spacing: 0) {
            topBar
            HStack(spacing: 0) {
                ZStack(alignment: .leading) {
                    if let current { shelfHero(current) }
                }
                .frame(width: infoWidth, alignment: .leading)
                .padding(.leading, compact ? 28 : 40)
                .clipped()
                shelf(card: card, cardHeight: cardHeight, width: flowWidth, wide: true)
                    .frame(width: flowWidth)
                    .frame(height: cardHeight + (compact ? 30 : 60))
                    .background(alignment: .bottom) { shelfStage(width: card * 1.9) .offset(y: -6) }
            }
            .frame(maxHeight: .infinity)
            shelfLibrary
                .frame(height: libraryHeight)
        }
    }

    /// A soft spotlight on the floor under the selected cartridge.
    private func shelfStage(width: CGFloat) -> some View {
        Ellipse()
            .fill(RadialGradient(colors: [Helix.cream.opacity(0.22), .clear], center: .center, startRadius: 0, endRadius: width / 2))
            .frame(width: width, height: width * 0.22)
            .blur(radius: 6)
            .allowsHitTesting(false)
    }

    /// The left side: status, name, what's known about the game, and the big buttons.
    private func shelfHero(_ app: HelixGame) -> some View {
        VStack(alignment: .leading, spacing: compact ? 8 : 14) {
            HStack(spacing: 6) {
                Circle().fill(Helix.ready).frame(width: 7, height: 7)
                Text(app.isRunning ? String(localized: "RUNNING") : String(localized: "READY TO PLAY"))
                    .font(.system(size: 11, weight: .bold)).tracking(1.4).foregroundStyle(Helix.ready)
                if stats.favourites.contains(app.id) {
                    Image(systemName: "star.fill").font(.system(size: 10, weight: .bold)).foregroundStyle(Helix.cream)
                        .padding(.leading, 4)
                }
            }
            Text(app.name)
                .font(.system(size: compact ? 26 : 44, weight: .heavy))
                .foregroundStyle(.white)
                .lineLimit(2).minimumScaleFactor(0.6)
                .fixedSize(horizontal: false, vertical: true)
            Text(HelixHero.subline(app, stats)).font(.subheadline).foregroundStyle(.white.opacity(0.6)).lineLimit(1)
            if !compact {
            HStack(spacing: 10) {
                shelfFact(String(localized: "Played"), launchesText(app), "gamecontroller.fill")
                shelfFact(String(localized: "Last played"), HelixStats.ago(app.lastLaunched) ?? String(localized: "Never"), "clock.fill")
                shelfFact(String(localized: "Size"), sizeText(app), "internaldrive.fill")
            }
            .padding(.top, 4)
            }
            if !compact, app.needsJIT || app.isShared || app.isRunning {
                HStack(spacing: 8) {
                    if app.needsJIT { shelfChip("bolt.fill", String(localized: "Uses JIT")) }
                    if app.isShared { shelfChip("person.2.fill", String(localized: "Shared")) }
                    if app.isRunning { shelfChip("play.circle.fill", String(localized: "Open now")) }
                }
            }
            HStack(spacing: 12) {
                Button { play(app) } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "play.fill")
                        Text(app.isRunning ? String(localized: "Resume") : String(localized: "Play"))
                        if input.showsHints { HelixKeyGlyph(key: .select, size: 15, tint: Helix.ink.opacity(0.85), ink: Helix.cream) }
                    }
                    .font(.system(size: compact ? 15 : 18, weight: .semibold))
                    .padding(.horizontal, compact ? 24 : 38).frame(height: compact ? 40 : 54)
                    .foregroundStyle(Helix.ink)
                    .background(Helix.cream, in: Capsule())
                    .overlay { HelixSweep(strength: 0.55, pause: 3.5).clipShape(Capsule()) }
                    .shadow(color: Helix.cream.opacity(0.35), radius: 14, y: 4)
                }
                .buttonStyle(HelixPressStyle())
                Button { onDetails(app) } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "ellipsis")
                        Text("Details")
                        if input.showsHints { HelixKeyGlyph(key: .details, size: 15, tint: .white.opacity(0.6)) }
                    }
                    .font(.system(size: compact ? 15 : 18, weight: .semibold))
                    .padding(.horizontal, compact ? 18 : 28).frame(height: compact ? 40 : 54)
                    .foregroundStyle(.white)
                    .background(.white.opacity(0.12), in: Capsule())
                    .overlay(Capsule().strokeBorder(.white.opacity(0.15)))
                }
                .buttonStyle(HelixPressStyle())
            }
            .padding(.top, compact ? 4 : 10)
            if input.showsHints && !compact {
                HStack(spacing: 18) {
                    HStack(spacing: 6) { HelixKeyGlyph(key: .left, size: 15, tint: .white.opacity(0.7)); Text("Browse") }
                    HStack(spacing: 6) { HelixKeyGlyph(key: .tabNext, size: 15, tint: .white.opacity(0.7)); Text("Settings") }
                }
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.white.opacity(0.6))
            }
        }
        .id(app.id)
        .transition(.asymmetric(insertion: .move(edge: .leading).combined(with: .opacity), removal: .opacity))
    }

    /// One fact about the game, on a small glass tile.
    private func shelfFact(_ title: String, _ value: String, _ icon: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Image(systemName: icon).font(.system(size: 12, weight: .semibold)).foregroundStyle(.white.opacity(0.5))
            Text(value).font(.system(size: 16, weight: .bold)).foregroundStyle(.white).lineLimit(1).minimumScaleFactor(0.7)
            Text(title.uppercased()).font(.system(size: 9, weight: .bold)).tracking(1).foregroundStyle(.white.opacity(0.45))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(.white.opacity(0.1)))
    }

    private func shelfChip(_ icon: String, _ text: String) -> some View {
        HStack(spacing: 5) {
            Image(systemName: icon)
            Text(text)
        }
        .font(.system(size: 12, weight: .semibold))
        .foregroundStyle(.white.opacity(0.85))
        .padding(.horizontal, 10).frame(height: 26)
        .background(.white.opacity(0.1), in: Capsule())
    }

    /// The whole library along the bottom: small cartridges on a shelf, the selected one raised and outlined.
    private var shelfLibrary: some View {
        GeometryReader { box in
        ScrollViewReader { reader in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .bottom, spacing: 14) {
                    ForEach(apps, id: \.id) { app in
                        let selected = app.id == current?.id
                        Button {
                            withAnimation(.spring(response: 0.4, dampingFraction: 0.82)) { position = app.id }
                        } label: {
                            HelixCartridge(app: app, width: compact ? 36 : 52, selected: false)
                                .overlay {
                                    RoundedRectangle(cornerRadius: (compact ? 36 : 52) * 0.075, style: .continuous)
                                        .strokeBorder(Helix.cream, lineWidth: selected ? 2 : 0)
                                }
                                .shadow(color: selected ? Helix.cream.opacity(0.4) : .clear, radius: 8)
                                .offset(y: selected ? (compact ? -6 : -10) : 0)
                                .opacity(selected ? 1 : 0.65)
                                .animation(.spring(response: 0.35, dampingFraction: 0.7), value: selected)
                        }
                        .buttonStyle(HelixPressStyle())
                        .contextMenu { menu(app) }
                        .id(app.id)
                    }
                }
                .padding(.horizontal, 40)
                .padding(.top, compact ? 10 : 14)
                .padding(.bottom, compact ? 12 : 22)
                .frame(minWidth: box.size.width)   // centred while it fits
            }
            .background(alignment: .bottom) {
                // The shelf they stand on.
                LinearGradient(colors: [.white.opacity(0.1), .white.opacity(0.02)], startPoint: .top, endPoint: .bottom)
                    .frame(height: 22)
                    .overlay(alignment: .top) { Rectangle().fill(.white.opacity(0.16)).frame(height: 1) }
                    .ignoresSafeArea(edges: .bottom)
            }
            .onChange(of: current?.id) { _, id in
                guard let id else { return }
                withAnimation(.smooth) { reader.scrollTo(id, anchor: .center) }
            }
        }
        }
    }

    private func hint(_ key: HelixKey, _ icon: String, _ title: String, action: @escaping () -> Void) -> some View {
        let controller = HelixInput.shared.showsHints
        return Button(action: action) {
            HStack(spacing: 6) {
                if controller {
                    // The controller's own button, or the keyboard's key, large enough to read from the sofa.
                    HelixKeyGlyph(key: key, size: 20)
                } else {
                    Image(systemName: icon).font(.system(size: 10, weight: .bold)).foregroundStyle(Helix.ink)
                        .frame(width: 22, height: 22).background(Helix.cream, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                }
                Text(title).font(.system(size: 13, weight: .semibold)).foregroundStyle(.white.opacity(controller ? 0.9 : 0.75))
            }
        }
        .buttonStyle(HelixPressStyle())
    }
}

// MARK: - Controller hints

/// A row of "button → action" hints using the connected controller's own symbols.
/// Shows nothing when no controller is connected.
struct HelixControllerHints: View {
    @ObservedObject private var input = HelixInput.shared
    let items: [(HelixKey, String)]

    var body: some View {
        if input.showsHints {
            HStack(spacing: 16) {
                ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                    if input.keyCap(for: item.0) != nil || input.glyph(for: item.0) != nil {
                        HStack(spacing: 7) {
                            HelixKeyGlyph(key: item.0)
                            Text(item.1)
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(.white.opacity(0.9))
                                // Longer languages (German, Russian) shrink a little rather than wrap.
                                .lineLimit(1).minimumScaleFactor(0.7)
                        }
                    }
                }
            }
            .padding(.horizontal, 16).frame(height: 40)
            .background(.black.opacity(0.6), in: Capsule())
            .overlay(Capsule().strokeBorder(.white.opacity(0.12)))
            .transition(.opacity.combined(with: .move(edge: .bottom)))
            .accessibilityElement(children: .combine)
            .allowsHitTesting(false)
        }
    }
}

// MARK: - Slide-in card

/// The panel that slides in from the right over the dimmed page: art, Play, and
/// the settings that matter for this app.
struct HelixSlideCard: View {
    @ObservedObject var app: HelixGame
    @ObservedObject private var stats = HelixStats.shared
    @ObservedObject private var profiles = HelixProfiles.shared
    let back: String
    let onPlay: () -> Void
    let onFolder: () -> Void
    let onCopyLink: () -> Void
    let onHomeScreen: () -> Void
    let onUninstall: (() -> Void)?
    let onClose: () -> Void

    var startInSettings = false
    var onUpdate: (() -> Void)? = nil
    /// Downloads a newer version from your sources and installs it over this one.
    var onSourceUpdate: ((URL) -> Void)? = nil
    /// Left / Right on a controller or keyboard: the previous or next game.
    var onStep: ((Int) -> Void)? = nil
    @State private var drag: CGFloat = 0
    @State private var shown = false
    @State private var showSettings = false
    private enum ImportKind { case backup, script }
    @State private var importKind: ImportKind?
    /// What the open picker is for. Kept apart from importKind because closing the picker
    /// clears importKind before the result arrives, which turned a script import into a restore.
    @State private var pickerKind: ImportKind?
    @State private var pendingRestore: URL?
    @State private var notice: String?
    @State private var namingProfile = false
    @State private var showLog = false
    @State private var addingFiles = false
    @State private var showLaunchOptions = false
    @State private var showSnapshots = false
    @State private var namingSave = false
    @State private var saveName = ""
    @State private var coverItem: PhotosPickerItem?
    @State private var namingCollection = false
    @State private var collectionName = ""
    @ObservedObject private var launchLog = HelixLaunchLog.shared
    @State private var profileName = ""

    private static let panelColor = Color(red: 0.085, green: 0.08, blue: 0.075)

    var body: some View {
        GeometryReader { g in
            let width = min(g.size.width * 0.92, 430)
            ZStack(alignment: .trailing) {
                Color.black.opacity(shown ? 0.55 : 0).ignoresSafeArea()
                    .onTapGesture { close() }
                panel
                    .padding(.trailing, HelixSafe.trailing)
                    .frame(width: width)
                    .frame(maxHeight: .infinity)
                    .background(Self.panelColor)
                    .clipShape(UnevenRoundedRectangle(topLeadingRadius: 26, bottomLeadingRadius: 26, style: .continuous))
                    .overlay {
                        UnevenRoundedRectangle(topLeadingRadius: 26, bottomLeadingRadius: 26, style: .continuous)
                            .strokeBorder(.white.opacity(0.1))
                    }
                    .shadow(color: .black.opacity(0.6), radius: 30, x: -8)
                    .offset(x: (shown ? 0 : width + 30) + max(0, drag))
                    .gesture(
                        DragGesture()
                            .onChanged { if abs($0.translation.width) > abs($0.translation.height) { drag = $0.translation.width } }
                            .onEnded { v in
                                if v.translation.width > 110 { close() } else { withAnimation(.spring()) { drag = 0 } }
                            }
                    )
            }
            .frame(width: g.size.width, height: g.size.height)
        }
        .ignoresSafeArea(edges: [.vertical, .trailing])
        .helixFocusScope("card", hints: false, onBack: close) { key in
            switch key {
            case .left, .right:
                guard let onStep else { return false }
                onStep(key == .left ? -1 : 1)
                return true
            case .select:
                close(); onPlay()
                return true
            default:
                return false
            }
        }
        .onAppear {
            withAnimation(.spring(response: 0.42, dampingFraction: 0.86)) { shown = true }
            if startInSettings { showSettings = true }
        }
    }

    private func close() {
        withAnimation(.spring(response: 0.34, dampingFraction: 0.9)) { shown = false }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.28) { onClose() }
    }

    private var header: some View {
        ZStack(alignment: .bottom) {
            Color.clear
                .overlay {
                    Image(uiImage: app.icon)
                        .resizable().scaledToFill()
                        .blur(radius: 34).saturation(1.25).opacity(0.55)
                }
                .clipped()
                .padding(.trailing, -HelixSafe.trailing)   // the art runs to the screen edge, the text stays inside
            LinearGradient(colors: [.black.opacity(0.35), .clear, Self.panelColor], startPoint: .top, endPoint: .bottom)
                .padding(.trailing, -HelixSafe.trailing)
            Image(uiImage: app.icon)
                .resizable().scaledToFit()
                .frame(width: 112, height: 112)
                .clipShape(RoundedRectangle(cornerRadius: 112 * 0.2237, style: .continuous))
                .shadow(color: .black.opacity(0.5), radius: 18, y: 10)
                .frame(maxHeight: .infinity)
                .padding(.top, 40)
            HStack {
                Button(action: close) {
                    HStack(spacing: 6) {
                        Image(systemName: "chevron.left").font(.system(size: 12, weight: .bold))
                        Text(back).font(.system(size: 14, weight: .semibold))
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 12).frame(height: 32)
                    .background(.black.opacity(0.5), in: Capsule())
                }
                .buttonStyle(HelixPressStyle())
                Spacer()
            }
            .padding(.horizontal, 16)
            .frame(maxHeight: .infinity, alignment: .top)
            .padding(.top, 58)
        }
        .frame(height: 250)
    }

    private var panel: some View {
        ZStack {
            mainPage
            if showSettings {
                settingsPage
                    .transition(.move(edge: .trailing))
                    .zIndex(1)
            }
        }
        .animation(.spring(response: 0.4, dampingFraction: 0.88), value: showSettings)
    }

    /// A second card laid over the first: the app's full settings, with a way back.
    private var settingsPage: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Button { showSettings = false } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "chevron.left").font(.system(size: 12, weight: .bold))
                        Text(app.name).font(.system(size: 14, weight: .semibold)).lineLimit(1)
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 12).frame(height: 32)
                    .background(.white.opacity(0.1), in: Capsule())
                }
                .buttonStyle(HelixPressStyle())
                Spacer()
            }
            .padding(.horizontal, 16)
            .padding(.top, 58)
            Text("App settings")
                .font(.system(size: 28, weight: .bold)).foregroundStyle(.white)
                .padding(.horizontal, 22).padding(.top, 14).padding(.bottom, 4)
            NavigationStack {
                HelixAppSettingsView(game: app)
                    .toolbar(.hidden, for: .navigationBar)
                    .background(Self.panelColor)
            }
            .scrollContentBackground(.hidden)
            .tint(Helix.cream)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Self.panelColor)
        .overlay(alignment: .leading) { Rectangle().fill(.white.opacity(0.08)).frame(width: 1) }
        .shadow(color: .black.opacity(0.5), radius: 20, x: -6)
        .helixFocusScope("cardSettings", hints: false, onBack: { showSettings = false })
    }

    private var mainPage: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 0) {
                header
                VStack(alignment: .leading, spacing: 18) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(app.name).font(.system(size: 28, weight: .bold)).foregroundStyle(.white).lineLimit(2)
                        Text(app.version.map { String(localized: "Version \($0)") } ?? "")
                            .font(.footnote).foregroundStyle(.white.opacity(0.6))
                    }

                HStack(spacing: 10) {
                    Button(action: { close(); onPlay() }) {
                        Label(app.isRunning ? "Resume" : "Play", systemImage: "play.fill")
                            .font(.system(size: 16, weight: .semibold))
                            .padding(.horizontal, 28).frame(height: 46)
                    }
                    .buttonStyle(HelixPressStyle())
                    .foregroundStyle(Helix.ink)
                    .background(Helix.cream, in: Capsule())
                    .helixFocusable("play", .button { close(); onPlay() })
                    Button(action: { showSettings = true }) {
                        Image(systemName: "gearshape.fill").font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(.white).frame(width: 46, height: 46)
                            .background(.white.opacity(0.12), in: Circle())
                    }
                    .buttonStyle(HelixPressStyle())
                    .accessibilityLabel("App settings")
                    .helixFocusable("appSettings", .button { showSettings = true })
                    if let onUpdate {
                        Button(action: onUpdate) {
                            Image(systemName: "arrow.down.app.fill").font(.system(size: 17, weight: .semibold))
                                .foregroundStyle(.white).frame(width: 46, height: 46)
                                .background(.white.opacity(0.12), in: Circle())
                        }
                        .buttonStyle(HelixPressStyle())
                        .accessibilityLabel("Update with a new IPA")
                        .helixFocusable("update", .button(onUpdate))
                    }
                }

                if let onSourceUpdate {
                    HelixUpdateBanner(app: app) { url in close(); onSourceUpdate(url) }
                }
                infoTiles
                activityLines
                launchGroup
                jitGroup
                playingGroup
                cardGroup(String(localized: "Saves and data")) {
                    actionRow("clock.arrow.circlepath", String(localized: "Save history…")) { showSnapshots = true }
                    rowDivider
                    actionRow("square.on.square", String(localized: "New save profile…")) { saveName = ""; namingSave = true }
                    rowDivider
                    actionRow("doc.badge.plus", String(localized: "Add files…")) { addingFiles = true }
                    rowDivider
                    actionRow("folder", String(localized: "Open data folder"), action: onFolder)
                    if let cache = stats.sizes[app.id]?.cache, cache > 0 {
                        rowDivider
                        actionRow("trash.slash", String(localized: "Clear cache (\(HelixStats.bytes(cache)))")) {
                            Task { await stats.clearCache(app) }
                        }
                    }
                }
                cardGroup(String(localized: "Library")) {
                    actionRow(stats.favourites.contains(app.id) ? "star.fill" : "star",
                              stats.favourites.contains(app.id) ? "Remove from favourites" : "Add to favourites") {
                        stats.toggleFavourite(app.id)
                    }
                    rowDivider
                    HStack(spacing: 12) {
                        Image(systemName: "rectangle.stack").frame(width: 22)
                        Text("Collection")
                        Spacer()
                        Menu {
                            Button("Automatic") { HelixCollections.set(nil, for: app) }
                            ForEach(HelixCollections.allNames(), id: \.self) { n in
                                Button(n) { HelixCollections.set(n, for: app) }
                            }
                            Button("New collection…") { collectionName = ""; namingCollection = true }
                        } label: {
                            Text(HelixCollections.name(for: app) ?? String(localized: "Automatic")).foregroundStyle(Helix.cream)
                        }
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 16).frame(minHeight: 52)
                    rowDivider
                    PhotosPicker(selection: $coverItem, matching: .images) {
                        HStack(spacing: 12) {
                            Image(systemName: "photo").frame(width: 22)
                            Text("Change cover art…")
                            Spacer()
                        }
                        .foregroundStyle(.white)
                        .padding(.horizontal, 16).frame(minHeight: 52).contentShape(Rectangle())
                    }
                    if HelixCovers.has(app.coverKey) {
                        rowDivider
                        actionRow("arrow.uturn.backward", String(localized: "Use the app's own icon"), tint: .white.opacity(0.7)) {
                            HelixCovers.remove(app.coverKey)
                            app.changed()
                        }
                    }
                    rowDivider
                    actionRow("plus.app", String(localized: "Add to Home Screen")) { close(); onHomeScreen() }
                    rowDivider
                    actionRow("link", String(localized: "Copy launch link"), action: onCopyLink)
                }
                cardGroup(String(localized: "Troubleshooting")) {
                    actionRow("terminal", HelixLaunchOptionsView.summary(app).map { String(localized: "Launch options (\($0))") } ?? String(localized: "Launch options…")) { showLaunchOptions = true }
                    rowDivider
                    actionRow("shield.lefthalf.filled", String(localized: "Launch in safe mode")) { HelixSafeLaunch.begin(app); close(); onPlay() }
                    rowDivider
                    actionRow(lastFailed ? "exclamationmark.triangle.fill" : "list.bullet.rectangle",
                              lastFailed ? String(localized: "Launch log (last launch failed)") : String(localized: "Launch log"),
                              tint: lastFailed ? .orange : .white) { showLog = true }
                }
                if let onUninstall {
                    cardGroup(nil) {
                        actionRow("trash", String(localized: "Uninstall"), tint: .red) { close(); onUninstall() }
                    }
                }

                Text(app.installedBundleId ?? "")
                    .font(.caption2).foregroundStyle(.white.opacity(0.4)).textSelection(.enabled)
                if HelixDuplicates.shared.ids.contains(app.bundleId) {
                    Text("Another copy of this app is installed. Each copy has its own folder (\(app.bundleFolder ?? "?")) and its own saves.")
                        .font(.caption2).foregroundStyle(.white.opacity(0.4))
                }
                }
                .padding(.horizontal, 22)
            }
            .padding(.bottom, 40)
        }
        .fileImporter(isPresented: Binding(get: { importKind != nil }, set: { if !$0 { importKind = nil } }),
                      allowedContentTypes: pickerKind == .script ? [.javaScript, .plainText] : [.zip]) { result in
            let kind = pickerKind
            importKind = nil
            guard case .success(let url) = result, let kind else { return }
            if kind == .script { importScript(url) } else { pendingRestore = url }
        }
        .alert("Replace this app's data?", isPresented: Binding(get: { pendingRestore != nil }, set: { if !$0 { pendingRestore = nil } })) {
            Button("Restore", role: .destructive) { restore() }
            Button("Cancel", role: .cancel) { pendingRestore = nil }
        } message: {
            Text("Its current saves and settings will be overwritten by the backup.")
        }
        .onChange(of: coverItem) { _, item in
            guard let item else { return }
            Task {
                if let data = try? await item.loadTransferable(type: Data.self), HelixCovers.save(data, for: app.coverKey) {
                    app.changed()
                    HelixStats.shared.objectWillChange.send()
                } else { notice = String(localized: "That picture couldn't be used.") }
                coverItem = nil
            }
        }
        .fileImporter(isPresented: $addingFiles, allowedContentTypes: [.item, .folder, .zip], allowsMultipleSelection: true) { result in
            guard case .success(let urls) = result else { return }
            guard let container = app.selectedContainer else { notice = String(localized: "Open the app once first, so it has a data folder."); return }
            do {
                let n = try HelixFiles.add(urls, to: container)
                notice = n == 0 ? String(localized: "Nothing was added.") : n == 1 ? String(localized: "Added 1 item to the app's Documents folder.") : String(localized: "Added \(n) items to the app's Documents folder.")
            } catch { notice = error.localizedDescription }
        }
        .alert("New save profile", isPresented: $namingSave) {
            TextField("Name", text: $saveName)
            Button("Empty") { makeSave(copy: false) }
            Button("Copy of current") { makeSave(copy: true) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("A separate set of saves for this app. Switch between them under Data container.")
        }
        .alert("New collection", isPresented: $namingCollection) {
            TextField("Name", text: $collectionName)
            Button("Add") { HelixCollections.set(collectionName, for: app) }
            Button("Cancel", role: .cancel) {}
        }
        .sheet(isPresented: $showLaunchOptions) { HelixLaunchOptionsView(app: app).helixFocusScope("sheet", onBack: { showLaunchOptions = false }) }
        .sheet(isPresented: $showSnapshots) { HelixSaveHistoryView(app: app).helixFocusScope("sheet", onBack: { showSnapshots = false }) }
        .sheet(isPresented: $showLog) {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    Text("Launch log").font(.system(size: 24, weight: .bold)).foregroundStyle(.white)
                    let entries = launchLog.entries(for: app.key)
                    if entries.isEmpty {
                        Text("Nothing yet. Launches of this app will show up here.").foregroundStyle(.white.opacity(0.6))
                    } else {
                        HelixLaunchRows(entries: entries)
                    }
                }
                .padding(22)
            }
            .background(Self.panelColor.ignoresSafeArea())
            .presentationDetents([.medium, .large])
            .helixFocusScope("sheet", onBack: { showLog = false })
        }
        .alert(notice ?? "", isPresented: Binding(get: { notice != nil }, set: { if !$0 { notice = nil } })) {
            Button("OK", role: .cancel) {}
        }
    }

    private var infoTiles: some View {
        let size = stats.sizes[app.id]
        let launches = stats.launches[app.id] ?? 0
        return VStack(spacing: 10) {
            HStack(spacing: 10) {
                statTile(size.map { HelixStats.bytes($0.app) } ?? "…", String(localized: "App"))
                statTile(size.map { HelixStats.bytes($0.data) } ?? "…", String(localized: "Data"))
                statTile(size.map { HelixStats.bytes($0.cache) } ?? "…", String(localized: "Cache"))
            }
            HStack(spacing: 10) {
                statTile("\(launches)", launches == 1 ? String(localized: "Launch") : String(localized: "Launches"))
                statTile(HelixStats.ago(app.lastLaunched) ?? String(localized: "Never"), String(localized: "Last played"))
                statTile(HelixStats.ago(app.installedOn) ?? "—", String(localized: "Installed"))
            }
        }
        .task { await stats.refresh(app) }
    }

    private var profileRow: some View {
        let selected = profiles.selected(for: app)
        return HStack {
            Text("Profile").foregroundStyle(.white)
            Spacer()
            Menu {
                ForEach(profiles.all) { p in
                    Button {
                        profiles.apply(p, to: app)
                    } label: {
                        if p.id == selected?.id { Label(p.name, systemImage: "checkmark") } else { Text(p.name) }
                    }
                }
                Divider()
                Button { profileName = ""; namingProfile = true } label: { Label("Save current as profile…", systemImage: "plus") }
                if let s = selected, !s.isBuiltIn {
                    Button(role: .destructive) { profiles.delete(s); profiles.clearSelection(for: app) } label: {
                        Label("Delete \(s.name)", systemImage: "trash")
                    }
                }
            } label: {
                HStack(spacing: 4) {
                    Text(selected?.name ?? String(localized: "Custom"))
                    Image(systemName: "chevron.up.chevron.down").font(.caption2)
                }
                .foregroundStyle(Helix.cream)
            }
        }
        .padding(.horizontal, 16).frame(minHeight: 52)
        .helixFocusable("profile", .cycling(profiles.all.map(\.id), get: { profiles.selected(for: app)?.id ?? profiles.all.first?.id ?? "" }, set: { id in if let p = profiles.all.first(where: { $0.id == id }) { profiles.apply(p, to: app) } }))
        .alert("Save profile", isPresented: $namingProfile) {
            TextField("Name", text: $profileName)
            Button("Save") { profiles.saveCurrent(of: app, as: profileName) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Keeps this app's JIT, screen-awake and orientation settings so you can apply them to any app.")
        }
    }

    private func statTile(_ value: String, _ label: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(value).font(.system(size: 16, weight: .bold)).foregroundStyle(.white).lineLimit(1).minimumScaleFactor(0.7)
            Text(label.uppercased()).font(.system(size: 9, weight: .semibold)).tracking(1.2).foregroundStyle(.white.opacity(0.5))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 12).padding(.vertical, 10)
        .background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private func importScript(_ url: URL) {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard let data = try? Data(contentsOf: url), !data.isEmpty else { notice = String(localized: "Couldn't read that file."); return }
        app.customJITScript = data.base64EncodedString()
        app.jitScript = .custom
        notice = String(localized: "Script imported. \(app.name) will use it for JIT.")
    }

    private var hasCustomScript: Bool { !(app.customJITScript ?? "").isEmpty }

    private var dataContainer: LCContainer? { app.selectedContainer ?? app.containers.first }

    private func backUp() {
        guard let container = dataContainer else { notice = HelixBackup.Failure.noContainer.errorDescription; return }
        do { HelixBackup.share(try HelixBackup.backup(container: container, appName: app.name)) }
        catch { notice = error.localizedDescription }
    }

    private func restore() {
        guard let url = pendingRestore, let container = dataContainer else { pendingRestore = nil; return }
        pendingRestore = nil
        do { try HelixBackup.restore(zip: url, into: container); notice = String(localized: "Data restored. The data you had a moment ago was kept as a copy in Save history.") }
        catch { notice = error.localizedDescription }
    }

    // MARK: Card groups

    /// A titled group of rows, iOS Settings style: caption, rounded box, optional footnote.
    /// Returns AnyView: each group is a separate, small view type, which keeps the card light enough
    /// for SwiftUI to build on device (the simulator has far more stack than an iPhone).
    private func cardGroup<Rows: View>(_ title: String?, footer: String? = nil, @ViewBuilder _ rows: () -> Rows) -> AnyView {
        AnyView(VStack(alignment: .leading, spacing: 8) {
            if let title { Helix.caption(title).padding(.leading, 4) }
            VStack(spacing: 0) { rows() }
                .background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            if let footer {
                Text(footer).font(.caption).foregroundStyle(.white.opacity(0.55))
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 4)
            }
        }
        .padding(.top, 8))
    }

    private var rowDivider: some View { Divider().overlay(.white.opacity(0.08)).padding(.leading, 16) }

    /// "Opened 8 times · starts in 0.3 s" and the play-time line, as one quiet block under the tiles.
    @ViewBuilder private var activityLines: some View {
        let lines = [HelixAppStats.summary(for: app.key), HelixUsageStore.shared.line(for: app.key)].compactMap { $0 }
        if !lines.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                ForEach(lines, id: \.self) { Text($0) }
            }
            .font(.caption).foregroundStyle(.white.opacity(0.55))
            .id(launchLog.entries.count)
        }
    }

    private var openInFooter: String {
        var s = app.compatibilityMode
            ? String(localized: "Compatibility mode runs the game the way iOS runs older apps. It always opens full screen.")
            : app.openIn.summary
        if app.alwaysSafe {
            s += app.safeKeepsJIT
                ? String(localized: " Safe mode: every launch starts without the game's own tweaks; JIT stays as set below. Your settings stay as they are.")
                : String(localized: " Safe mode: every launch starts without the game's own tweaks and without JIT. Your settings stay as they are.")
        }
        if app.compatibilityMode { return s }
        if app.openIn != .fullScreen && app.needsJIT && HelixDebugger.isReady && app.jitMethod == .builtIn {
            s += String(localized: " This game uses built-in JIT, so it opens full screen anyway.")
        }
        return s
    }

    private var launchGroup: AnyView {
        cardGroup(String(localized: "Launch"), footer: openInFooter) {
            profileRow
            rowDivider
            HStack {
                Text("Open in").foregroundStyle(.white)
                Spacer()
                Picker("", selection: Binding(get: { app.openIn }, set: { app.openIn = $0 })) {
                    ForEach(HelixOpenIn.available) { Text($0.title).tag($0) }
                }
                .labelsHidden()
                .tint(Helix.cream)
            }
            .padding(.horizontal, 16).frame(minHeight: 52)
            .helixFocusable("openIn", .cycling(HelixOpenIn.available, get: { app.openIn }, set: { app.openIn = $0 }))
            rowDivider
            toggleRow(String(localized: "Run in compatibility mode"), isOn: Binding(get: { app.compatibilityMode }, set: { app.compatibilityMode = $0 }))
            rowDivider
            toggleRow(String(localized: "Always launch in safe mode"), isOn: Binding(get: { app.alwaysSafe }, set: { app.alwaysSafe = $0 }))
            if app.alwaysSafe {
                rowDivider
                toggleRow(String(localized: "Keep JIT in safe mode"), isOn: Binding(get: { app.safeKeepsJIT }, set: { app.safeKeepsJIT = $0 }))
            }
            if SharedModel.isPhone {
                rowDivider
                HStack {
                    Text("Orientation").foregroundStyle(.white)
                    Spacer()
                    Picker("", selection: $app.orientation) {
                        Text("Free").tag(LCOrientationLock.Disabled)
                        Text("Landscape").tag(LCOrientationLock.Landscape)
                        Text("Portrait").tag(LCOrientationLock.Portrait)
                    }
                    .tint(Helix.cream)
                }
                .padding(.horizontal, 16).frame(minHeight: 52)
                .helixFocusable("orientation", .cycling([LCOrientationLock.Disabled, .Landscape, .Portrait], get: { app.orientation }, set: { app.orientation = $0 }))
            }
            if app.containers.count > 1 {
                rowDivider
                HStack {
                    Text("Data container").foregroundStyle(.white)
                    Spacer()
                    Picker("", selection: Binding(
                        get: { app.selectedContainer?.folderName ?? "" },
                        set: { name in app.selectedContainer = app.containers.first { $0.folderName == name } }
                    )) {
                        ForEach(app.containers, id: \.folderName) { Text($0.name).tag($0.folderName) }
                    }
                    .tint(Helix.cream)
                }
                .padding(.horizontal, 16).frame(minHeight: 52)
                .helixFocusable("container", .cycling(app.containers.map(\.folderName), get: { app.selectedContainer?.folderName ?? "" }, set: { name in app.selectedContainer = app.containers.first { $0.folderName == name } }))
            }
        }
    }

    private var jitGroup: AnyView {
        cardGroup("JIT", footer: app.needsJIT ? nil : String(localized: "For emulators and other games that need JIT to run at full speed.")) {
            toggleRow(String(localized: "Launch with JIT"), isOn: $app.needsJIT)
                .disabled(app.is32bit)
            if app.needsJIT {
                if HelixDebugger.isReady {
                    rowDivider
                    HStack {
                        Text("JIT via").foregroundStyle(.white)
                        Spacer()
                        Picker("", selection: Binding(get: { app.jitMethod }, set: { app.jitMethod = $0 })) {
                            ForEach(HelixJITMethod.allCases) { Text($0.title).tag($0) }
                        }
                        .tint(Helix.cream)
                    }
                    .padding(.horizontal, 16).frame(minHeight: 52)
                    .helixFocusable("jitVia", .cycling(HelixJITMethod.allCases, get: { app.jitMethod }, set: { app.jitMethod = $0 }))
                    if app.jitMethod == .builtIn {
                        rowDivider
                        HelixVPNRow()
                    }
                }
                rowDivider
                HStack {
                    Text("JIT script").foregroundStyle(.white)
                    Spacer()
                    Picker("", selection: Binding(get: { app.jitScript }, set: { app.jitScript = $0 })) {
                        ForEach(HelixJITScript.allCases.filter { ($0 != .custom || hasCustomScript) && ($0 != .app || app.hasOwnJITScript) }) { Text($0.title).tag($0) }
                    }
                    .tint(Helix.cream)
                }
                .padding(.horizontal, 16).frame(minHeight: 52)
                .helixFocusable("jitScript", .cycling(HelixJITScript.allCases.filter { ($0 != .custom || hasCustomScript) && ($0 != .app || app.hasOwnJITScript) }, get: { app.jitScript }, set: { app.jitScript = $0 }))
                rowDivider
                actionRow("doc.badge.plus", hasCustomScript ? String(localized: "Replace imported script…") : String(localized: "Import a script…")) { pickerKind = .script; importKind = .script }
                if hasCustomScript {
                    rowDivider
                    actionRow("xmark.circle", String(localized: "Remove imported script"), tint: .white.opacity(0.7)) {
                        app.customJITScript = nil
                        if app.jitScript == .custom { app.jitScript = .universal }
                    }
                }
            }
        }
    }

    private var playingGroup: AnyView {
        cardGroup(String(localized: "While playing")) {
            toggleRow(String(localized: "Keep screen awake"), isOn: Binding(get: { app.keepAwake }, set: { app.keepAwake = $0 }))
            rowDivider
            toggleRow(String(localized: "Helix bar"), isOn: Binding(get: { app.gameBar }, set: { app.gameBar = $0 }))
            if let support = app.playTogether {
                rowDivider
                HStack(spacing: 10) {
                    Image(systemName: "person.2.fill").foregroundStyle(Helix.cream)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(String(localized: "Play Together · \(support.players) players")).foregroundStyle(.white)
                        Text(HelixPlay.enabled ? String(localized: "Hold the game in the Library and choose Host Play Together.") : String(localized: "Turn on Play Together in Settings to host or join."))
                            .font(.caption).foregroundStyle(.white.opacity(0.55))
                    }
                    Spacer()
                }
                .padding(.horizontal, 16).frame(minHeight: 52)
            }
        }
    }

    private func toggleRow(_ title: String, isOn: Binding<Bool>) -> some View {
        Toggle(isOn: isOn) { Text(title).foregroundStyle(.white) }
            .tint(Helix.cream)
            .padding(.horizontal, 16).frame(minHeight: 52)
            .helixFocusable("toggle." + title, .toggle(isOn))
    }

    private func makeSave(copy: Bool) {
        let name = saveName.trimmingCharacters(in: .whitespacesAndNewlines)
        do {
            try HelixSaves.add(to: app, name: name.isEmpty ? String(localized: "Profile \(app.containers.count + 1)") : name,
                               copyingFrom: copy ? app.selectedContainer : nil)
            notice = String(localized: "Save profile added and selected.")
        } catch { notice = error.localizedDescription }
    }

    private var lastFailed: Bool {
        launchLog.entries(for: app.key).first.map { !$0.ok } ?? false
    }

    private func actionRow(_ icon: String, _ title: String, tint: Color = .white, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: icon).frame(width: 22)
                Text(title)
                Spacer()
            }
            .foregroundStyle(tint)
            .padding(.horizontal, 16).frame(minHeight: 52)
            .contentShape(Rectangle())
        }
        .buttonStyle(HelixPlainStyle())
        .helixFocusable("action." + title, .button(action))
    }
}


// MARK: - Panel card (Storage, Data, Licences)

/// A card that slides in from the right over the dimmed page, like the app card,
/// holding a page of Settings. Content gets its own navigation stack for drill-downs.
struct HelixPanelCard<Content: View>: View {
    let title: String
    let back: String
    /// Pages whose toolbar matters (Tweaks: import and add) keep the navigation bar and its title.
    var showsNavBar = false
    let onClose: () -> Void
    @ViewBuilder let content: Content

    @State private var shown = false
    @State private var drag: CGFloat = 0
    private static var panelColor: Color { Color(red: 0.085, green: 0.08, blue: 0.075) }
    /// Behind the page itself: clear over Liquid Glass so the glass shows through, the panel colour otherwise.
    private static var contentColor: Color { HelixGlass.isOn ? .clear : panelColor }

    var body: some View {
        GeometryReader { g in
            let width = min(g.size.width * 0.92, 430)
            ZStack(alignment: .trailing) {
                Color.black.opacity(shown ? 0.55 : 0).ignoresSafeArea().onTapGesture { close() }
                VStack(alignment: .leading, spacing: 0) {
                    HStack {
                        Button(action: close) {
                            HStack(spacing: 6) {
                                Image(systemName: "chevron.left").font(.system(size: 12, weight: .bold))
                                Text(back).font(.system(size: 14, weight: .semibold))
                            }
                            .foregroundStyle(.white)
                            .padding(.horizontal, 12).frame(height: 32)
                            .helixGlass(Capsule()) { Capsule().fill(.white.opacity(0.1)) }
                        }
                        .buttonStyle(HelixPressStyle())
                        Spacer()
                    }
                    .padding(.horizontal, 16).padding(.top, 58)
                    Text(title).font(.system(size: 28, weight: .bold)).foregroundStyle(.white)
                        .padding(.horizontal, 22).padding(.top, 14).padding(.bottom, 4)
                    NavigationStack {
                        if showsNavBar {
                            content
                                .navigationBarTitleDisplayMode(.inline)
                                .toolbar(removing: .title)
                                .toolbarBackground(.hidden, for: .navigationBar)
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                                .background(Self.contentColor)
                                .containerBackground(Self.contentColor, for: .navigation)
                        } else {
                            content
                                .toolbar(.hidden, for: .navigationBar)
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                                .background(Self.contentColor)
                                .containerBackground(Self.contentColor, for: .navigation)
                        }
                    }
                    .scrollContentBackground(.hidden)
                    .tint(Helix.cream)
                }
                .padding(.trailing, HelixSafe.trailing)
                .frame(width: width)
                .frame(maxHeight: .infinity)
                .background {
                    if HelixGlass.isOn {
                        // Stained glass: the panel's own dark colour as a strong tint, so lists stay easy to read.
                        Color.clear.glassEffect(.regular.tint(Self.panelColor.opacity(0.82)),
                                                in: UnevenRoundedRectangle(topLeadingRadius: 26, bottomLeadingRadius: 26, style: .continuous))
                    } else {
                        Self.panelColor
                    }
                }
                .clipShape(UnevenRoundedRectangle(topLeadingRadius: 26, bottomLeadingRadius: 26, style: .continuous))
                .overlay { UnevenRoundedRectangle(topLeadingRadius: 26, bottomLeadingRadius: 26, style: .continuous).strokeBorder(.white.opacity(0.1)) }
                .shadow(color: .black.opacity(0.6), radius: 30, x: -8)
                .offset(x: (shown ? 0 : width + 30) + max(0, drag))
                .gesture(
                    DragGesture()
                        .onChanged { if abs($0.translation.width) > abs($0.translation.height) { drag = $0.translation.width } }
                        .onEnded { v in
                            if v.translation.width > 110 { close() } else { withAnimation(.spring()) { drag = 0 } }
                        }
                )
            }
            .frame(width: g.size.width, height: g.size.height)
        }
        .ignoresSafeArea(edges: [.vertical, .trailing])
        .onAppear { withAnimation(.spring(response: 0.42, dampingFraction: 0.86)) { shown = true } }
    }

    private func close() {
        withAnimation(.spring(response: 0.34, dampingFraction: 0.9)) { shown = false }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.28) { onClose() }
    }
}

/// Licence notice. Helix is a fork, and the AGPL asks that notices stay reachable in the app.
struct HelixLegalView: View {
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text("Helix is free software, released under the GNU Affero General Public License v3.0, with no warranty.")
                Text("It is based on LiveContainer by khanhduytran0 and contributors (github.com/LiveContainer/LiveContainer), also AGPL-3.0.")
                Text("JIT scripts are provided by StikDebug (github.com/StikDebug), AGPL-3.0.")
                Text("Source: github.com/E5N97/helix")
            }
            .font(.subheadline).foregroundStyle(.white.opacity(0.75))
            .padding(22)
        }
    }
}


/// Settings → In game → "Customise overlay": which stats, which corner, which glass.
/// Shared by every game; read by the overlay in HelixGameRuntime.m.
struct HelixOverlayMenu: View {
    @AppStorage("helix.perfOverlay.hidden") private var hidden = 0      // bits of stats switched off
    @AppStorage("helix.perfOverlay.position") private var position = 0  // 0 TL, 1 TR, 2 BL, 3 BR, 4 TM, 5 BM
    @AppStorage("helix.perfOverlay.glass") private var glass = 0        // 0 clear, 1 frosted

    private static let stats: [(String, Int)] = [("FPS", 1), ("GPU", 2), ("CPU", 4), (String(localized: "Memory"), 8), (String(localized: "Heat"), 16), (String(localized: "Play Together ping"), 32)]
    /// Menu order (top row, then bottom row) with the stored values.
    private static let positions: [(String, Int)] = [(String(localized: "Top left"), 0), (String(localized: "Top middle"), 4), (String(localized: "Top right"), 1),
                                                     (String(localized: "Bottom left"), 2), (String(localized: "Bottom middle"), 5), (String(localized: "Bottom right"), 3)]

    private var summary: String {
        let shown = Self.stats.filter { hidden & $0.1 == 0 }.map(\.0)
        return shown.isEmpty ? String(localized: "Nothing shown") : shown.joined(separator: ", ")
    }

    var body: some View {
        Menu {
            Section("Show") {
                ForEach(Self.stats, id: \.1) { stat in
                    Toggle(stat.0, isOn: Binding(get: { hidden & stat.1 == 0 },
                                                 set: { hidden = $0 ? hidden & ~stat.1 : hidden | stat.1 }))
                }
            }
            Picker("Position", selection: $position) {
                ForEach(Self.positions, id: \.1) { Text($0.0).tag($0.1) }
            }
            .pickerStyle(.menu)
            Picker("Glass", selection: $glass) {
                Text("Clear").tag(0)
                Text("Frosted").tag(1)
            }
            .pickerStyle(.menu)
            Section {
            } footer: {
                Text("In a game, tap the overlay to shrink it to one stat, and tap again to expand it.")
            }
        } label: {
            HelixSettingsMenuLabel(icon: "slider.horizontal.3", tint: .green, title: String(localized: "Customise overlay"), summary: summary)
        }
        .menuActionDismissBehavior(.disabled)   // tick several stats without reopening
    }
}

/// Settings → In game → "Customise Helix bar": which buttons it has and how it behaves. Shared by every
/// game; read by the bar in HelixGameBar.m. The bar is on for every game unless switched off on its card.
struct HelixGameBarMenu: View {
    @AppStorage("helix.gameBar.hidden") private var hidden = 0          // bits of buttons switched off
    @AppStorage("helix.gameBar.startOpen") private var startOpen = false
    @AppStorage("helix.gameBar.autoFold") private var autoFold = true
    @AppStorage("helix.gameBar.autoHide") private var autoHide = true    // tucks to a sliver at the edge after 3 s
    @AppStorage("helix.gameBar.tall") private var tall = false

    private static let buttons: [(String, Int)] = [(String(localized: "Frame rate overlay"), 1), (String(localized: "Re-enable JIT"), 2), (String(localized: "Keep screen awake"), 4),
                                                   (String(localized: "Sound"), 8), (String(localized: "Screenshot"), 16), (String(localized: "Play Together"), 64), (String(localized: "Back to Helix"), 32)]

    private var summary: String {
        let count = Self.buttons.filter { hidden & $0.1 == 0 }.count
        return count == 1 ? String(localized: "1 button") : String(localized: "\(count) buttons")
    }

    var body: some View {
        Menu {
            Section("Buttons") {
                ForEach(Self.buttons, id: \.1) { button in
                    Toggle(button.0, isOn: Binding(get: { hidden & button.1 == 0 },
                                                   set: { hidden = $0 ? hidden & ~button.1 : hidden | button.1 }))
                }
            }
            Section("Bar") {
                Toggle("Start open", isOn: $startOpen)
                Toggle("Auto-hide after 3 seconds", isOn: $autoHide)
                Toggle("Fold after 8 seconds", isOn: $autoFold).disabled(autoHide)
                Toggle("Two rows", isOn: $tall)
                Button("Move back to the corner") {
                    UserDefaults.standard.removeObject(forKey: "helix.gameBar.bottom")
                    LCUtils.appGroupUserDefault.removeObject(forKey: "helix.gameBar.bottom")
                }
            }
            Section {
            } footer: {
                Text("With auto-hide, the bar waits as a sliver at the edge of the screen: tap it to bring the bar out. In a game, hold the Helix logo to move the bar up or down, and hold the frame rate button to move the overlay. Re-enable JIT only shows in games opened with built-in JIT, and Play Together when it's on in Settings.")
            }
        } label: {
            HelixSettingsMenuLabel(icon: "dock.rectangle", tint: .orange, title: String(localized: "Customise Helix bar"), summary: summary)
        }
        .menuActionDismissBehavior(.disabled)
    }
}

/// A settings row that opens a menu: tile, title, the current choice, up-down chevron.
struct HelixSettingsMenuLabel: View {
    let icon: String
    let tint: Color
    let title: String
    let summary: String
    var body: some View {
        HStack(spacing: 14) {
            HelixSettingsIcon(symbol: icon, tint: tint)
            Text(title).foregroundStyle(.white).lineLimit(1).layoutPriority(1)
            Spacer(minLength: 8)
            Text(summary).font(.subheadline).foregroundStyle(.white.opacity(0.45)).lineLimit(1)
            Image(systemName: "chevron.up.chevron.down").font(.caption.weight(.semibold)).foregroundStyle(.white.opacity(0.35))
        }
        .frame(minHeight: 36)
        .contentShape(Rectangle())
    }
}

// MARK: - Two-finger swipe

/// A sideways swipe with two fingers, or with two fingers on a trackpad: -1 = previous, 1 = next.
/// Works alongside the scroll views and buttons under it (one finger still scrolls and taps).
struct HelixTwoFingerSwipe: UIGestureRecognizerRepresentable {
    let onSwipe: (Int) -> Void

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        func gestureRecognizer(_ g: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }
    }

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }

    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let pan = UIPanGestureRecognizer()
        pan.minimumNumberOfTouches = 2
        pan.maximumNumberOfTouches = 2
        pan.allowedScrollTypesMask = .continuous
        pan.cancelsTouchesInView = false
        pan.delegate = context.coordinator
        return pan
    }

    func handleUIGestureRecognizerAction(_ pan: UIPanGestureRecognizer, context: Context) {
        guard pan.state == .ended else { return }
        let move = pan.translation(in: pan.view), speed = pan.velocity(in: pan.view)
        guard abs(move.x) > abs(move.y) * 1.2 else { return }
        if move.x < -50 || speed.x < -500 { onSwipe(1) }
        else if move.x > 50 || speed.x > 500 { onSwipe(-1) }
    }
}
