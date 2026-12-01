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

struct HelixControllerTestView: View {
    @ObservedObject private var input = HelixInput.shared
    @EnvironmentObject private var sharedModel: SharedModel
    @State private var backSince: Date?
    @State private var holdProgress: Double = 0

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                if let c = input.controller, let pad = c.extendedGamepad {
                    header(c)
                    TimelineView(.animation) { _ in HelixPadDiagram(pad: pad) }
                    leaveHint
                } else {
                    VStack(spacing: 10) {
                        Image(systemName: "gamecontroller").font(.system(size: 44)).foregroundStyle(Helix.cream.opacity(0.7))
                        Text("No controller connected").font(.headline).foregroundStyle(.white)
                        Text("Pair one in iOS Settings → Bluetooth (PlayStation: hold PS and Create; Xbox: hold the pair button), or plug in a Backbone. It appears here straight away.")
                            .font(.subheadline).foregroundStyle(.white.opacity(0.55)).multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity).padding(.vertical, 40)
                }
                if input.keyboard {
                    Label("\(input.keyboardName) connected. Escape goes back.", systemImage: "keyboard")
                        .font(.footnote).foregroundStyle(.white.opacity(0.55))
                }
            }
            .padding(.horizontal, 20).padding(.vertical, 12)
        }
        .onAppear { input.suspended = true }
        .onDisappear { input.suspended = false }
        .task {
            // Hold Back for a second to leave (a quick press is just part of the test).
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(40))
                if input.button(for: .back)?.isPressed == true {
                    let since = backSince ?? Date()
                    backSince = since
                    holdProgress = min(Date().timeIntervalSince(since) / 1.0, 1)
                    if holdProgress >= 1 { sharedModel.panel = nil; return }
                } else {
                    backSince = nil
                    holdProgress = 0
                }
            }
        }
    }

    private func header(_ c: GCController) -> some View {
        HStack(spacing: 12) {
            Image(systemName: HelixInput.glyph(of: c)).font(.system(size: 26, weight: .semibold)).foregroundStyle(Helix.cream)
                .frame(width: 48, height: 48).background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text(HelixInput.name(of: c)).font(.headline).foregroundStyle(.white)
                Text(details(c)).font(.caption).foregroundStyle(.white.opacity(0.55))
            }
            Spacer()
        }
    }

    private func details(_ c: GCController) -> String {
        var parts: [String] = []
        if let b = c.battery, b.batteryState != .unknown {
            parts.append("Battery \(Int(b.batteryLevel * 100))%" + (b.batteryState == .charging ? ", charging" : ""))
        }
        if c.vendorName.map({ HelixInput.name(of: c) != $0 }) == true, let v = c.vendorName { parts.append(v) }
        parts.append(c.isAttachedToDevice ? "Attached" : "Wireless")
        return parts.joined(separator: " · ")
    }

    private var leaveHint: some View {
        HStack(spacing: 8) {
            ZStack {
                Circle().stroke(.white.opacity(0.15), lineWidth: 3)
                Circle().trim(from: 0, to: holdProgress).stroke(Helix.cream, style: StrokeStyle(lineWidth: 3, lineCap: .round)).rotationEffect(.degrees(-90))
                if let g = input.glyph(for: .back) { Image(systemName: g).font(.system(size: 11, weight: .bold)).foregroundStyle(.white) }
            }
            .frame(width: 26, height: 26)
            Text("Buttons don't navigate here. Hold Back for a second to leave.")
                .font(.footnote).foregroundStyle(.white.opacity(0.6))
        }
    }
}

/// The controller, drawn from its live state. Redrawn every frame by the TimelineView around it.
private struct HelixPadDiagram: View {
    let pad: GCExtendedGamepad

    private let lit = Helix.cream
    private let idle = Color.white.opacity(0.1)

    var body: some View {
        VStack(spacing: 18) {
            // Triggers and shoulders.
            HStack(spacing: 14) {
                trigger(pad.leftTrigger)
                shoulder(pad.leftShoulder)
                Spacer(minLength: 8)
                shoulder(pad.rightShoulder)
                trigger(pad.rightTrigger)
            }
            // D-pad, the small middle buttons, face buttons.
            HStack(alignment: .center) {
                dpad
                Spacer(minLength: 6)
                VStack(spacing: 10) {
                    HStack(spacing: 10) {
                        if let o = pad.buttonOptions { small(o) }
                        small(pad.buttonMenu)
                    }
                    if let home = pad.buttonHome { small(home) }
                    if let ds = pad as? GCDualSenseGamepad { touchpad(ds) }
                }
                Spacer(minLength: 6)
                face
            }
            // Sticks.
            HStack {
                stick(pad.leftThumbstick, pad.leftThumbstickButton)
                Spacer()
                stick(pad.rightThumbstick, pad.rightThumbstickButton)
            }
            .padding(.horizontal, 10)
        }
        .padding(18)
        .background(.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(.white.opacity(0.08)))
    }

    private func symbol(_ e: GCControllerElement, _ fallback: String) -> String {
        let name = e.sfSymbolsName ?? fallback
        return UIImage(systemName: name) != nil ? name : fallback
    }

    private func trigger(_ b: GCControllerButtonInput) -> some View {
        VStack(spacing: 4) {
            ZStack(alignment: .bottom) {
                RoundedRectangle(cornerRadius: 6, style: .continuous).fill(idle)
                RoundedRectangle(cornerRadius: 6, style: .continuous).fill(lit).frame(height: 44 * CGFloat(b.value))
            }
            .frame(width: 34, height: 44)
            Image(systemName: symbol(b, "l2.rectangle.roundedtop")).font(.system(size: 13)).foregroundStyle(.white.opacity(0.75))
            Text(String(format: "%.2f", b.value)).font(.system(size: 9).monospacedDigit()).foregroundStyle(.white.opacity(0.45))
        }
    }

    private func shoulder(_ b: GCControllerButtonInput) -> some View {
        Image(systemName: symbol(b, "l1.rectangle.roundedbottom"))
            .font(.system(size: 16, weight: .semibold))
            .foregroundStyle(b.isPressed ? Helix.ink : .white.opacity(0.8))
            .frame(width: 58, height: 30)
            .background(b.isPressed ? lit : idle, in: Capsule())
    }

    private func small(_ b: GCControllerButtonInput) -> some View {
        Image(systemName: symbol(b, "circle"))
            .font(.system(size: 14, weight: .semibold))
            .foregroundStyle(b.isPressed ? Helix.ink : .white.opacity(0.8))
            .frame(width: 34, height: 26)
            .background(b.isPressed ? lit : idle, in: Capsule())
    }

    private func touchpad(_ ds: GCDualSenseGamepad) -> some View {
        let p = ds.touchpadPrimary
        let touching = p.xAxis.value != 0 || p.yAxis.value != 0
        return ZStack {
            RoundedRectangle(cornerRadius: 8, style: .continuous).fill(ds.touchpadButton.isPressed ? lit.opacity(0.5) : idle)
            if touching {
                Circle().fill(lit).frame(width: 8, height: 8)
                    .offset(x: CGFloat(p.xAxis.value) * 34, y: CGFloat(-p.yAxis.value) * 14)
            }
        }
        .frame(width: 80, height: 36)
    }

    private var dpad: some View {
        let d = pad.dpad
        let s: CGFloat = 30
        return VStack(spacing: 2) {
            arrow("arrowtriangle.up.fill", d.up.isPressed, s)
            HStack(spacing: 2 + s) {
                arrow("arrowtriangle.left.fill", d.left.isPressed, s)
                arrow("arrowtriangle.right.fill", d.right.isPressed, s)
            }
            arrow("arrowtriangle.down.fill", d.down.isPressed, s)
        }
    }

    private func arrow(_ name: String, _ on: Bool, _ s: CGFloat) -> some View {
        Image(systemName: name).font(.system(size: 11))
            .foregroundStyle(on ? Helix.ink : .white.opacity(0.7))
            .frame(width: s, height: s)
            .background(on ? lit : idle, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
    }

    private var face: some View {
        let s: CGFloat = 36
        return VStack(spacing: 0) {
            faceButton(pad.buttonY, "y.circle", s)
            HStack(spacing: s) {
                faceButton(pad.buttonX, "x.circle", s)
                faceButton(pad.buttonB, "b.circle", s)
            }
            faceButton(pad.buttonA, "a.circle", s)
        }
    }

    private func faceButton(_ b: GCControllerButtonInput, _ fallback: String, _ s: CGFloat) -> some View {
        Image(systemName: symbol(b, fallback))
            .font(.system(size: 18, weight: .semibold))
            .foregroundStyle(b.isPressed ? Helix.ink : .white.opacity(0.85))
            .frame(width: s, height: s)
            .background(Circle().fill(b.isPressed ? lit : idle))
            .scaleEffect(b.isPressed ? 0.92 : 1)
    }

    private func stick(_ s: GCControllerDirectionPad, _ click: GCControllerButtonInput?) -> some View {
        let r: CGFloat = 46
        let x = CGFloat(s.xAxis.value), y = CGFloat(s.yAxis.value)
        let pressed = click?.isPressed == true
        return VStack(spacing: 6) {
            ZStack {
                Circle().fill(idle)
                Circle().strokeBorder(pressed ? lit : .white.opacity(0.15), lineWidth: pressed ? 3 : 1)
                // Crosshair.
                Rectangle().fill(.white.opacity(0.08)).frame(width: 1)
                Rectangle().fill(.white.opacity(0.08)).frame(height: 1)
                Circle().fill(lit).frame(width: 22, height: 22)
                    .shadow(color: lit.opacity(0.6), radius: 6)
                    .offset(x: x * (r - 11), y: -y * (r - 11))
            }
            .frame(width: r * 2, height: r * 2)
            Text(String(format: "x %+.2f  y %+.2f", s.xAxis.value, s.yAxis.value))
                .font(.system(size: 10).monospacedDigit()).foregroundStyle(.white.opacity(0.5))
        }
    }
}
