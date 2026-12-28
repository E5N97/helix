//
//  HelixHubFocus.swift
//  HelixHub
//
//  Controller and keyboard navigation for all of HelixHub, on iPhone and iPad, like Helix's own:
//  D-pad, left stick or arrow keys move between buttons by position; A / ✕ / Return / Space presses;
//  B / ○ / Escape goes back; X / △ or the Options key opens an app's options (offload, remove, refresh);
//  L1 / R1, Tab / Shift-Tab or [ ] switch between Home, Apps and Settings.
//
//  Every button drawn with HelixHubPressStyle takes part by itself; other controls opt in with
//  .helixHubFocusable(id). A sheet on top (sign-in, VPN) declares itself with .helixHubFocusLayer(id, onBack:)
//  and gets the input until it closes. In an alert, up and down pick a choice (shown bold), A takes it and
//  B cancels. A keyboard needs nothing there: iOS already handles alerts and text fields.
//

import SwiftUI
import UIKit
import GameController

enum HelixHubKey { case left, right, up, down, select, options, back, tabPrev, tabNext }

@MainActor
final class HelixHubFocus: ObservableObject {
    static let shared = HelixHubFocus()

    struct Item {
        var frame: CGRect
        var layer: String
        var action: () -> Void
        var options: (() -> Void)?
    }

    /// The focused control, and whether its outline shows (only once a key or button has been used).
    @Published private(set) var focused: String?
    @Published private(set) var showing = false
    /// The controller in use (for the hint bar's button symbols). Nil when none is connected.
    @Published private(set) var controller: GCController?
    /// A hardware keyboard is connected.
    @Published private(set) var keyboardConnected = GCKeyboard.coalesced != nil
    var controllerName: String? { controller.map { $0.vendorName ?? "Controller" } }
    /// Show the hint bar: a controller or a keyboard is connected.
    var showsHints: Bool { controller != nil || keyboardConnected }

    private var items: [String: Item] = [:]
    private var layers: [(id: String, onBack: () -> Void)] = []
    /// Set by the root view.
    var switchSection: ((Int) -> Void)?
    var goBackOnRoot: (() -> Void)?

    private var repeatTimer: Timer?
    private var started = false
    /// Controllers with handlers set, so a reconnect doesn't add them twice.
    private var attached = Set<ObjectIdentifier>()

    private var activeLayer: String { layers.last?.id ?? "root" }

    // MARK: Registration

    func update(_ id: String, layer: String, frame: CGRect, action: @escaping () -> Void, options: (() -> Void)?) {
        items[id] = Item(frame: frame, layer: layer, action: action, options: options)
    }

    func remove(_ id: String) {
        items[id] = nil
        if focused == id { focused = nil }
    }

    func pushLayer(_ id: String, onBack: @escaping () -> Void) {
        layers.removeAll { $0.id == id }
        layers.append((id, onBack))
        focused = nil
    }

    func popLayer(_ id: String) {
        layers.removeAll { $0.id == id }
        if let f = focused, items[f]?.layer == id { focused = nil }
    }

    /// A new section is showing: start again from its top.
    func reset() { focused = nil }

    // MARK: Input

    func start() {
        guard !started else { return }
        started = true
        let center = NotificationCenter.default
        center.addObserver(forName: .GCControllerDidConnect, object: nil, queue: .main) { [weak self] note in
            MainActor.assumeIsolated {
                if let c = note.object as? GCController { self?.attach(c) }
                self?.refreshController()
            }
        }
        center.addObserver(forName: .GCControllerDidDisconnect, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshController() }
        }
        center.addObserver(forName: .GCKeyboardDidConnect, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.keyboardConnected = true }
        }
        center.addObserver(forName: .GCKeyboardDidDisconnect, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.keyboardConnected = GCKeyboard.coalesced != nil
                self?.refreshController()
            }
        }
        GCController.controllers().forEach(attach)
        refreshController()
    }

    /// The symbol printed on this controller's button for an action (✕ on PlayStation, A on Xbox), filled.
    func glyph(for key: HelixHubKey) -> String? {
        guard let pad = controller?.extendedGamepad else { return nil }
        let button: GCControllerButtonInput
        switch key {
        case .select: button = pad.buttonA
        case .back: button = pad.buttonB
        case .options: button = pad.buttonX
        case .tabPrev: button = pad.leftShoulder
        case .tabNext: button = pad.rightShoulder
        default: return "dpad.fill"
        }
        guard let name = button.sfSymbolsName else { return nil }
        if !name.hasSuffix(".fill"), UIImage(systemName: name + ".fill") != nil { return name + ".fill" }
        return name
    }

    private func refreshController() {
        let pad = GCController.current ?? GCController.controllers().first { $0.extendedGamepad != nil }
        controller = pad
        if pad == nil, !keyboardConnected { showing = false }
    }

    private func attach(_ controller: GCController) {
        guard let pad = controller.extendedGamepad, attached.insert(ObjectIdentifier(controller)).inserted else { return }
        func on(_ button: GCControllerButtonInput, _ key: HelixHubKey) {
            button.pressedChangedHandler = { [weak self] _, _, pressed in
                DispatchQueue.main.async { self?.press(key, down: pressed, fromKeyboard: false) }
            }
        }
        on(pad.buttonA, .select)
        on(pad.buttonB, .back)
        on(pad.buttonX, .options)
        on(pad.buttonY, .options)
        on(pad.leftShoulder, .tabPrev)
        on(pad.rightShoulder, .tabNext)
        on(pad.dpad.left, .left)
        on(pad.dpad.right, .right)
        on(pad.dpad.up, .up)
        on(pad.dpad.down, .down)
        // The stick works like the D-pad: past halfway counts as a press.
        var stickKey: HelixHubKey?
        pad.leftThumbstick.valueChangedHandler = { [weak self] _, x, y in
            let key: HelixHubKey? = abs(x) > 0.5 && abs(x) > abs(y) ? (x > 0 ? .right : .left)
                : (abs(y) > 0.5 ? (y > 0 ? .up : .down) : nil)
            guard key != stickKey else { return }
            let old = stickKey
            stickKey = key
            DispatchQueue.main.async {
                if let old { self?.press(old, down: false, fromKeyboard: false) }
                if let key { self?.press(key, down: true, fromKeyboard: false) }
            }
        }
    }

    /// A key from a hardware keyboard (HelixHubHostingController passes them on). True when it was HelixHub's.
    func keyboard(_ presses: Set<UIPress>, down: Bool) -> Bool {
        guard let press = presses.first, let key = press.key else { return false }
        // Command, Control and Option shortcuts stay the system's.
        guard key.modifierFlags.intersection([.command, .control, .alternate]).isEmpty else { return false }
        let mapped: HelixHubKey?
        switch key.keyCode {
        case .keyboardLeftArrow: mapped = .left
        case .keyboardRightArrow: mapped = .right
        case .keyboardUpArrow: mapped = .up
        case .keyboardDownArrow: mapped = .down
        case .keyboardReturnOrEnter, .keypadEnter, .keyboardSpacebar: mapped = .select
        case .keyboardEscape: mapped = .back
        case .keyboardOpenBracket: mapped = .tabPrev
        case .keyboardCloseBracket: mapped = .tabNext
        case .keyboardTab: mapped = key.modifierFlags.contains(.shift) ? .tabPrev : .tabNext
        case .keyboardO: mapped = .options
        default: mapped = nil
        }
        guard let mapped else { return false }
        start()
        self.press(mapped, down: down, fromKeyboard: true)
        return true
    }

    private func press(_ key: HelixHubKey, down: Bool, fromKeyboard: Bool) {
        if fromKeyboard, !keyboardConnected { keyboardConnected = true }
        guard down else { stopRepeat(); return }
        guard UIApplication.shared.applicationState == .active else { return }
        // Typing (search, sign-in) keeps its keys; Escape still leaves the field.
        if fromKeyboard, Self.isEditingText {
            if key == .back { UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil) }
            return
        }
        if let alert = Self.topAlert {
            // iOS already drives alerts from a keyboard.
            if !fromKeyboard { handleAlert(alert, key) }
            return
        }
        // Something HelixHub didn't draw is on top (the Files picker): leave it its own input.
        if Self.foreignScreenOnTop, layers.isEmpty { return }
        handle(key)
        guard [.left, .right, .up, .down].contains(key) else { return }
        stopRepeat()
        repeatTimer = Timer.scheduledTimer(withTimeInterval: 0.4, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.repeatTimer = Timer.scheduledTimer(withTimeInterval: 0.12, repeats: true) { [weak self] _ in
                    MainActor.assumeIsolated { self?.handle(key) }
                }
            }
        }
    }

    private func stopRepeat() {
        repeatTimer?.invalidate()
        repeatTimer = nil
    }

    private func handle(_ key: HelixHubKey) {
        switch key {
        case .tabPrev, .tabNext:
            guard layers.isEmpty else { return }
            switchSection?(key == .tabNext ? 1 : -1)
            focused = nil
            showing = true
            return
        case .back:
            if let layer = layers.last { layer.onBack() } else { goBackOnRoot?() }
            return
        default: break
        }

        let candidates = items.filter { $0.value.layer == activeLayer }
        guard !candidates.isEmpty else { return }
        // The first press only shows where focus is.
        guard showing, let current = focused, let item = candidates[current] else {
            showing = true
            if let f = focused, candidates[f] != nil { return }
            move(to: firstItem(candidates))
            return
        }
        switch key {
        case .select:
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            item.action()
        case .options:
            if let options = item.options {
                UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                options()
            }
        case .left, .right, .up, .down:
            if let next = nearest(from: item.frame, key, in: candidates) { move(to: next) }
        default: break
        }
    }

    private func move(to id: String?) {
        guard let id, let item = items[id] else { return }
        withAnimation(.spring(response: 0.28, dampingFraction: 0.8)) { focused = id }
        scrollIntoView(item.frame)
    }

    /// The top-left control on screen (below the top bar when there's one there too).
    private func firstItem(_ candidates: [String: Item]) -> String? {
        let screen = Self.screenBounds
        let onScreen = candidates.filter { $0.value.frame.intersects(screen) }
        let pool = onScreen.isEmpty ? candidates : onScreen
        // Start in the page, below the top bar (the Helix bubble and sections), when there's anything there.
        let barBottom = pool.filter { $0.key.hasPrefix("helixhub.tab.") }.map(\.value.frame.maxY).max() ?? 0
        let content = pool.filter { !$0.key.hasPrefix("helixhub.tab.") && $0.value.frame.minY > barBottom }
        return (content.isEmpty ? pool : content).min { a, b in
            let ra = a.value.frame, rb = b.value.frame
            if abs(ra.minY - rb.minY) > 8 { return ra.minY < rb.minY }
            return ra.minX < rb.minX
        }?.key
    }

    /// The closest control in that direction: mostly along it, a little across it.
    private func nearest(from rect: CGRect, _ key: HelixHubKey, in candidates: [String: Item]) -> String? {
        var best: (String, CGFloat)?
        for (id, item) in candidates where id != focused {
            let r = item.frame
            let along: CGFloat, across: CGFloat
            switch key {
            case .right: along = r.minX - rect.maxX + 1; across = gap(rect.minY...rect.maxY, r.minY...r.maxY)
            case .left: along = rect.minX - r.maxX + 1; across = gap(rect.minY...rect.maxY, r.minY...r.maxY)
            case .down: along = r.minY - rect.maxY + 1; across = gap(rect.minX...rect.maxX, r.minX...r.maxX)
            case .up: along = rect.minY - r.maxY + 1; across = gap(rect.minX...rect.maxX, r.minX...r.maxX)
            default: return nil
            }
            // Overlapping rows count too (a capsule a little lower than its neighbour).
            let centreAlong: CGFloat
            switch key {
            case .right: centreAlong = r.midX - rect.midX
            case .left: centreAlong = rect.midX - r.midX
            case .down: centreAlong = r.midY - rect.midY
            default: centreAlong = rect.midY - r.midY
            }
            guard along > -6 || centreAlong > 8 else { continue }
            let score = max(along, 0) + across * 2.2 + abs(centreAlong) * 0.05
            if best == nil || score < best!.1 { best = (id, score) }
        }
        return best?.0
    }

    private func gap(_ a: ClosedRange<CGFloat>, _ b: ClosedRange<CGFloat>) -> CGFloat {
        if a.overlaps(b) { return 0 }
        return a.upperBound < b.lowerBound ? b.lowerBound - a.upperBound : a.lowerBound - b.upperBound
    }

    // MARK: Scrolling

    /// Scrolls whatever holds the control (the page, or a row of cards) so it's in view.
    private func scrollIntoView(_ frame: CGRect) {
        guard let window = Self.keyWindow else { return }
        var scrollViews: [UIScrollView] = []
        func walk(_ view: UIView) {
            if let scroll = view as? UIScrollView, scroll.isScrollEnabled, !(view is UITextView),
               scroll.contentSize.width > scroll.bounds.width + 1 || scroll.contentSize.height > scroll.bounds.height + 1 {
                scrollViews.append(scroll)
            }
            view.subviews.forEach(walk)
        }
        walk(window)
        for scroll in scrollViews.reversed() {   // innermost first
            let visible = scroll.convert(scroll.bounds, to: nil)
            let horizontal = scroll.contentSize.width > scroll.bounds.width + 1
            let vertical = scroll.contentSize.height > scroll.bounds.height + 1
            // The control belongs to this scroll view if it lines up with it across its scrolling direction.
            let belongs = horizontal && !vertical
                ? frame.midY >= visible.minY && frame.midY <= visible.maxY
                : frame.midX >= visible.minX && frame.midX <= visible.maxX
            guard belongs else { continue }
            let rect = scroll.convert(frame, from: nil)
            let margin: (CGFloat, CGFloat) = horizontal && !vertical ? (24, 0) : (0, 90)
            let target = rect.insetBy(dx: -margin.0, dy: -margin.1)
            scroll.scrollRectToVisible(target, animated: true)
            if !(horizontal && !vertical) { return }
        }
    }

    // MARK: Alerts

    private func handleAlert(_ alert: UIAlertController, _ key: HelixHubKey) {
        let choices = alert.actions.filter { $0.isEnabled && $0.style != .cancel }
        switch key {
        case .up, .down, .left, .right:
            guard !choices.isEmpty else { return }
            let index = alert.preferredAction.flatMap { choices.firstIndex(of: $0) }
            let step = (key == .down || key == .right) ? 1 : -1
            let next = index.map { ($0 + step + choices.count) % choices.count } ?? 0
            if alert.preferredStyle == .alert {
                alert.preferredAction = choices[next]
            } else {
                // Action sheets don't show a preferred choice, so it's spoken and named in the hint instead.
                sheetChoice[ObjectIdentifier(alert)] = next
                UIAccessibility.post(notification: .announcement, argument: choices[next].title)
                highlightSheetChoice(alert, choices[next])
            }
            UISelectionFeedbackGenerator().selectionChanged()
        case .select:
            let chosen: UIAlertAction?
            if alert.preferredStyle == .alert {
                chosen = alert.preferredAction ?? choices.first
            } else {
                chosen = sheetChoice[ObjectIdentifier(alert)].flatMap { choices.indices.contains($0) ? choices[$0] : nil } ?? choices.first
            }
            if let chosen { perform(chosen, in: alert) }
        case .back:
            if let cancel = alert.actions.first(where: { $0.style == .cancel }) { perform(cancel, in: alert) }
            else { alert.dismiss(animated: true) }
        default: break
        }
    }

    private var sheetChoice: [ObjectIdentifier: Int] = [:]

    /// Action sheets have no "preferred" look, so the picked choice's title gets a marker.
    private func highlightSheetChoice(_ alert: UIAlertController, _ action: UIAlertAction) {
        for a in alert.actions where a.style != .cancel {
            let plain = (a.title ?? "").replacingOccurrences(of: "▸ ", with: "")
            a.setValue(a === action ? "▸ " + plain : plain, forKey: "title")
        }
    }

    private func perform(_ action: UIAlertAction, in alert: UIAlertController) {
        typealias Handler = @convention(block) (UIAlertAction) -> Void
        let block = action.value(forKey: "handler") as AnyObject?
        alert.dismiss(animated: true) {
            if let block { unsafeBitCast(block, to: Handler.self)(action) }
        }
    }

    // MARK: What's on screen

    private static var keyWindow: UIWindow? {
        UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows).first { $0.isKeyWindow }
    }

    private static var screenBounds: CGRect { keyWindow?.bounds ?? UIScreen.main.bounds }

    private static var topPresented: UIViewController? {
        var top = keyWindow?.rootViewController
        while let next = top?.presentedViewController, !next.isBeingDismissed { top = next }
        return top
    }

    private static var topAlert: UIAlertController? { topPresented as? UIAlertController }

    /// A screen is presented on top (HelixHub's own sheets declare a layer, so this means someone else's).
    private static var foreignScreenOnTop: Bool {
        guard let top = topPresented else { return false }
        return top !== keyWindow?.rootViewController
    }

    private static var isEditingText: Bool {
        HelixHubFirstResponder.find() is UITextInput
    }
}

/// Finds the first responder by asking it to report itself (no private API).
enum HelixHubFirstResponder {
    private static weak var found: UIResponder?
    static func find() -> UIResponder? {
        found = nil
        UIApplication.shared.sendAction(#selector(UIResponder.helixHubReportFirstResponder), to: nil, from: nil, for: nil)
        return found
    }
    fileprivate static func report(_ responder: UIResponder) { found = responder }
}

extension UIResponder {
    @objc fileprivate func helixHubReportFirstResponder() { HelixHubFirstResponder.report(self) }
}

// MARK: - SwiftUI

private struct HelixHubFocusLayerKey: EnvironmentKey { static let defaultValue = "root" }
private struct HelixHubFocusOffKey: EnvironmentKey { static let defaultValue = false }
extension EnvironmentValues {
    /// Buttons inside a control that's focusable as a whole (an app row) stay out of the way.
    var helixHubFocusOff: Bool {
        get { self[HelixHubFocusOffKey.self] }
        set { self[HelixHubFocusOffKey.self] = newValue }
    }

    var helixHubFocusLayer: String {
        get { self[HelixHubFocusLayerKey.self] }
        set { self[HelixHubFocusLayerKey.self] = newValue }
    }
}

extension View {
    /// Lets the controller or keyboard reach this control. `options` is what X / △ does (an app's options).
    func helixHubFocusable(_ id: String, cornerRadius: CGFloat? = nil, options: (() -> Void)? = nil, action: @escaping () -> Void) -> some View {
        modifier(HelixHubFocusableModifier(id: id, cornerRadius: cornerRadius, action: action, options: options))
    }

    /// A sheet that takes the controller and keyboard while it's open; B / Escape calls onBack.
    func helixHubFocusLayer(_ id: String, onBack: @escaping () -> Void) -> some View {
        environment(\.helixHubFocusLayer, id)
            .onAppear { HelixHubFocus.shared.start(); HelixHubFocus.shared.pushLayer(id, onBack: onBack) }
            .onDisappear { HelixHubFocus.shared.popLayer(id) }
    }
}

private struct HelixHubFocusableModifier: ViewModifier {
    let id: String
    let cornerRadius: CGFloat?
    let action: () -> Void
    let options: (() -> Void)?
    @Environment(\.helixHubFocusLayer) private var layer
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.helixHubFocusOff) private var off
    @ObservedObject private var focus = HelixHubFocus.shared

    func body(content: Content) -> some View {
        let lit = focus.showing && focus.focused == id
        content
            .background(GeometryReader { geo in
                Color.clear
                    .onAppear { register(geo.frame(in: .global)) }
                    .onChange(of: geo.frame(in: .global)) { register($0) }
                    .onChange(of: isEnabled) { _ in register(geo.frame(in: .global)) }
            })
            .overlay(GeometryReader { geo in
                RoundedRectangle(cornerRadius: cornerRadius ?? min(geo.size.height / 2, 20), style: .continuous)
                    .strokeBorder(HH.accent, lineWidth: 2.5)
                    .shadow(color: HH.accent.opacity(0.7), radius: 8)
                    .padding(-4)
                    .opacity(lit ? 1 : 0)
            }.allowsHitTesting(false))
            .scaleEffect(lit ? 1.03 : 1)
            .animation(.spring(response: 0.28, dampingFraction: 0.75), value: lit)
            .onDisappear { focus.remove(id) }
    }

    private func register(_ frame: CGRect) {
        guard isEnabled, !off, frame.width > 1, frame.height > 1 else { focus.remove(id); return }
        focus.update(id, layer: layer, frame: frame, action: action, options: options)
    }
}

/// HelixHub's button press feel, and every button that uses it can be reached with a controller or keyboard.
struct HelixHubPressStyle: PrimitiveButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        HelixHubFocusButton(configuration: configuration)
    }
}

private struct HelixHubFocusButton: View {
    let configuration: PrimitiveButtonStyleConfiguration
    @State private var id = "helixhub.button." + UUID().uuidString

    var body: some View {
        SwiftUI.Button(configuration)
            .buttonStyle(HelixHubPressFeel())
            .helixHubFocusable(id) { configuration.trigger() }
    }
}

private struct HelixHubPressFeel: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.96 : 1)
            .opacity(configuration.isPressed ? 0.85 : 1)
            .animation(.spring(response: 0.25, dampingFraction: 0.7), value: configuration.isPressed)
    }
}

/// What the buttons do, shown whenever a controller or keyboard is connected: the controller's own button
/// symbols (✕ ○ on PlayStation, A B on Xbox, and so on), or the keys on a keyboard.
struct HelixHubFocusHints: View {
    @ObservedObject private var focus = HelixHubFocus.shared

    var body: some View {
        if focus.showsHints {
            HStack(spacing: 14) {
                if focus.controller != nil {
                    hint(focus.glyph(for: .select), nil, String(localized: "Select"))
                    hint(focus.glyph(for: .back), nil, String(localized: "Back"))
                    hint(focus.glyph(for: .options), nil, String(localized: "Options"))
                    HStack(spacing: 2) {
                        hint(focus.glyph(for: .tabPrev), nil, nil)
                        hint(focus.glyph(for: .tabNext), nil, String(localized: "Sections"))
                    }
                } else {
                    hint(nil, "return", String(localized: "Select"))
                    hint(nil, "esc", String(localized: "Back"))
                    hint(nil, "O", String(localized: "Options"))
                    hint(nil, "tab", String(localized: "Sections"))
                }
            }
            .font(.system(size: 11.5, weight: .semibold))
            .foregroundStyle(.white.opacity(0.78))
            .padding(.horizontal, 14).padding(.vertical, 7)
            .helixHubGlass(Capsule())
            .opacity(focus.showing ? 1 : 0.8)
            .transition(.opacity.combined(with: .move(edge: .bottom)))
            .accessibilityHidden(true)
        }
    }

    /// A controller symbol, or a key cap with its label printed on it.
    @ViewBuilder
    private func hint(_ symbol: String?, _ keyCap: String?, _ text: String?) -> some View {
        HStack(spacing: 4) {
            if let symbol {
                Image(systemName: UIImage(systemName: symbol) == nil ? "circle.fill" : symbol).font(.system(size: 14))
            } else if let keyCap {
                Text(keyCap).font(.system(size: 10, weight: .bold))
                    .padding(.horizontal, 5).padding(.vertical, 2)
                    .overlay(RoundedRectangle(cornerRadius: 4, style: .continuous).strokeBorder(.white.opacity(0.5), lineWidth: 1))
            }
            if let text { Text(text) }
        }
    }
}
