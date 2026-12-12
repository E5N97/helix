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

    /// A game window is open and not minimised: its keys and buttons are the game's, not Helix's. While it is,
    /// Helix lets go of the keyboard (no keyChangedHandler in Helix's process) and ignores controller buttons,
    /// so Escape, arrows, Return or A/B in the game don't also move or close things in Helix behind it.
    private(set) var gameInFront = false

    /// Called by HelixWindows when a game window opens, closes, minimises or comes back.
    func gameWindowsChanged() {
        let inFront = HelixWindows.shared.windows.contains { !$0.isMinimised }
        guard inFront != gameInFront else { return }
        gameInFront = inFront
        stopRepeat()
        if inFront { GCKeyboard.coalesced?.keyboardInput?.keyChangedHandler = nil }
        else if let k = GCKeyboard.coalesced { attachKeyboard(k) }
    }

    /// Sends a navigation key, unless a game window has the input, or a Play Together stream is showing
    /// (its keys are the host game's: Return there mustn't launch the game picked in the Library behind it).
    private func emit(_ key: HelixKey) {
        guard !gameInFront, !HelixPlayStreamViewerShowing() else { return }
        events.send(key)
    }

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
        guard !gameInFront else { return }   // a game window has the keyboard; attached again when it goes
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
            case .tab:
                let shift = board.keyboardInput?.button(forKeyCode: .leftShift)?.isPressed == true
                    || board.keyboardInput?.button(forKeyCode: .rightShift)?.isPressed == true
                key = shift ? .tabPrev : .tabNext
            default: key = nil
            }
            guard let key else { return }
            DispatchQueue.main.async {
                guard pressed else { self.stopRepeat(); return }
                guard !self.suspended || key == .back else { return }
                // Typing in a text field (search, settings) keeps its keys.
                guard !Self.isEditingText else { return }
                self.emit(key)
                // Hold an arrow to keep moving, like a keyboard does.
                guard [.left, .right, .up, .down].contains(key) else { return }
                self.stopRepeat()
                self.repeatTimer = Timer.scheduledTimer(withTimeInterval: 0.4, repeats: false) { [weak self] _ in
                    self?.repeatTimer = Timer.scheduledTimer(withTimeInterval: 0.11, repeats: true) { [weak self] _ in
                        guard !Self.isEditingText else { return }
                        self?.emit(key)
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

    /// With only a keyboard in use: the key to show for an action, as printed on it ("return", "esc", "tab").
    /// Nil when a controller is in use, so its own button symbol is shown instead.
    func keyCap(for key: HelixKey) -> String? {
        var padInUse = controller != nil && HelixControllerLayout.current != .off
#if DEBUG && targetEnvironment(simulator)
        if UserDefaults.standard.bool(forKey: "helix.debug.keyboardHints") { padInUse = false }
#endif
        guard keyboard, !padInUse else { return nil }
        switch key {
        case .select: return "return"
        case .details: return "space"
        case .back: return "esc"
        case .tabPrev, .tabNext: return "tab"
        case .left, .right: return "← →"
        case .up, .down: return "↑ ↓"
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
                if pressed, self?.suspended == false, let k = key(for: face) { self?.emit(k) }
            }
        }
        func bindDir(_ button: GCControllerButtonInput, _ key: HelixKey) {
            button.pressedChangedHandler = { [weak self] _, _, pressed in
                if pressed, self?.suspended == false, HelixControllerLayout.current != .off { self?.emit(key) }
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
            self?.emit(key)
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

// MARK: - Key guard

/// iPadOS has its own keyboard navigation: arrow keys and Tab move a hidden focus through lists and buttons, and
/// Return or Space presses whatever it is on. Helix reads the keyboard itself (HelixInput), so the two fought: the
/// arrows moved both, and Return pressed iPadOS's choice, not the row Helix had outlined. These key commands, on
/// Helix's own window, take those keys first and do nothing with them, so only Helix's navigation acts.
/// They step aside while you type in a text field and while a game is open in a Helix window.
@MainActor
enum HelixKeyGuard {
    private static var installed: [ObjectIdentifier: [UIKeyCommand]] = [:]
    private static var editing = false
    private static var observing = false

    private static let commands: [UIKeyCommand] = {
        let plain: [String] = [UIKeyCommand.inputUpArrow, UIKeyCommand.inputDownArrow, UIKeyCommand.inputLeftArrow,
                               UIKeyCommand.inputRightArrow, "\r", " ", "\t", UIKeyCommand.inputEscape]
        var list = plain.map { UIKeyCommand(input: $0, modifierFlags: [], action: #selector(UIApplication.helixSwallowKey(_:))) }
        list.append(UIKeyCommand(input: "\t", modifierFlags: .shift, action: #selector(UIApplication.helixSwallowKey(_:))))
        for c in list { c.wantsPriorityOverSystemBehavior = true }
        return list
    }()

    static func start() {
        if !observing {
            observing = true
            let nc = NotificationCenter.default
            for (name, on) in [(UITextField.textDidBeginEditingNotification, true), (UITextField.textDidEndEditingNotification, false),
                               (UITextView.textDidBeginEditingNotification, true), (UITextView.textDidEndEditingNotification, false)] {
                nc.addObserver(forName: name, object: nil, queue: .main) { _ in
                    MainActor.assumeIsolated { editing = on; refresh() }
                }
            }
        }
        refresh()
    }

    static func refresh() {
        let wanted = !editing && HelixWindows.shared.windows.isEmpty
        for scene in UIApplication.shared.connectedScenes {
            guard let ws = scene as? UIWindowScene else { continue }
            for window in ws.windows where window.windowLevel == .normal {
                guard let root = window.rootViewController else { continue }
                let id = ObjectIdentifier(root)
                if wanted, installed[id] == nil {
                    commands.forEach(root.addKeyCommand)
                    installed[id] = commands
                } else if !wanted, let added = installed.removeValue(forKey: id) {
                    added.forEach(root.removeKeyCommand)
                }
            }
        }
    }
}

extension UIApplication {
    /// The target of HelixKeyGuard's commands: the key has already been read by HelixInput.
    @objc func helixSwallowKey(_ sender: UIKeyCommand) {}
}

/// One hint's key: the controller's own button symbol, or with a keyboard, a keycap with the key's name on it.
struct HelixKeyGlyph: View {
    let key: HelixKey
    var size: CGFloat = 19
    var tint: Color = Helix.cream
    /// The key's lettering; dark by default, light on a dark key.
    var ink: Color = Helix.ink
    @ObservedObject private var input = HelixInput.shared

    var body: some View {
        if let label = input.keyCap(for: key) {
            Text(label)
                .font(.system(size: size * 0.6, weight: .bold, design: .rounded))
                .foregroundStyle(ink)
                .padding(.horizontal, size * 0.36)
                .frame(minWidth: size * 1.15, minHeight: size * 1.15)
                .background(tint, in: RoundedRectangle(cornerRadius: size * 0.28, style: .continuous))
                .overlay(alignment: .bottom) {
                    // A keycap's lower edge.
                    RoundedRectangle(cornerRadius: size * 0.28, style: .continuous)
                        .stroke(.black.opacity(0.25), lineWidth: 1.5).mask(Rectangle().frame(height: 3))
                }
                .fixedSize()
        } else if let g = input.glyph(for: key) {
            Image(systemName: g).font(.system(size: size, weight: .semibold)).foregroundStyle(tint)
        }
    }
}
