//
//  HelixInput.swift
//  Helix
//
//  Game-controller and keyboard navigation for the Library: D-pad, left stick or
//  arrow keys to move; A or Return to play; X or Space for the card; B or Escape
//  to go back. Only fires while Helix is in front.
//

import GameController
import Combine
import SwiftUI

enum HelixKey { case left, right, up, down, select, details, back, tabPrev, tabNext }

final class HelixInput: ObservableObject {
    static let shared = HelixInput()
    let events = PassthroughSubject<HelixKey, Never>()
    /// The controller in use, so hints can show its real button symbols. Nil when none is connected.
    @Published private(set) var controller: GCController?
    /// A hardware keyboard (Magic Keyboard, Smart Keyboard) is attached.
    @Published private(set) var keyboard = false

    /// The controller test screen reads the buttons itself: no navigation while it's open
    /// (except Escape on a keyboard, which still goes back).
    @Published var suspended = false

    /// Show button hints: a controller is connected (and not turned off), or a keyboard is.
    var showsHints: Bool { (controller != nil && HelixControllerLayout.current != .off) || keyboard }

    private var repeatTimer: Timer?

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
        NotificationCenter.default.addObserver(forName: .GCKeyboardDidConnect, object: nil, queue: .main) { [weak self] note in
            if let k = note.object as? GCKeyboard { self?.attachKeyboard(k) }
        }
        NotificationCenter.default.addObserver(forName: .GCKeyboardDidDisconnect, object: nil, queue: .main) { [weak self] _ in
            self?.keyboard = GCKeyboard.coalesced != nil
            self?.stopRepeat()
        }
        if let k = GCKeyboard.coalesced { attachKeyboard(k) }
    }

    // MARK: Keyboard

    private func attachKeyboard(_ board: GCKeyboard) {
        keyboard = true
        board.keyboardInput?.keyChangedHandler = { [weak self] _, _, code, pressed in
            guard let self else { return }
            let key: HelixKey?
            switch code {
            case .leftArrow: key = .left
            case .rightArrow: key = .right
            case .upArrow: key = .up
            case .downArrow: key = .down
            case .returnOrEnter, .keypadEnter: key = .select
            case .spacebar: key = .details
            case .escape: key = .back
            case .openBracket: key = .tabPrev
            case .closeBracket: key = .tabNext
            default: key = nil
            }
            guard let key else { return }
            DispatchQueue.main.async {
                guard pressed else { self.stopRepeat(); return }
                guard !self.suspended || key == .back else { return }
                // Typing in a text field (search, settings) keeps its keys.
                guard !Self.isEditingText else { return }
                self.events.send(key)
                // Hold an arrow to keep moving, like a keyboard does.
                guard [.left, .right, .up, .down].contains(key) else { return }
                self.stopRepeat()
                self.repeatTimer = Timer.scheduledTimer(withTimeInterval: 0.4, repeats: false) { [weak self] _ in
                    self?.repeatTimer = Timer.scheduledTimer(withTimeInterval: 0.11, repeats: true) { [weak self] _ in
                        guard !Self.isEditingText else { return }
                        self?.events.send(key)
                    }
                }
            }
        }
    }

    private func stopRepeat() {
        repeatTimer?.invalidate()
        repeatTimer = nil
    }

    private static var isEditingText: Bool {
        HelixFirstResponder.current is UITextInput
    }

    private func refresh() {
        controller = GCController.current ?? GCController.controllers().first { $0.extendedGamepad != nil }
    }

    /// The physical button for an action under the chosen layout.
    func button(for key: HelixKey) -> GCControllerButtonInput? {
        guard let pad = controller?.extendedGamepad else { return nil }
        switch (HelixControllerLayout.current, key) {
        case (.off, _): return nil
        case (_, .tabPrev): return pad.leftShoulder
        case (_, .tabNext): return pad.rightShoulder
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
        guard controller != nil, HelixControllerLayout.current != .off else { return keyboard ? keyGlyph(key) : nil }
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

    private func keyGlyph(_ key: HelixKey) -> String? {
        switch key {
        case .left, .right, .up, .down: "arrowkeys"
        case .select: "return"
        case .details: "space"
        case .back: "escape"
        case .tabPrev, .tabNext: nil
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
                if pressed, self?.suspended == false, let k = key(for: face) { self?.events.send(k) }
            }
        }
        func bindDir(_ button: GCControllerButtonInput, _ key: HelixKey) {
            button.pressedChangedHandler = { [weak self] _, _, pressed in
                if pressed, self?.suspended == false, HelixControllerLayout.current != .off { self?.events.send(key) }
            }
        }
        bindDir(pad.dpad.left, .left); bindDir(pad.dpad.right, .right); bindDir(pad.dpad.up, .up); bindDir(pad.dpad.down, .down)
        bindStick(pad.leftThumbstick)
        bind(pad.buttonA, .bottom)
        bind(pad.buttonB, .right)
        bind(pad.buttonX, .left)
        bind(pad.buttonY, .top)
        bindDir(pad.leftShoulder, .tabPrev)
        bindDir(pad.rightShoulder, .tabNext)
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
            guard HelixControllerLayout.current != .off, self?.suspended == false else { return }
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

/// Finds the current first responder (UIKit has no public accessor).
private final class HelixFirstResponder: NSObject {
    private static weak var found: UIResponder?
    static var current: UIResponder? {
        found = nil
        UIApplication.shared.sendAction(#selector(UIResponder.helixReportFirstResponder), to: nil, from: nil, for: nil)
        return found
    }
    fileprivate static func report(_ r: UIResponder) { found = r }
}

private extension UIResponder {
    @objc func helixReportFirstResponder() { HelixFirstResponder.report(self) }
}

#if targetEnvironment(simulator) && DEBUG
/// Simulator only: drive navigation from the Mac for testing, e.g.
/// `xcrun simctl spawn booted notifyutil -p helix.debug.key.down`.
enum HelixDebugKeys {
    static func install() {
        let center = CFNotificationCenterGetDarwinNotifyCenter()
        let keys: [String: HelixKey] = ["left": .left, "right": .right, "up": .up, "down": .down, "select": .select,
                                        "details": .details, "back": .back, "l1": .tabPrev, "r1": .tabNext]
        for name in keys.keys {
            CFNotificationCenterAddObserver(center, nil, { _, _, name, _, _ in
                guard let raw = name?.rawValue as String?, let short = raw.split(separator: ".").last else { return }
                let map: [String: HelixKey] = ["left": .left, "right": .right, "up": .up, "down": .down, "select": .select,
                                               "details": .details, "back": .back, "l1": .tabPrev, "r1": .tabNext]
                guard let key = map[String(short)] else { return }
                DispatchQueue.main.async { HelixInput.shared.events.send(key) }
            }, "helix.debug.key.\(name)" as CFString, nil, .deliverImmediately)
        }
    }
}
#endif
