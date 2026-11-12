//
//  HelixInput.swift
//  Helix
//
//  Game-controller navigation for the Library: D-pad or left stick to move,
//  A to play, X for the card, B to go back. Only fires while Helix is in front.
//

import GameController
import Combine

enum HelixKey { case left, right, up, down, select, details, back }

final class HelixInput {
    static let shared = HelixInput()
    let events = PassthroughSubject<HelixKey, Never>()

    private init() {
        NotificationCenter.default.addObserver(forName: .GCControllerDidConnect, object: nil, queue: .main) { [weak self] note in
            if let c = note.object as? GCController { self?.attach(c) }
        }
        GCController.controllers().forEach(attach)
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
