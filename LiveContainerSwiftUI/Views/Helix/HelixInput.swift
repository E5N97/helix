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
        func bind(_ button: GCControllerButtonInput, _ key: HelixKey) {
            button.pressedChangedHandler = { [weak self] _, _, pressed in
                if pressed { self?.events.send(key) }
            }
        }
        for dir in [pad.dpad, pad.leftThumbstick] {
            bind(dir.left, .left); bind(dir.right, .right); bind(dir.up, .up); bind(dir.down, .down)
        }
        bind(pad.buttonA, .select)
        bind(pad.buttonX, .details)
        bind(pad.buttonB, .back)
    }

    /// Call once at launch so controllers connected before the UI appears are picked up.
    func start() { _ = Self.shared }
}
