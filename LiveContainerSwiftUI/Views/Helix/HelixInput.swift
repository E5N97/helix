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
        for dir in [pad.dpad, pad.leftThumbstick] {
            bindDir(dir.left, .left); bindDir(dir.right, .right); bindDir(dir.up, .up); bindDir(dir.down, .down)
        }
        bind(pad.buttonA, .bottom)
        bind(pad.buttonB, .right)
        bind(pad.buttonX, .left)
        bind(pad.buttonY, .top)
    }

    /// Call once at launch so controllers connected before the UI appears are picked up.
    func start() { _ = Self.shared }
}
