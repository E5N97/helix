//
//  HelixInput.swift
//  Helix
//
//  Game-controller navigation for the Library: D-pad or left stick to move,
//  A to play, X for the card, B to go back. Only fires while Helix is in front.
//

import GameController
import Combine
import SwiftUI

enum HelixKey { case left, right, up, down, select, details, back }

final class HelixInput: ObservableObject {
    static let shared = HelixInput()
    let events = PassthroughSubject<HelixKey, Never>()
    /// The controller in use, so hints can show its real button symbols. Nil when none is connected.
    @Published private(set) var controller: GCController?

    private init() {
        NotificationCenter.default.addObserver(forName: .GCControllerDidConnect, object: nil, queue: .main) { [weak self] note in
            if let c = note.object as? GCController { self?.attach(c) }
            self?.refresh()
        }
        NotificationCenter.default.addObserver(forName: .GCControllerDidDisconnect, object: nil, queue: .main) { [weak self] _ in
            self?.refresh()
        }
        GCController.controllers().forEach(attach)
        refresh()
    }

    private func refresh() {
        controller = GCController.current ?? GCController.controllers().first { $0.extendedGamepad != nil }
    }

    /// The physical button for an action under the chosen layout.
    private func button(for key: HelixKey) -> GCControllerButtonInput? {
        guard let pad = controller?.extendedGamepad else { return nil }
        switch (HelixControllerLayout.current, key) {
        case (.off, _): return nil
        case (.standard, .select): return pad.buttonA
        case (.standard, .details): return pad.buttonX
        case (.standard, .back): return pad.buttonB
        case (.nintendo, .select): return pad.buttonB
        case (.nintendo, .details): return pad.buttonY
        case (.nintendo, .back): return pad.buttonA
        default: return nil
        }
    }

    /// SF Symbol for the action as printed on this controller (A, ✕, B...). Nil with no controller.
    func glyph(for key: HelixKey) -> String? {
        guard controller != nil, HelixControllerLayout.current != .off else { return nil }
        switch key {
        case .left, .right: return "dpad.left.filled"
        case .up, .down: return "dpad.up.filled"
        default:
            let name = button(for: key)?.sfSymbolsName ?? fallback(key)
            // Prefer the filled version so it reads at small sizes.
            if !name.hasSuffix(".fill"), UIImage(systemName: name + ".fill") != nil { return name + ".fill" }
            return name
        }
    }

    private func fallback(_ key: HelixKey) -> String {
        switch key { case .select: "a.circle"; case .back: "b.circle"; case .details: "x.circle"; default: "circle" }
    }

    private func attach(_ controller: GCController) {
        guard let pad = controller.extendedGamepad else { return }
        enum Face { case bottom, right, left, top }
        func key(for face: Face) -> HelixKey? {
            switch HelixControllerLayout.current {
            case .off: return nil
            case .standard:
                switch face { case .bottom: return .select; case .left: return .details; case .right: return .back; case .top: return nil }
            case .nintendo:
                switch face { case .right: return .select; case .top: return .details; case .bottom: return .back; case .left: return nil }
            }
        }
        func bind(_ button: GCControllerButtonInput, _ face: Face) {
            button.pressedChangedHandler = { [weak self] _, _, pressed in
                if pressed, let k = key(for: face) { self?.events.send(k) }
            }
        }
        func bindDir(_ button: GCControllerButtonInput, _ key: HelixKey) {
            button.pressedChangedHandler = { [weak self] _, _, pressed in
                if pressed, HelixControllerLayout.current != .off { self?.events.send(key) }
            }
        }
        bindDir(pad.dpad.left, .left); bindDir(pad.dpad.right, .right); bindDir(pad.dpad.up, .up); bindDir(pad.dpad.down, .down)
        bindStick(pad.leftThumbstick)
        bind(pad.buttonA, .bottom)
        bind(pad.buttonB, .right)
        bind(pad.buttonX, .left)
        bind(pad.buttonY, .top)
    }

    /// The stick springs back past centre when released, which reads as a short push the other way.
    /// So: fire only on a firm push, re-arm only once it's back near centre, and for a moment after
    /// that ignore the opposite direction (the overshoot).
    private func bindStick(_ stick: GCControllerDirectionPad) {
        let fire: Float = 0.6, rearm: Float = 0.25
        let overshootWindow: TimeInterval = 0.2
        var armed = true
        var last: HelixKey?
        var centredAt = Date.distantPast
        stick.valueChangedHandler = { [weak self] _, x, y in
            guard HelixControllerLayout.current != .off else { return }
            let mag = max(abs(x), abs(y))
            if !armed {
                if mag < rearm { armed = true; centredAt = Date() }
                return
            }
            guard mag > fire else { return }
            let key: HelixKey = abs(x) >= abs(y) ? (x > 0 ? .right : .left) : (y > 0 ? .up : .down)
            if let last, Date().timeIntervalSince(centredAt) < overshootWindow, key == Self.opposite(last) { return }
            armed = false
            last = key
            self?.events.send(key)
        }
    }

    private static func opposite(_ k: HelixKey) -> HelixKey? {
        switch k { case .left: .right; case .right: .left; case .up: .down; case .down: .up; default: nil }
    }

    /// Call once at launch so controllers connected before the UI appears are picked up.
    func start() { _ = Self.shared }
}
