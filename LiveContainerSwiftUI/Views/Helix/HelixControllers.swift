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
            return category.localizedCaseInsensitiveContains("edge") ? "Sony DualSense Edge" : "Sony DualSense"
        }
        if c.extendedGamepad is GCDualShockGamepad { return "Sony DualShock 4" }
        if c.extendedGamepad is GCXboxGamepad {
            return category.localizedCaseInsensitiveContains("elite") ? "Xbox Elite Controller" : "Xbox Controller"
        }
        if category.localizedCaseInsensitiveContains("switch") || category.localizedCaseInsensitiveContains("joy-con") {
            return category.replacingOccurrences(of: "Nintendo ", with: "Nintendo ")
        }
        return vendor.isEmpty ? (category.isEmpty ? "Controller" : category) : vendor
    }

    /// The maker's logo where SF Symbols has one, else a generic controller.
    static func glyph(of c: GCController) -> String {
        let vendor = c.vendorName ?? ""
        if c.extendedGamepad is GCDualSenseGamepad || c.extendedGamepad is GCDualShockGamepad
            || vendor.localizedCaseInsensitiveContains("playstation") { return "playstation.logo" }
        if c.extendedGamepad is GCXboxGamepad || vendor.localizedCaseInsensitiveContains("xbox") { return "xbox.logo" }
        return "gamecontroller.fill"
    }

    var keyboardName: String {
        let name = GCKeyboard.coalesced?.vendorName ?? ""
        return name.isEmpty || name.caseInsensitiveCompare("keyboard") == .orderedSame ? "Keyboard" : name
    }
}

/// Next to HELIX: what's connected, in the wordmark's style.
struct HelixDeviceBadge: View {
    @ObservedObject private var input = HelixInput.shared

    var body: some View {
        HStack(spacing: 12) {
            if let c = input.controller {
                item(HelixInput.glyph(of: c), HelixInput.name(of: c))
            }
            if input.keyboard {
                item("keyboard", input.keyboardName)
            }
        }
        .animation(.snappy, value: input.controller?.vendorName)
        .animation(.snappy, value: input.keyboard)
    }

    private func item(_ glyph: String, _ name: String) -> some View {
        HStack(spacing: 5) {
            Image(systemName: glyph).font(.system(size: 12, weight: .bold))
            Text(name.uppercased()).font(.system(size: 11, weight: .heavy)).tracking(2)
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
    static let all = ["L STICK", "R STICK", "L2", "R2"] + buttonKeys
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
        if record(s.lx, s.ly, into: &reachL) { mark("L STICK") }
        if record(s.rx, s.ry, into: &reachR) { mark("R STICK") }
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
        var parts: [String] = [c.isAttachedToDevice ? "Attached" : "Wireless"]
        if let b = c.battery, b.batteryState != .unknown {
            parts.append("\(Int(b.batteryLevel * 100))%" + (b.batteryState == .charging ? " charging" : ""))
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
                Text(done == total ? "ALL \(total) INPUTS WORK" : "\(done) / \(total) INPUTS TESTED")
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
                HelixStickTile(title: "L STICK", x: tester.now.lx, y: tester.now.ly, reach: tester.reachL,
                               click: tester.pressed("L3"), done: tester.tested.contains("L STICK"))
                HelixStickTile(title: "R STICK", x: tester.now.rx, y: tester.now.ry, reach: tester.reachR,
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
            // Touchpad in the middle; D-pad and face buttons high; both sticks low and level, PS between them.
            return Layout(aspect: 0.6, dpad: .init(x: 0.2, y: 0.36), face: .init(x: 0.8, y: 0.36),
                          lStick: .init(x: 0.36, y: 0.6), rStick: .init(x: 0.64, y: 0.6),
                          options: .init(x: 0.29, y: 0.17), menu: .init(x: 0.71, y: 0.17), home: .init(x: 0.5, y: 0.6),
                          lShoulderX: 0.2, rShoulderX: 0.8)
        case .backbone:
            // The phone sits between two grips: left stick over the D-pad, face buttons over the right stick.
            return Layout(aspect: 0.42, dpad: .init(x: 0.105, y: 0.66), face: .init(x: 0.895, y: 0.33),
                          lStick: .init(x: 0.105, y: 0.33), rStick: .init(x: 0.895, y: 0.66),
                          options: .init(x: 0.185, y: 0.12), menu: .init(x: 0.815, y: 0.12), home: .init(x: 0.815, y: 0.9),
                          lShoulderX: 0.105, rShoulderX: 0.895, size: 0.72)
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

/// The connected controller drawn in Helix's style, lighting up as you press.
private struct HelixPadDrawing: View {
    let tester: HelixPadTester
    @ObservedObject private var input = HelixInput.shared

    init(tester: HelixPadTester) { self.tester = tester }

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
                bumper("L1", w * k).position(x: w * l.lShoulderX, y: -w * 0.008)
                bumper("R1", w * k).position(x: w * l.rShoulderX, y: -w * 0.008)
                dpad(w * k).position(x: w * l.dpad.x, y: h * l.dpad.y)
                face(w * k).position(x: w * l.face.x, y: h * l.face.y)
                small("OPTIONS", w * k).position(x: w * l.options.x, y: h * l.options.y)
                small("MENU", w * k).position(x: w * l.menu.x, y: h * l.menu.y)
                small("HOME", w * k).position(x: w * l.home.x, y: h * l.home.y)
                stick(tester.now.lx, tester.now.ly, click: tester.pressed("L3"), w * k).position(x: w * l.lStick.x, y: h * l.lStick.y)
                stick(tester.now.rx, tester.now.ry, click: tester.pressed("R3"), w * k).position(x: w * l.rStick.x, y: h * l.rStick.y)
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
                plastic(HelixDualSenseShape(), w, h)
                // The touchpad, with the light bar glowing along its edges in the theme colour.
                let pad = RoundedRectangle(cornerRadius: w * 0.025, style: .continuous)
                pad.fill(tester.pressed("TOUCHPAD") ? Helix.cream.opacity(0.35) : .white.opacity(0.07))
                    .overlay(pad.stroke(.white.opacity(0.14), lineWidth: 1))
                    .frame(width: w * 0.32, height: h * 0.32)
                    .position(x: w * 0.5, y: h * 0.21)
                    .shadow(color: Helix.cream.opacity(0.35), radius: 10)
                touchPoint(w, h)
            }
        case .backbone:
            ZStack {
                plastic(HelixGripShape(left: true), w * 0.23, h).position(x: w * 0.115, y: h / 2)
                plastic(HelixGripShape(left: false), w * 0.23, h).position(x: w * 0.885, y: h / 2)
                // The phone held between them, showing Helix.
                let phone = RoundedRectangle(cornerRadius: h * 0.12, style: .continuous)
                phone.fill(Color.black.opacity(0.75))
                    .overlay(phone.stroke(.white.opacity(0.18), lineWidth: 1.5))
                    .overlay(
                        LinearGradient(colors: [Helix.cream.opacity(0.18), .clear], startPoint: .topLeading, endPoint: .bottomTrailing)
                            .clipShape(phone)
                    )
                    .overlay(
                        Text("HELIX").font(.system(size: w * 0.028, weight: .heavy)).tracking(w * 0.006)
                            .foregroundStyle(Helix.cream.opacity(0.7))
                    )
                    .frame(width: w * 0.56, height: h * 0.86)
                    .position(x: w / 2, y: h / 2)
            }
        case .xbox, .generic:
            plastic(HelixPadShape(), w, h)
        }
    }

    private func plastic<S: Shape>(_ shape: S, _ w: CGFloat, _ h: CGFloat) -> some View {
        shape
            .fill(LinearGradient(colors: [.white.opacity(0.11), .white.opacity(0.04)], startPoint: .top, endPoint: .bottom))
            .overlay(shape.stroke(.white.opacity(0.16), lineWidth: 1.2))
            .frame(width: w, height: h)
            .shadow(color: Helix.cream.opacity(0.12), radius: 30)
    }

    /// A finger on the DualSense touchpad.
    @ViewBuilder
    private func touchPoint(_ w: CGFloat, _ h: CGFloat) -> some View {
        if let p = tester.touch {
            Circle().fill(Helix.cream).frame(width: w * 0.022, height: w * 0.022)
                .shadow(color: Helix.cream, radius: 6)
                .position(x: w * 0.5 + CGFloat(p.x) * w * 0.15, y: h * 0.21 - CGFloat(p.y) * h * 0.15)
        }
    }

    // MARK: Parts

    private func trigger(_ key: String, _ w: CGFloat) -> some View {
        let v = CGFloat(tester.value(key))
        return ZStack(alignment: .bottom) {
            RoundedRectangle(cornerRadius: w * 0.02, style: .continuous).fill(.white.opacity(0.08))
            RoundedRectangle(cornerRadius: w * 0.02, style: .continuous).fill(Helix.cream).frame(height: w * 0.07 * v)
        }
        .frame(width: w * 0.15, height: w * 0.07)
        .overlay(Text(key).font(.system(size: w * 0.026, weight: .bold, design: .monospaced)).foregroundStyle(v > 0.5 ? Helix.ink : .white.opacity(0.6)))
    }

    private func bumper(_ key: String, _ w: CGFloat) -> some View {
        let on = tester.pressed(key)
        return Capsule().fill(on ? Helix.cream : .white.opacity(0.12))
            .frame(width: w * 0.17, height: w * 0.035)
            .overlay(Text(key).font(.system(size: w * 0.022, weight: .bold, design: .monospaced)).foregroundStyle(on ? Helix.ink : .white.opacity(0.6)))
    }

    private func dpad(_ w: CGFloat) -> some View {
        let s = w * 0.052
        return VStack(spacing: 1) {
            arm("UP", "arrowtriangle.up.fill", s)
            HStack(spacing: s + 2) { arm("LEFT", "arrowtriangle.left.fill", s); arm("RIGHT", "arrowtriangle.right.fill", s) }
            arm("DOWN", "arrowtriangle.down.fill", s)
        }
    }

    private func arm(_ key: String, _ symbol: String, _ s: CGFloat) -> some View {
        let on = tester.pressed(key)
        return Image(systemName: symbol).font(.system(size: s * 0.38))
            .foregroundStyle(on ? Helix.ink : .white.opacity(0.55))
            .frame(width: s, height: s)
            .background(on ? Helix.cream : .white.opacity(0.12), in: RoundedRectangle(cornerRadius: s * 0.22, style: .continuous))
    }

    private func face(_ w: CGFloat) -> some View {
        let s = w * 0.058
        return VStack(spacing: 0) {
            faceButton("Y", s)
            HStack(spacing: s * 0.9) { faceButton("X", s); faceButton("B", s) }
            faceButton("A", s)
        }
    }

    private func faceButton(_ key: String, _ s: CGFloat) -> some View {
        let on = tester.pressed(key)
        return Image(systemName: tester.symbol(key)).font(.system(size: s * 0.55, weight: .semibold))
            .foregroundStyle(on ? Helix.ink : .white.opacity(0.7))
            .frame(width: s, height: s)
            .background(Circle().fill(on ? Helix.cream : .white.opacity(0.12)))
            .shadow(color: on ? Helix.cream.opacity(0.8) : .clear, radius: 8)
    }

    private func small(_ key: String, _ w: CGFloat) -> some View {
        let on = tester.pressed(key)
        return Image(systemName: tester.symbol(key)).font(.system(size: w * 0.022, weight: .semibold))
            .foregroundStyle(on ? Helix.ink : .white.opacity(0.55))
            .frame(width: w * 0.05, height: w * 0.032)
            .background(on ? Helix.cream : .white.opacity(0.1), in: Capsule())
            .opacity(tester.now.values[key] == nil ? 0.25 : 1)
    }

    private func stick(_ x: Float, _ y: Float, click: Bool, _ w: CGFloat) -> some View {
        let r = w * 0.065
        return ZStack {
            Circle().fill(.black.opacity(0.3))
            Circle().strokeBorder(click ? Helix.cream : .white.opacity(0.18), lineWidth: click ? 3 : 1)
            Circle().fill(click ? Helix.cream : .white.opacity(0.22))
                .frame(width: r * 1.1, height: r * 1.1)
                .offset(x: CGFloat(x) * r * 0.45, y: -CGFloat(y) * r * 0.45)
                .shadow(color: (abs(x) + abs(y)) > 0.1 ? Helix.cream.opacity(0.6) : .clear, radius: 8)
        }
        .frame(width: r * 2, height: r * 2)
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

/// A DualSense-style body: a wide flat top for the touchpad and long grips flaring down and out.
private struct HelixDualSenseShape: Shape {
    func path(in rect: CGRect) -> Path {
        let w = rect.width, h = rect.height
        var p = Path()
        p.move(to: CGPoint(x: w * 0.14, y: h * 0.02))
        p.addCurve(to: CGPoint(x: w * 0.86, y: h * 0.02), control1: CGPoint(x: w * 0.4, y: -h * 0.03), control2: CGPoint(x: w * 0.6, y: -h * 0.03))
        p.addCurve(to: CGPoint(x: w * 0.99, y: h * 0.5), control1: CGPoint(x: w * 0.96, y: h * 0.06), control2: CGPoint(x: w * 0.99, y: h * 0.28))
        p.addCurve(to: CGPoint(x: w * 0.9, y: h), control1: CGPoint(x: w * 1.0, y: h * 0.78), control2: CGPoint(x: w * 0.98, y: h))
        p.addCurve(to: CGPoint(x: w * 0.71, y: h * 0.78), control1: CGPoint(x: w * 0.82, y: h), control2: CGPoint(x: w * 0.77, y: h * 0.84))
        p.addCurve(to: CGPoint(x: w * 0.29, y: h * 0.78), control1: CGPoint(x: w * 0.6, y: h * 0.72), control2: CGPoint(x: w * 0.4, y: h * 0.72))
        p.addCurve(to: CGPoint(x: w * 0.1, y: h), control1: CGPoint(x: w * 0.23, y: h * 0.84), control2: CGPoint(x: w * 0.18, y: h))
        p.addCurve(to: CGPoint(x: w * 0.01, y: h * 0.5), control1: CGPoint(x: w * 0.02, y: h), control2: CGPoint(x: 0, y: h * 0.78))
        p.addCurve(to: CGPoint(x: w * 0.14, y: h * 0.02), control1: CGPoint(x: w * 0.01, y: h * 0.28), control2: CGPoint(x: w * 0.04, y: h * 0.06))
        p.closeSubpath()
        return p
    }
}

/// One Backbone grip: flat on the side that holds the phone, rounded on the outside.
private struct HelixGripShape: Shape {
    let left: Bool
    func path(in rect: CGRect) -> Path {
        let w = rect.width, h = rect.height
        let r = min(w * 0.45, h * 0.3)
        // Drawn as the left grip; mirrored for the right.
        var p = Path()
        p.move(to: CGPoint(x: w, y: h * 0.04))
        p.addLine(to: CGPoint(x: r, y: 0))
        p.addQuadCurve(to: CGPoint(x: 0, y: r), control: CGPoint(x: 0, y: 0))
        p.addLine(to: CGPoint(x: 0, y: h - r))
        p.addQuadCurve(to: CGPoint(x: r, y: h), control: CGPoint(x: 0, y: h))
        p.addLine(to: CGPoint(x: w, y: h * 0.96))
        p.closeSubpath()
        if left { return p }
        return p.applying(CGAffineTransform(scaleX: -1, y: 1).translatedBy(x: -w, y: 0))
    }
}
