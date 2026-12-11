//
//  HelixControllers.swift
//  Helix
//
//  What's connected and how it's behaving: the controller and keyboard names shown next to
//  the HELIX wordmark, and the controller test in Settings (every button, trigger and stick,
//  live). While the test is open, the buttons don't navigate; hold Back for a second, press
//  Escape, or tap Settings to leave.
//

import SwiftUI
import GameController

// MARK: - Names and glyphs

extension HelixInput {
    /// "Sony DualSense", "Backbone One PlayStation Edition", "Xbox Controller"...
    static func name(of c: GCController) -> String {
        let vendor = c.vendorName ?? ""
        let category = c.productCategory
        if vendor.localizedCaseInsensitiveContains("backbone") {
            return vendor.replacingOccurrences(of: " - ", with: " ").replacingOccurrences(of: "  ", with: " ")
        }
        if c.extendedGamepad is GCDualSenseGamepad {
            return category.localizedCaseInsensitiveContains("edge") ? String(localized: "Sony DualSense Edge") : String(localized: "Sony DualSense")
        }
        if c.extendedGamepad is GCDualShockGamepad { return String(localized: "Sony DualShock 4") }
        if c.extendedGamepad is GCXboxGamepad {
            return category.localizedCaseInsensitiveContains("elite") ? String(localized: "Xbox Elite Controller") : String(localized: "Xbox Controller")
        }
        if category.localizedCaseInsensitiveContains("switch") || category.localizedCaseInsensitiveContains("joy-con") {
            return category.replacingOccurrences(of: "Nintendo ", with: "Nintendo ")
        }
        return vendor.isEmpty ? (category.isEmpty ? String(localized: "Controller") : category) : vendor
    }

    /// The maker's logo where SF Symbols has one, else a generic controller.
    static func glyph(of c: GCController) -> String {
        let vendor = c.vendorName ?? ""
        if c.extendedGamepad is GCDualSenseGamepad || c.extendedGamepad is GCDualShockGamepad
            || vendor.localizedCaseInsensitiveContains("playstation") { return "playstation.logo" }
        if c.extendedGamepad is GCXboxGamepad || vendor.localizedCaseInsensitiveContains("xbox") { return "xbox.logo" }
        return "gamecontroller.fill"
    }

    /// The Apple logo for a Magic Keyboard, a plain keyboard for any other.
    var keyboardGlyph: String {
        keyboardName.localizedCaseInsensitiveContains("magic keyboard") ? "apple.logo" : "keyboard"
    }

    /// Keyboards on the iPad's Smart Connector (the Magic Keyboard) report themselves only as a generic keyboard,
    /// so on iPad that's taken to be the Magic Keyboard. A named Bluetooth keyboard keeps its own name.
    var keyboardName: String {
        let name = GCKeyboard.coalesced?.vendorName ?? ""
        let generic = name.isEmpty || name.localizedCaseInsensitiveContains("generic")
            || name.caseInsensitiveCompare("keyboard") == .orderedSame
        guard generic else { return name }
        return UIDevice.current.userInterfaceIdiom == .pad ? String(localized: "Magic Keyboard") : String(localized: "Keyboard")
    }
}

/// Next to HELIX: what's connected, in the wordmark's style.
struct HelixDeviceBadge: View {
    @ObservedObject private var input = HelixInput.shared

    var body: some View {
        // Names when there's room; just the glyphs when the bar is tight (portrait, with the Library's buttons).
        ViewThatFits(in: .horizontal) {
            row(names: true)
            row(names: false)
        }
        .animation(.snappy, value: input.controller?.vendorName)
        .animation(.snappy, value: input.keyboard)
    }

    private func row(names: Bool) -> some View {
        HStack(spacing: 12) {
            if let c = input.controller {
                item(HelixInput.glyph(of: c), HelixInput.name(of: c), named: names)
            }
            if input.keyboard {
                item(input.keyboardGlyph, input.keyboardName, named: names)
            }
        }
        .fixedSize()
    }

    private func item(_ glyph: String, _ name: String, named: Bool) -> some View {
        HStack(spacing: 5) {
            Image(systemName: glyph).font(.system(size: 12, weight: .bold))
            if named { Text(name.uppercased()).font(.system(size: 11, weight: .heavy)).tracking(2) }
        }
        .foregroundStyle(Helix.cream.opacity(0.8))
        .lineLimit(1)
        .transition(.opacity.combined(with: .move(edge: .leading)))
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(name) connected")
    }
}

// MARK: - Controller test

/// Reads the controller about 60 times a second and keeps track of what has been tested.
@MainActor @Observable
final class HelixPadTester {
    struct Snapshot {
        var values: [String: Float] = [:]
        var lx: Float = 0, ly: Float = 0, rx: Float = 0, ry: Float = 0
    }

    /// Everything counted towards "inputs tested", in the order the board shows them.
    static let buttonKeys = ["A", "B", "X", "Y", "L1", "R1", "L3", "R3", "UP", "DOWN", "LEFT", "RIGHT", "OPTIONS", "MENU"]
    static let all = ["L STICK", String(localized: "R STICK"), "L2", "R2"] + buttonKeys
    static let buckets = 32

    private(set) var now = Snapshot()
    private(set) var tested: Set<String> = []
    private(set) var analog: Set<String> = []
    /// How far each stick has reached in each direction: 32 slices of the circle.
    private(set) var reachL = [Float](repeating: 0, count: HelixPadTester.buckets)
    private(set) var reachR = [Float](repeating: 0, count: HelixPadTester.buckets)
    /// SF Symbols as printed on this controller (✕ ○ □ △ on PlayStation, A B X Y on Xbox).
    private(set) var symbols: [String: String] = [:]
    /// A finger on the DualSense touchpad, -1...1 each way.
    private(set) var touch: CGPoint?

    @ObservationIgnored private var task: Task<Void, Never>?

    func start() {
        guard task == nil else { return }
        task = Task { [weak self] in
            while !Task.isCancelled {
                self?.poll()
                try? await Task.sleep(for: .milliseconds(16))
            }
        }
    }

    func stop() { task?.cancel(); task = nil }

    func reset() {
        tested = []; analog = []
        reachL = Array(repeating: 0, count: Self.buckets)
        reachR = Array(repeating: 0, count: Self.buckets)
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
    }

    private func mark(_ key: String) {
        guard !tested.contains(key) else { return }
        tested.insert(key)
        UISelectionFeedbackGenerator().selectionChanged()
    }

    private func poll() {
        guard let pad = HelixInput.shared.controller?.extendedGamepad else { return }
        var s = Snapshot()
        func button(_ key: String, _ e: GCControllerButtonInput?, fallback: String) {
            guard let e else { return }
            s.values[key] = e.value
            if symbols[key] == nil { symbols[key] = fallback.hasPrefix("arrowtriangle") ? fallback : Self.symbol(e, fallback) }
            if e.isPressed { mark(key) }
        }
        button("A", pad.buttonA, fallback: "a.circle"); button("B", pad.buttonB, fallback: "b.circle")
        button("X", pad.buttonX, fallback: "x.circle"); button("Y", pad.buttonY, fallback: "y.circle")
        button("L1", pad.leftShoulder, fallback: "l1.rectangle.roundedbottom")
        button("R1", pad.rightShoulder, fallback: "r1.rectangle.roundedbottom")
        button("L3", pad.leftThumbstickButton, fallback: "l.joystick.press.down")
        button("R3", pad.rightThumbstickButton, fallback: "r.joystick.press.down")
        button("UP", pad.dpad.up, fallback: "arrowtriangle.up.fill"); button("DOWN", pad.dpad.down, fallback: "arrowtriangle.down.fill")
        button("LEFT", pad.dpad.left, fallback: "arrowtriangle.left.fill"); button("RIGHT", pad.dpad.right, fallback: "arrowtriangle.right.fill")
        button("OPTIONS", pad.buttonOptions, fallback: "ellipsis.circle")
        button("MENU", pad.buttonMenu, fallback: "line.3.horizontal.circle")
        button("HOME", pad.buttonHome, fallback: "house.circle")
        if let ds = pad as? GCDualSenseGamepad {
            button("TOUCHPAD", ds.touchpadButton, fallback: "hand.point.up.left")
            let t = ds.touchpadPrimary
            let p: CGPoint? = (t.xAxis.value == 0 && t.yAxis.value == 0) ? nil : CGPoint(x: CGFloat(t.xAxis.value), y: CGFloat(t.yAxis.value))
            if p != touch { touch = p }
        }

        // Triggers: tested at a full pull; "analog" once a value in between has been seen.
        for (key, t, fallback) in [("L2", pad.leftTrigger, "l2.rectangle.roundedtop"), ("R2", pad.rightTrigger, "r2.rectangle.roundedtop")] {
            s.values[key] = t.value
            if symbols[key] == nil { symbols[key] = Self.symbol(t, fallback) }
            if t.value > 0.08 && t.value < 0.92, !analog.contains(key) { analog.insert(key) }
            if t.value >= 0.97 { mark(key) }
        }

        // Sticks: tested once pushed to the edge most of the way round.
        s.lx = pad.leftThumbstick.xAxis.value; s.ly = pad.leftThumbstick.yAxis.value
        s.rx = pad.rightThumbstick.xAxis.value; s.ry = pad.rightThumbstick.yAxis.value
        if record(s.lx, s.ly, into: &reachL) { mark(String(localized: "L STICK")) }
        if record(s.rx, s.ry, into: &reachR) { mark(String(localized: "R STICK")) }
        now = s
    }

    /// Notes how far the stick reached at this angle. True once it has been round the edge.
    private func record(_ x: Float, _ y: Float, into reach: inout [Float]) -> Bool {
        let mag = min(1, (x * x + y * y).squareRoot())
        if mag > 0.2 {
            let angle = atan2(y, x)
            let i = Int(((angle + .pi) / (2 * .pi)) * Float(Self.buckets)) % Self.buckets
            if mag > reach[i] { reach[i] = mag }
        }
        return reach.filter { $0 >= 0.85 }.count >= Self.buckets * 3 / 4
    }

    private static func symbol(_ e: GCControllerElement, _ fallback: String) -> String {
        if let name = e.sfSymbolsName, UIImage(systemName: name) != nil { return name }
        return fallback
    }

    func symbol(_ key: String) -> String { symbols[key] ?? "circle" }
    func value(_ key: String) -> Float { now.values[key] ?? 0 }
    func pressed(_ key: String) -> Bool { value(key) > 0.5 }
}

/// The controller test, full screen: the controller lighting up as you press, and a board that
/// ticks off every input once it's been tried. Buttons don't navigate here: hold Back to leave.
struct HelixControllerTestView: View {
    let onClose: () -> Void
    @ObservedObject private var input = HelixInput.shared
    @State private var tester = HelixPadTester()
    @State private var backSince: Date?
    @State private var holdProgress: Double = 0

    var body: some View {
        GeometryReader { g in
            let wide = g.size.width > g.size.height
            VStack(alignment: .leading, spacing: wide ? 10 : 16) {
                topBar
                if let c = input.controller, c.extendedGamepad != nil {
                    if wide {
                        HStack(alignment: .top, spacing: 22) {
                            VStack(spacing: 12) {
                                HelixPadDrawing(tester: tester)
                                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                                leaveHint
                            }
                            HelixTestBoard(tester: tester, compact: true)
                                .frame(width: min(g.size.width * 0.52, 560))
                        }
                    } else {
                        ScrollView(showsIndicators: false) {
                            VStack(spacing: 18) {
                                HelixPadDrawing(tester: tester).frame(height: min(260, g.size.width * 0.6))
                                HelixTestBoard(tester: tester, compact: false)
                                leaveHint
                            }
                            .padding(.bottom, 24)
                        }
                    }
                } else {
                    noController.frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .padding(.horizontal, wide ? 28 : 20)
            .padding(.top, wide ? 12 : 8)
        }
        .background {
            ZStack {
                Helix.ink
                RadialGradient(colors: [Helix.cream.opacity(0.12), .clear], center: .topLeading, startRadius: 0, endRadius: 520)
            }
            .ignoresSafeArea()
        }
        .onAppear { input.suspended = true; tester.start() }
        .onDisappear { input.suspended = false; tester.stop() }
        .task {
            // Hold Back for a second to leave (a quick press is just part of the test).
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(40))
                if input.button(for: .back)?.isPressed == true {
                    let since = backSince ?? Date()
                    backSince = since
                    holdProgress = min(Date().timeIntervalSince(since) / 1.0, 1)
                    if holdProgress >= 1 { onClose(); return }
                } else {
                    backSince = nil
                    holdProgress = 0
                }
            }
        }
    }

    private var topBar: some View {
        HStack(spacing: 14) {
            Button(action: onClose) {
                HStack(spacing: 6) {
                    Image(systemName: "chevron.left").font(.system(size: 12, weight: .bold))
                    Text("Settings").font(.system(size: 14, weight: .semibold))
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 12).frame(height: 32)
                .background(.white.opacity(0.1), in: Capsule())
            }
            .buttonStyle(HelixPressStyle())
            Text("CONTROLLER TEST").font(.system(size: 15, weight: .heavy)).tracking(3).foregroundStyle(Helix.cream)
                .lineLimit(1).minimumScaleFactor(0.6)
            Spacer()
            if let c = input.controller {
                HStack(spacing: 8) {
                    Image(systemName: HelixInput.glyph(of: c)).font(.system(size: 14, weight: .bold))
                    VStack(alignment: .trailing, spacing: 1) {
                        Text(HelixInput.name(of: c)).font(.system(size: 12, weight: .semibold)).lineLimit(1)
                        Text(details(c)).font(.system(size: 10)).foregroundStyle(.white.opacity(0.5)).lineLimit(1)
                    }
                }
                .foregroundStyle(.white.opacity(0.85))
            }
        }
    }

    private func details(_ c: GCController) -> String {
        var parts: [String] = [c.isAttachedToDevice ? String(localized: "Attached") : String(localized: "Wireless")]
        if let b = c.battery, b.batteryState != .unknown {
            parts.append("\(Int(b.batteryLevel * 100))%" + (b.batteryState == .charging ? String(localized: " charging") : ""))
        }
        return parts.joined(separator: " · ")
    }

    private var leaveHint: some View {
        HStack(spacing: 8) {
            ZStack {
                Circle().stroke(.white.opacity(0.15), lineWidth: 3)
                Circle().trim(from: 0, to: holdProgress).stroke(Helix.cream, style: StrokeStyle(lineWidth: 3, lineCap: .round)).rotationEffect(.degrees(-90))
                if let g = input.glyph(for: .back) { Image(systemName: g).font(.system(size: 10, weight: .bold)).foregroundStyle(.white) }
            }
            .frame(width: 24, height: 24)
            Text("Hold to leave").font(.system(size: 11, weight: .semibold, design: .monospaced)).foregroundStyle(.white.opacity(0.55))
        }
    }

    private var noController: some View {
        VStack(spacing: 10) {
            Image(systemName: "gamecontroller").font(.system(size: 44)).foregroundStyle(Helix.cream.opacity(0.7))
            Text("No controller connected").font(.headline).foregroundStyle(.white)
            Text("Pair one in iOS Settings → Bluetooth (PlayStation: hold PS and Create; Xbox: hold the pair button), or plug in a Backbone. It appears here straight away.")
                .font(.subheadline).foregroundStyle(.white.opacity(0.55)).multilineTextAlignment(.center)
                .frame(maxWidth: 460)
            if input.keyboard {
                Label("\(input.keyboardName) connected. Escape goes back.", systemImage: "keyboard")
                    .font(.footnote).foregroundStyle(.white.opacity(0.5)).padding(.top, 6)
            }
        }
    }
}

// MARK: Board

/// Progress, the sticks, the triggers and every button, each ticked off once it's been tried.
private struct HelixTestBoard: View {
    let tester: HelixPadTester
    let compact: Bool

    var body: some View {
        let done = HelixPadTester.all.filter { tester.tested.contains($0) }.count
        let total = HelixPadTester.all.count
        VStack(spacing: compact ? 8 : 10) {
            // Progress.
            HStack(spacing: 10) {
                ZStack {
                    Circle().stroke(.white.opacity(0.15), lineWidth: 2.5)
                    Circle().trim(from: 0, to: CGFloat(done) / CGFloat(total))
                        .stroke(Helix.ready, style: StrokeStyle(lineWidth: 2.5, lineCap: .round)).rotationEffect(.degrees(-90))
                }
                .frame(width: 18, height: 18)
                .animation(.snappy, value: done)
                Text(done == total ? String(localized: "ALL \(total) INPUTS WORK") : String(localized: "\(done) / \(total) INPUTS TESTED"))
                    .font(.system(size: 12, weight: .bold, design: .monospaced)).foregroundStyle(done == total ? Helix.ready : .white.opacity(0.85))
                Spacer()
                if done > 0 {
                    Button("RESET") { withAnimation(.snappy) { tester.reset() } }
                        .font(.system(size: 11, weight: .bold, design: .monospaced)).foregroundStyle(Helix.cream)
                }
            }
            .padding(.horizontal, 14).frame(height: compact ? 38 : 44)
            .background(tile(done == total))

            // Sticks and triggers.
            HStack(spacing: 8) {
                HelixStickTile(title: String(localized: "L STICK"), x: tester.now.lx, y: tester.now.ly, reach: tester.reachL,
                               click: tester.pressed("L3"), done: tester.tested.contains("L STICK"))
                HelixStickTile(title: String(localized: "R STICK"), x: tester.now.rx, y: tester.now.ry, reach: tester.reachR,
                               click: tester.pressed("R3"), done: tester.tested.contains("R STICK"))
                VStack(spacing: 8) {
                    triggerTile("L2"); triggerTile("R2")
                }
            }
            .frame(height: compact ? 150 : 170)

            // Buttons.
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 7), spacing: 6) {
                ForEach(HelixPadTester.buttonKeys, id: \.self) { key in buttonTile(key) }
            }
        }
    }

    private func tile(_ done: Bool) -> some View {
        RoundedRectangle(cornerRadius: 14, style: .continuous)
            .fill(done ? Helix.ready.opacity(0.08) : .white.opacity(0.05))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(done ? Helix.ready.opacity(0.6) : .white.opacity(0.1), lineWidth: 1))
    }

    private func triggerTile(_ key: String) -> some View {
        let v = tester.value(key)
        let done = tester.tested.contains(key)
        return VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 5) {
                Image(systemName: tester.symbol(key)).font(.system(size: 12, weight: .semibold))
                if done { Image(systemName: "checkmark").font(.system(size: 9, weight: .heavy)).foregroundStyle(Helix.ready) }
                Spacer()
                Text("\(Int((v * 100).rounded()))%").font(.system(size: 11, weight: .bold, design: .monospaced)).monospacedDigit()
            }
            .foregroundStyle(.white.opacity(0.85))
            GeometryReader { g in
                ZStack(alignment: .leading) {
                    Capsule().fill(.white.opacity(0.1))
                    Capsule().fill(v > 0 ? Helix.cream : .clear).frame(width: g.size.width * CGFloat(v))
                }
            }
            .frame(height: 6)
            Text(tester.analog.contains(key) ? "ANALOG" : " ").font(.system(size: 8, weight: .bold, design: .monospaced))
                .tracking(1).foregroundStyle(Helix.ready.opacity(0.8))
        }
        .padding(.horizontal, 10).padding(.vertical, 8)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(tile(done))
    }

    private func buttonTile(_ key: String) -> some View {
        let on = tester.pressed(key)
        let done = tester.tested.contains(key)
        return ZStack(alignment: .topTrailing) {
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(on ? Helix.cream : done ? Helix.ready.opacity(0.1) : .white.opacity(0.05))
                .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(done ? Helix.ready.opacity(0.6) : .white.opacity(0.1), lineWidth: 1))
            Image(systemName: tester.symbol(key))
                .font(.system(size: compact ? 15 : 17, weight: .semibold))
                .foregroundStyle(on ? Helix.ink : .white.opacity(done ? 0.95 : 0.6))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            if done && !on {
                Image(systemName: "checkmark").font(.system(size: 7, weight: .heavy)).foregroundStyle(Helix.ready).padding(5)
            }
        }
        .frame(height: compact ? 40 : 46)
        .scaleEffect(on ? 0.94 : 1)
        .animation(.snappy(duration: 0.12), value: on)
    }
}

/// A stick: where it is now, and the shape of everywhere it has reached (a full circle once it's been round).
private struct HelixStickTile: View {
    let title: String
    let x: Float, y: Float
    let reach: [Float]
    let click: Bool
    let done: Bool

    var body: some View {
        VStack(spacing: 6) {
            HStack(spacing: 4) {
                if done { Image(systemName: "checkmark").font(.system(size: 9, weight: .heavy)).foregroundStyle(Helix.ready) }
                Text(title).font(.system(size: 10, weight: .bold, design: .monospaced)).tracking(1)
                    .foregroundStyle(done ? Helix.ready : .white.opacity(0.7))
            }
            GeometryReader { g in
                let side = min(g.size.width, g.size.height)
                let r = side / 2
                ZStack {
                    Circle().fill(.white.opacity(0.04))
                    // Everywhere the stick has reached.
                    Path { p in
                        for i in 0..<reach.count {
                            let a = (Double(i) + 0.5) / Double(reach.count) * 2 * .pi - .pi
                            let m = CGFloat(reach[i]) * r
                            let pt = CGPoint(x: r + cos(a) * m, y: r - sin(a) * m)
                            if i == 0 { p.move(to: pt) } else { p.addLine(to: pt) }
                        }
                        p.closeSubpath()
                    }
                    .fill((done ? Helix.ready : Helix.cream).opacity(0.18))
                    Circle().strokeBorder(click ? Helix.cream : (done ? Helix.ready.opacity(0.7) : .white.opacity(0.2)), lineWidth: click ? 3 : 1.5)
                    Rectangle().fill(.white.opacity(0.08)).frame(width: 1)
                    Rectangle().fill(.white.opacity(0.08)).frame(height: 1)
                    Circle().fill(Helix.cream).frame(width: side * 0.16, height: side * 0.16)
                        .shadow(color: Helix.cream.opacity(0.7), radius: 6)
                        .offset(x: CGFloat(x) * (r - side * 0.08), y: -CGFloat(y) * (r - side * 0.08))
                }
                .frame(width: side, height: side)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            Text(String(format: "%+.2f %+.2f", x, y)).font(.system(size: 9, design: .monospaced)).monospacedDigit()
                .foregroundStyle(.white.opacity(0.45))
        }
        .padding(8)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(done ? Helix.ready.opacity(0.08) : .white.opacity(0.05))
                .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(done ? Helix.ready.opacity(0.6) : .white.opacity(0.1), lineWidth: 1))
        )
    }
}

// MARK: Drawing

/// Which controller to draw.
enum HelixPadStyle {
    case dualSense, backbone, xbox, generic

    static func of(_ c: GCController?) -> HelixPadStyle {
#if DEBUG && targetEnvironment(simulator)
        switch UserDefaults.standard.string(forKey: "helix.debug.padStyle") {
        case "dualsense": return .dualSense
        case "backbone": return .backbone
        case "xbox": return .xbox
        default: break
        }
#endif
        guard let c else { return .generic }
        let vendor = (c.vendorName ?? "") + " " + c.productCategory
        if vendor.localizedCaseInsensitiveContains("backbone") { return .backbone }
        if c.extendedGamepad is GCDualSenseGamepad || c.extendedGamepad is GCDualShockGamepad { return .dualSense }
        if c.extendedGamepad is GCXboxGamepad { return .xbox }
        return .generic
    }

    /// Where everything sits, as fractions of the drawing's width and height.
    struct Layout {
        var aspect: CGFloat          // height ÷ width of the body
        var dpad: CGPoint, face: CGPoint
        var lStick: CGPoint, rStick: CGPoint
        var options: CGPoint, menu: CGPoint, home: CGPoint
        var lShoulderX: CGFloat, rShoulderX: CGFloat
        var size: CGFloat = 1        // button size multiplier
    }

    var layout: Layout {
        switch self {
        case .dualSense:
            // Touchpad in the middle, Create and Options beside it, sticks low and level, PS between them.
            return Layout(aspect: 0.62, dpad: .init(x: 0.2, y: 0.42), face: .init(x: 0.8, y: 0.42),
                          lStick: .init(x: 0.37, y: 0.68), rStick: .init(x: 0.63, y: 0.68),
                          options: .init(x: 0.285, y: 0.2), menu: .init(x: 0.715, y: 0.2), home: .init(x: 0.5, y: 0.64),
                          lShoulderX: 0.2, rShoulderX: 0.8)
        case .backbone:
            // Left grip: stick, cross D-pad, then ··· and screenshot. Right grip: face buttons, stick, then home and ≡.
            return Layout(aspect: 0.53, dpad: .init(x: 0.144, y: 0.54), face: .init(x: 0.856, y: 0.25),
                          lStick: .init(x: 0.123, y: 0.24), rStick: .init(x: 0.849, y: 0.56),
                          options: .init(x: 0.107, y: 0.8), menu: .init(x: 0.886, y: 0.8), home: .init(x: 0.808, y: 0.75),
                          lShoulderX: 0.135, rShoulderX: 0.865, size: 0.95)
        case .xbox:
            // Offset sticks: left stick high, D-pad low; face buttons high, right stick low.
            return Layout(aspect: 0.52, dpad: .init(x: 0.36, y: 0.66), face: .init(x: 0.75, y: 0.36),
                          lStick: .init(x: 0.25, y: 0.38), rStick: .init(x: 0.64, y: 0.66),
                          options: .init(x: 0.42, y: 0.38), menu: .init(x: 0.58, y: 0.38), home: .init(x: 0.5, y: 0.2),
                          lShoulderX: 0.22, rShoulderX: 0.78)
        case .generic:
            return Layout(aspect: 0.52, dpad: .init(x: 0.25, y: 0.38), face: .init(x: 0.75, y: 0.38),
                          lStick: .init(x: 0.36, y: 0.66), rStick: .init(x: 0.64, y: 0.66),
                          options: .init(x: 0.41, y: 0.25), menu: .init(x: 0.59, y: 0.25), home: .init(x: 0.5, y: 0.44),
                          lShoulderX: 0.22, rShoulderX: 0.78)
        }
    }
}

/// The connected controller as line art, lighting up in the theme colour as you press.
private struct HelixPadDrawing: View {
    let tester: HelixPadTester
    @ObservedObject private var input = HelixInput.shared

    init(tester: HelixPadTester) { self.tester = tester }

    private static let line = Color.white.opacity(0.85)
    private static let faint = Color.white.opacity(0.45)

    var body: some View {
        let style = HelixPadStyle.of(input.controller)
        let l = style.layout
        GeometryReader { g in
            // Fit the body, leaving room above it for the triggers.
            let w = min(g.size.width, g.size.height / (l.aspect + 0.16))
            let h = w * l.aspect
            let k = l.size
            ZStack {
                shell(style, w, h)
                trigger("L2", w * k).position(x: w * l.lShoulderX, y: -w * 0.07)
                trigger("R2", w * k).position(x: w * l.rShoulderX, y: -w * 0.07)
                bumper("L1", w * k).position(x: w * l.lShoulderX, y: -w * 0.012)
                bumper("R1", w * k).position(x: w * l.rShoulderX, y: -w * 0.012)
                let solid = style == .backbone
                Group {
                    if solid { crossPad(w * k) } else { dpad(w * k) }
                }
                .position(x: w * l.dpad.x, y: h * l.dpad.y)
                face(w * k, solid: solid).position(x: w * l.face.x, y: h * l.face.y)
                small("OPTIONS", w * k, tall: style == .dualSense, solid: solid).position(x: w * l.options.x, y: h * l.options.y)
                small("MENU", w * k, tall: style == .dualSense, solid: solid).position(x: w * l.menu.x, y: h * l.menu.y)
                home(style, w * k).position(x: w * l.home.x, y: h * l.home.y)
                if solid {
                    // The screenshot button: iOS keeps it to itself, so it's drawn but never lights.
                    Image(systemName: "viewfinder.circle").font(.system(size: w * k * 0.042))
                        .foregroundStyle(Self.line.opacity(0.5))
                        .position(x: w * 0.182, y: h * 0.75)
                }
                stick(tester.now.lx, tester.now.ly, click: tester.pressed("L3"), w * k, solid: solid).position(x: w * l.lStick.x, y: h * l.lStick.y)
                stick(tester.now.rx, tester.now.ry, click: tester.pressed("R3"), w * k, solid: solid).position(x: w * l.rStick.x, y: h * l.rStick.y)
            }
            .frame(width: w, height: h)
            .position(x: g.size.width / 2, y: g.size.height / 2 + w * 0.06)
            .animation(.smooth, value: style)
        }
    }

    // MARK: Bodies

    @ViewBuilder
    private func shell(_ style: HelixPadStyle, _ w: CGFloat, _ h: CGFloat) -> some View {
        switch style {
        case .dualSense:
            ZStack {
                outline(HelixDualSenseShape(), w, h)
                // The touchpad, its edge glowing in the theme colour like the light bar.
                let pad = HelixTouchpadShape()
                pad.fill(tester.pressed("TOUCHPAD") ? Helix.cream.opacity(0.35) : .white.opacity(0.03))
                    .overlay(pad.stroke(Self.line, lineWidth: 1.5))
                    .frame(width: w * 0.36, height: h * 0.36)
                    .position(x: w * 0.5, y: h * 0.3)
                    .shadow(color: Helix.cream.opacity(0.45), radius: 8)
                touchPoint(w, h)
            }
        case .backbone:
            ZStack {
                // The bridge the phone clamps into: a solid band with a split down the middle
                // and a clamp tab at each end.
                let bridge = RoundedRectangle(cornerRadius: h * 0.03, style: .continuous)
                bridge.fill(.white.opacity(0.13))
                    .overlay(bridge.stroke(Self.line, lineWidth: 1.5))
                    .overlay(Rectangle().fill(Self.line).frame(width: 1.5))
                    .overlay(
                        Text("HELIX").font(.system(size: w * 0.024, weight: .heavy)).tracking(w * 0.005)
                            .foregroundStyle(Helix.cream).offset(x: -w * 0.11)
                    )
                    .frame(width: w * 0.5, height: h * 0.38)
                    .position(x: w / 2, y: h * 0.47)
                ForEach([0.3, 0.7], id: \.self) { x in
                    let tab = RoundedRectangle(cornerRadius: w * 0.012, style: .continuous)
                    tab.fill(.white.opacity(0.08)).overlay(tab.stroke(Self.line, lineWidth: 1.2))
                        .frame(width: w * 0.05, height: h * 0.26)
                        .position(x: w * x, y: h * 0.47)
                }
                grip(left: true, w, h).position(x: w * 0.135, y: h / 2)
                grip(left: false, w, h).position(x: w * 0.865, y: h / 2)
            }
        case .xbox, .generic:
            outline(HelixPadShape(), w, h)
        }
    }

    private func outline<S: Shape>(_ shape: S, _ w: CGFloat, _ h: CGFloat) -> some View {
        shape
            .fill(.white.opacity(0.03))
            .overlay(shape.stroke(Self.line, style: StrokeStyle(lineWidth: 1.8, lineJoin: .round)))
            .frame(width: w, height: h)
            .shadow(color: Helix.cream.opacity(0.15), radius: 24)
    }

    /// One Backbone grip: rounded on the outside, with a solid band down the inner edge where it holds the phone.
    private func grip(left: Bool, _ w: CGFloat, _ h: CGFloat) -> some View {
        let gw = w * 0.27
        let outer = UnevenRoundedRectangle(topLeadingRadius: left ? gw * 0.42 : gw * 0.16,
                                           bottomLeadingRadius: left ? gw * 0.5 : gw * 0.4,
                                           bottomTrailingRadius: left ? gw * 0.4 : gw * 0.5,
                                           topTrailingRadius: left ? gw * 0.16 : gw * 0.42, style: .continuous)
        let band = UnevenRoundedRectangle(topLeadingRadius: left ? gw * 0.04 : gw * 0.16,
                                          bottomLeadingRadius: left ? gw * 0.04 : gw * 0.4,
                                          bottomTrailingRadius: left ? gw * 0.4 : gw * 0.04,
                                          topTrailingRadius: left ? gw * 0.16 : gw * 0.04, style: .continuous)
        return ZStack(alignment: left ? .trailing : .leading) {
            outer.fill(.white.opacity(0.04))
            band.fill(.white.opacity(0.16)).overlay(band.stroke(Self.line, lineWidth: 1.4))
                .frame(width: gw * 0.13)
            outer.stroke(Self.line, lineWidth: 1.8)
        }
            .clipShape(outer.inset(by: -1))
            .frame(width: gw, height: h)
            .shadow(color: Helix.cream.opacity(0.12), radius: 20)
    }

    /// A finger on the DualSense touchpad.
    @ViewBuilder
    private func touchPoint(_ w: CGFloat, _ h: CGFloat) -> some View {
        if let p = tester.touch {
            Circle().fill(Helix.cream).frame(width: w * 0.022, height: w * 0.022)
                .shadow(color: Helix.cream, radius: 6)
                .position(x: w * 0.5 + CGFloat(p.x) * w * 0.16, y: h * 0.3 - CGFloat(p.y) * h * 0.16)
        }
    }

    // MARK: Parts

    private func trigger(_ key: String, _ w: CGFloat) -> some View {
        let v = CGFloat(tester.value(key))
        let shape = UnevenRoundedRectangle(topLeadingRadius: w * 0.03, bottomLeadingRadius: w * 0.008,
                                           bottomTrailingRadius: w * 0.008, topTrailingRadius: w * 0.03, style: .continuous)
        return ZStack(alignment: .bottom) {
            shape.fill(.white.opacity(0.03))
            shape.fill(Helix.cream).frame(height: w * 0.07 * v)
            shape.stroke(Self.line, lineWidth: 1.4)
        }
        .frame(width: w * 0.13, height: w * 0.07)
        .overlay(Text(key).font(.system(size: w * 0.024, weight: .bold, design: .monospaced)).foregroundStyle(v > 0.5 ? Helix.ink : Self.faint))
    }

    private func bumper(_ key: String, _ w: CGFloat) -> some View {
        let on = tester.pressed(key)
        return Capsule().fill(on ? Helix.cream : .white.opacity(0.03))
            .overlay(Capsule().stroke(Self.line, lineWidth: 1.4))
            .frame(width: w * 0.15, height: w * 0.03)
            .overlay(Text(key).font(.system(size: w * 0.02, weight: .bold, design: .monospaced)).foregroundStyle(on ? Helix.ink : Self.faint))
    }

    /// Four separate arrow buttons, as on PlayStation pads.
    private func dpad(_ w: CGFloat) -> some View {
        let s = w * 0.05
        return VStack(spacing: s * 0.12) {
            arm("UP", "arrowtriangle.up.fill", s)
            HStack(spacing: s * 1.12) { arm("LEFT", "arrowtriangle.left.fill", s); arm("RIGHT", "arrowtriangle.right.fill", s) }
            arm("DOWN", "arrowtriangle.down.fill", s)
        }
    }

    /// A one-piece cross D-pad (Backbone, Xbox style): one outline, each arm lighting on its own.
    private func crossPad(_ w: CGFloat) -> some View {
        let s = w * 0.048
        let cross = HelixCrossShape()
        return ZStack {
            cross.fill(.white.opacity(0.05))
            ForEach([("UP", CGSize(width: 0, height: -s)), ("DOWN", CGSize(width: 0, height: s)),
                     ("LEFT", CGSize(width: -s, height: 0)), ("RIGHT", CGSize(width: s, height: 0))], id: \.0) { key, offset in
                RoundedRectangle(cornerRadius: s * 0.2, style: .continuous)
                    .fill(tester.pressed(key) ? Helix.cream : .clear)
                    .frame(width: s * 0.94, height: s * 0.94)
                    .offset(offset)
            }
            cross.stroke(Self.line, style: StrokeStyle(lineWidth: 1.6, lineJoin: .round))
            ForEach([("UP", "arrowtriangle.up.fill", CGSize(width: 0, height: -s * 1.1)), ("DOWN", "arrowtriangle.down.fill", CGSize(width: 0, height: s * 1.1)),
                     ("LEFT", "arrowtriangle.left.fill", CGSize(width: -s * 1.1, height: 0)), ("RIGHT", "arrowtriangle.right.fill", CGSize(width: s * 1.1, height: 0))], id: \.0) { key, symbol, offset in
                Image(systemName: symbol).font(.system(size: s * 0.3))
                    .foregroundStyle(tester.pressed(key) ? Helix.ink : Self.faint)
                    .offset(offset)
            }
        }
        .frame(width: s * 3, height: s * 3)
    }

    private func arm(_ key: String, _ symbol: String, _ s: CGFloat) -> some View {
        let on = tester.pressed(key)
        let shape = RoundedRectangle(cornerRadius: s * 0.28, style: .continuous)
        return Image(systemName: symbol).font(.system(size: s * 0.34))
            .foregroundStyle(on ? Helix.ink : Self.faint)
            .frame(width: s, height: s)
            .background(shape.fill(on ? Helix.cream : .clear))
            .overlay(shape.stroke(Self.line, lineWidth: 1.3))
    }

    private func face(_ w: CGFloat, solid: Bool) -> some View {
        let s = w * 0.056
        return VStack(spacing: s * 0.05) {
            faceButton("Y", s, solid: solid)
            HStack(spacing: s * 0.95) { faceButton("X", s, solid: solid); faceButton("B", s, solid: solid) }
            faceButton("A", s, solid: solid)
        }
    }

    /// Outline buttons for line art; solid ones (the symbol cut out of a filled circle) for the Backbone.
    private func faceButton(_ key: String, _ s: CGFloat, solid: Bool) -> some View {
        let on = tester.pressed(key)
        if solid {
            return AnyView(Image(systemName: Self.filled(tester.symbol(key))).font(.system(size: s * 0.95))
                .foregroundStyle(on ? Helix.cream : Self.line)
                .frame(width: s, height: s)
                .shadow(color: on ? Helix.cream.opacity(0.8) : .clear, radius: 8))
        }
        return AnyView(faceOutline(key, s, on))
    }

    private static func filled(_ name: String) -> String {
        name.hasSuffix(".fill") || UIImage(systemName: name + ".fill") == nil ? name : name + ".fill"
    }

    private func faceOutline(_ key: String, _ s: CGFloat, _ on: Bool) -> some View {
        Image(systemName: tester.symbol(key)).font(.system(size: s * 0.62, weight: .regular))
            .symbolRenderingMode(.monochrome)
            .foregroundStyle(on ? Helix.ink : Self.line)
            .frame(width: s, height: s)
            .background(Circle().fill(on ? Helix.cream : .clear))
            .shadow(color: on ? Helix.cream.opacity(0.8) : .clear, radius: 8)
    }

    private func small(_ key: String, _ w: CGFloat, tall: Bool, solid: Bool = false) -> some View {
        let on = tester.pressed(key)
        if solid {
            // Backbone: the small buttons are outlined rings; they fill in when pressed.
            let symbol = on ? Self.filled(tester.symbol(key)) : tester.symbol(key)
            return AnyView(Image(systemName: symbol).font(.system(size: w * 0.042, weight: .regular))
                .foregroundStyle(on ? Helix.cream : Self.line)
                .opacity(tester.now.values[key] == nil ? 0.3 : 1))
        }
        return AnyView(smallOutline(key, w, tall: tall, on: on))
    }

    private func smallOutline(_ key: String, _ w: CGFloat, tall: Bool, on: Bool) -> some View {
        let size = tall ? CGSize(width: w * 0.022, height: w * 0.04) : CGSize(width: w * 0.04, height: w * 0.04)
        return ZStack {
            Capsule().fill(on ? Helix.cream : .clear)
            Capsule().stroke(Self.line, lineWidth: 1.2)
            if !tall {
                Image(systemName: tester.symbol(key)).font(.system(size: w * 0.02, weight: .semibold))
                    .foregroundStyle(on ? Helix.ink : Self.faint)
            }
        }
        .frame(width: size.width, height: size.height)
        .opacity(tester.now.values[key] == nil ? 0.3 : 1)
    }

    @ViewBuilder
    private func home(_ style: HelixPadStyle, _ w: CGFloat) -> some View {
        let on = tester.pressed("HOME")
        if style == .dualSense {
            // The PS button: just the logo between the sticks.
            Image(systemName: "playstation.logo").font(.system(size: w * 0.032, weight: .semibold))
                .foregroundStyle(on ? Helix.cream : Self.line)
                .shadow(color: on ? Helix.cream : .clear, radius: 8)
        } else {
            if style == .backbone {
                Image(systemName: "house.circle.fill").font(.system(size: w * 0.04))
                    .foregroundStyle(on ? Helix.cream : Helix.cream.opacity(0.7))
            } else {
            Circle().fill(on ? Helix.cream : .clear)
                .overlay(Circle().stroke(Self.line, lineWidth: 1.2))
                .overlay(Image(systemName: style == .backbone ? "house.fill" : "circle.fill")
                    .font(.system(size: w * 0.016)).foregroundStyle(on ? Helix.ink : Self.line))
                .frame(width: w * 0.04, height: w * 0.04)
            }
        }
    }

    private func stick(_ x: Float, _ y: Float, click: Bool, _ w: CGFloat, solid: Bool = false) -> some View {
        let r = w * 0.058
        let moved = (abs(x) + abs(y)) > 0.1
        if solid {
            // A solid cap, as on the Backbone, sliding with the stick.
            let cap: Color = click ? Helix.cream : (moved ? Helix.cream.opacity(0.85) : Self.line)
            let glow: Color = (moved || click) ? Helix.cream.opacity(0.7) : .clear
            let dx: CGFloat = CGFloat(x) * r * 0.3
            let dy: CGFloat = -CGFloat(y) * r * 0.3
            let d: CGFloat = r * 1.65
            let view = Circle().fill(cap)
                .frame(width: d, height: d)
                .offset(x: dx, y: dy)
                .shadow(color: glow, radius: 10)
                .frame(width: r * 2, height: r * 2)
            return AnyView(view)
        }
        return AnyView(ZStack {
            Circle().stroke(Self.faint, lineWidth: 1.2)
            // The cap: a ring with a dished centre, moving with the stick.
            ZStack {
                Circle().fill(click ? Helix.cream : Color.black.opacity(0.6))
                Circle().stroke(moved || click ? Helix.cream : Self.line, lineWidth: 1.8)
                Circle().stroke(click ? Helix.ink.opacity(0.5) : Self.faint, lineWidth: 1).padding(r * 0.28)
            }
            .frame(width: r * 1.5, height: r * 1.5)
            .offset(x: CGFloat(x) * r * 0.32, y: -CGFloat(y) * r * 0.32)
            .shadow(color: moved ? Helix.cream.opacity(0.6) : .clear, radius: 8)
        }
        .frame(width: r * 2, height: r * 2))
    }
}

/// A rounded body with two grips curving down (Xbox and others).
private struct HelixPadShape: Shape {
    func path(in rect: CGRect) -> Path {
        let w = rect.width, h = rect.height
        var p = Path()
        p.move(to: CGPoint(x: w * 0.18, y: 0))
        p.addLine(to: CGPoint(x: w * 0.82, y: 0))
        p.addCurve(to: CGPoint(x: w, y: h * 0.62), control1: CGPoint(x: w * 0.97, y: 0), control2: CGPoint(x: w, y: h * 0.3))
        p.addCurve(to: CGPoint(x: w * 0.84, y: h), control1: CGPoint(x: w, y: h * 0.92), control2: CGPoint(x: w * 0.93, y: h))
        p.addCurve(to: CGPoint(x: w * 0.66, y: h * 0.8), control1: CGPoint(x: w * 0.76, y: h), control2: CGPoint(x: w * 0.72, y: h * 0.86))
        p.addLine(to: CGPoint(x: w * 0.34, y: h * 0.8))
        p.addCurve(to: CGPoint(x: w * 0.16, y: h), control1: CGPoint(x: w * 0.28, y: h * 0.86), control2: CGPoint(x: w * 0.24, y: h))
        p.addCurve(to: CGPoint(x: 0, y: h * 0.62), control1: CGPoint(x: w * 0.07, y: h), control2: CGPoint(x: 0, y: h * 0.92))
        p.addCurve(to: CGPoint(x: w * 0.18, y: 0), control1: CGPoint(x: 0, y: h * 0.3), control2: CGPoint(x: w * 0.03, y: 0))
        p.closeSubpath()
        return p
    }
}

/// DualSense-style body: raised shoulders either side of a flatter top, round wide wings, and long
/// grips that flare out and down. One half is described, then traced back mirrored, so both sides match.
private struct HelixDualSenseShape: Shape {
    /// The left half from the top centre to the bottom centre, as cubic curves: (to, control 1, control 2).
    private static let half: [(CGPoint, CGPoint, CGPoint)] = [
        (.init(x: 0.30, y: 0.09), .init(x: 0.42, y: 0.10), .init(x: 0.36, y: 0.11)),   // top edge
        (.init(x: 0.10, y: 0.10), .init(x: 0.24, y: 0.04), .init(x: 0.14, y: 0.03)),   // shoulder hump
        (.init(x: 0.02, y: 0.55), .init(x: 0.05, y: 0.18), .init(x: 0.02, y: 0.36)),   // wing
        (.init(x: 0.11, y: 0.99), .init(x: 0.01, y: 0.78), .init(x: 0.04, y: 0.98)),   // down the grip
        (.init(x: 0.24, y: 0.86), .init(x: 0.18, y: 1.00), .init(x: 0.21, y: 0.93)),   // grip end
        (.init(x: 0.34, y: 0.76), .init(x: 0.27, y: 0.80), .init(x: 0.30, y: 0.76)),   // inside of the grip
        (.init(x: 0.50, y: 0.78), .init(x: 0.40, y: 0.76), .init(x: 0.45, y: 0.78)),   // underside
    ]

    func path(in rect: CGRect) -> Path {
        let w = rect.width, h = rect.height
        func pt(_ q: CGPoint, mirrored: Bool = false) -> CGPoint {
            CGPoint(x: (mirrored ? 1 - q.x : q.x) * w, y: q.y * h)
        }
        let top = CGPoint(x: 0.5, y: 0.10)
        var p = Path()
        p.move(to: pt(top))
        for (to, c1, c2) in Self.half { p.addCurve(to: pt(to), control1: pt(c1), control2: pt(c2)) }
        // Back up the right side: the same curves reversed and mirrored.
        let starts = [top] + Self.half.map(\.0)
        for i in stride(from: Self.half.count - 1, through: 0, by: -1) {
            let (_, c1, c2) = Self.half[i]
            p.addCurve(to: pt(starts[i], mirrored: true), control1: pt(c2, mirrored: true), control2: pt(c1, mirrored: true))
        }
        p.closeSubpath()
        return p
    }
}

/// The DualSense touchpad: wider at the top than the bottom, with rounded corners.
private struct HelixTouchpadShape: Shape {
    func path(in rect: CGRect) -> Path {
        let w = rect.width, h = rect.height
        let r = w * 0.08
        var p = Path()
        p.move(to: CGPoint(x: r, y: 0))
        p.addLine(to: CGPoint(x: w - r, y: 0))
        p.addQuadCurve(to: CGPoint(x: w - r * 0.4, y: r * 1.1), control: CGPoint(x: w, y: 0))
        p.addLine(to: CGPoint(x: w * 0.87, y: h - r))
        p.addQuadCurve(to: CGPoint(x: w * 0.87 - r * 1.2, y: h), control: CGPoint(x: w * 0.86, y: h))
        p.addLine(to: CGPoint(x: w * 0.13 + r * 1.2, y: h))
        p.addQuadCurve(to: CGPoint(x: w * 0.13, y: h - r), control: CGPoint(x: w * 0.14, y: h))
        p.addLine(to: CGPoint(x: r * 0.4, y: r * 1.1))
        p.addQuadCurve(to: CGPoint(x: r, y: 0), control: CGPoint(x: 0, y: 0))
        p.closeSubpath()
        return p
    }
}

/// A plus-shaped D-pad outline with softened corners.
private struct HelixCrossShape: Shape {
    func path(in rect: CGRect) -> Path {
        let a = rect.width / 3, w = rect.width
        let pts: [CGPoint] = [
            .init(x: a, y: 0), .init(x: 2 * a, y: 0), .init(x: 2 * a, y: a), .init(x: w, y: a),
            .init(x: w, y: 2 * a), .init(x: 2 * a, y: 2 * a), .init(x: 2 * a, y: w), .init(x: a, y: w),
            .init(x: a, y: 2 * a), .init(x: 0, y: 2 * a), .init(x: 0, y: a), .init(x: a, y: a),
        ]
        // Round every corner a little by cutting it with a short curve.
        let r = a * 0.22
        var p = Path()
        for i in 0..<pts.count {
            let prev = pts[(i + pts.count - 1) % pts.count], cur = pts[i], next = pts[(i + 1) % pts.count]
            func toward(_ from: CGPoint, _ to: CGPoint) -> CGPoint {
                let dx = to.x - from.x, dy = to.y - from.y
                let len = max(1, (dx * dx + dy * dy).squareRoot())
                return CGPoint(x: from.x + dx / len * r, y: from.y + dy / len * r)
            }
            let inPt = toward(cur, prev), outPt = toward(cur, next)
            if i == 0 { p.move(to: inPt) } else { p.addLine(to: inPt) }
            p.addQuadCurve(to: outPt, control: cur)
        }
        p.closeSubpath()
        return p
    }
}
