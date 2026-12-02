//
//  HelixFocus.swift
//  Helix
//
//  Controller and keyboard navigation outside the Library: Settings, panels and game cards.
//
//  Controls opt in with .helixFocusable(id, kind): a button, a toggle or a choice (a picker).
//  A screen declares itself with .helixFocusScope(id, onBack:). The newest scope on screen
//  gets the input: the D-pad, stick or arrow keys move between its controls by position;
//  ✕ / A / Return presses, flips or steps the focused one; ○ / B / Escape goes back (or
//  pops a page pushed inside a panel). Left goes back too when nothing is to the left.
//  L1 / R1 (or [ and ]) switch between Library and Settings.
//
//  The Library's own Cover Flow navigation (HelixHomeView.handleKey) runs when no scope is open.
//

import SwiftUI
import UIKit
import Combine
import Observation

enum HelixFocusKind {
    case button(() -> Void)
    case toggle(Binding<Bool>)
    /// A picker: Select and Right step forward, Left steps back.
    case choice(next: () -> Void, previous: () -> Void)
}

@MainActor @Observable
final class HelixFocus {
    static let shared = HelixFocus()

    struct Scope {
        /// Unique per screen instance (a card rebuilt for the next game is a new one).
        let id: String
        /// What kind of screen: "settings", "panel", "card".
        let name: String
        /// Window height covered by a header drawn over the list (Settings' top bar).
        var coveredTop: CGFloat = 0
        let onBack: () -> Void
        /// Keys the scope wants first-refusal on when the focus engine can't use them
        /// (a card: Left/Right step between games, Select plays). Return true if handled.
        let other: ((HelixKey) -> Bool)?
    }

    private struct Item {
        var frame: CGRect
        var scope: String
        var kind: HelixFocusKind
        var visible: Bool
    }

    /// The focused control, and whether its outline is showing (it shows once a key or button is used).
    private(set) var focused: String?
    private(set) var showing = false

    @ObservationIgnored private var items: [String: Item] = [:]
    @ObservationIgnored private var scrollViews: [String: WeakScroll] = [:]
    @ObservationIgnored private var scopes: [Scope] = []
    /// Where focus was in each screen when another opened on top, so closing that one comes back to it.
    @ObservationIgnored private var remembered: [String: String] = [:]
    @ObservationIgnored private var subscription: AnyCancellable?

    /// The screen taking input now (observed, so hint bars follow it).
    private(set) var activeScope: String?

    func start() {
        guard subscription == nil else { return }
        subscription = HelixInput.shared.events.receive(on: DispatchQueue.main).sink { [weak self] key in
            self?.handle(key)
        }
    }

    // MARK: Registration

    func pushScope(_ scope: Scope) {
        if let top = scopes.last, let f = focused { remembered[top.id] = f }
        scopes.removeAll { $0.id == scope.id }
        scopes.append(scope)
        focused = nil
        activeScope = scopes.last?.id
#if DEBUG
        NSLog("[HelixFocus] scopes: %@", scopes.map(\.name).joined(separator: " > "))
#endif
    }

    func popScope(_ id: String) {
        scopes.removeAll { $0.id == id }
        activeScope = scopes.last?.id
#if DEBUG
        NSLog("[HelixFocus] scopes: %@", scopes.map(\.name).joined(separator: " > "))
#endif
        if let f = focused, items[f]?.scope == id { focused = nil }
        for (key, item) in items where item.scope == id { items[key] = nil; scrollViews[key] = nil }
        remembered[id] = nil
        if focused == nil, let top = scopes.last, let back = remembered.removeValue(forKey: top.id), items[back] != nil { focused = back }
    }

    /// Keeps a control's action current (a card's closures change when it shows another game).
    func refreshKind(_ id: String, _ kind: HelixFocusKind) {
        items[id]?.kind = kind
    }

    func update(_ id: String, scope: String, frame: CGRect, kind: HelixFocusKind) {
        if var item = items[id] {
            item.frame = frame; item.kind = kind; item.scope = scope
            items[id] = item
        } else {
            items[id] = Item(frame: frame, scope: scope, kind: kind, visible: true)
        }
    }

    func setVisible(_ id: String, _ visible: Bool) {
        items[id]?.visible = visible
        if !visible, focused == id { focused = nil }
    }

    func remove(_ id: String) {
        items[id] = nil
        scrollViews[id] = nil
        if focused == id { focused = nil }
    }

    fileprivate func setScrollView(_ id: String, _ view: UIScrollView?, anchor: UIView) {
        scrollViews[id] = WeakScroll(view: view, anchor: anchor)
    }

    // MARK: Input

    private func handle(_ key: HelixKey) {
#if DEBUG
        NSLog("[HelixFocus] key %@ focused %@ showing %d", String(describing: key), focused ?? "nil", showing ? 1 : 0)
#endif
        // Tabs: only from the top level (Library or Settings), not over a panel or card.
        if key == .tabPrev || key == .tabNext {
            guard scopes.allSatisfy({ $0.name == "settings" }) else { return }
            let model = DataManager.shared.model
            UISelectionFeedbackGenerator().selectionChanged()
            withAnimation(.snappy) { model.selectedTab = model.selectedTab == .settings ? .library : .settings }
            return
        }
        guard let scope = scopes.last else { return }
        let wasShowing = showing
        showing = true
        let current = focused.flatMap { id in items[id].map { (id, $0) } }

        switch key {
        case .up, .down, .left, .right:
            if let (_, item) = current, case let .choice(next, previous) = item.kind, key == .left || key == .right {
                UISelectionFeedbackGenerator().selectionChanged()
                key == .right ? next() : previous()
                return
            }
            guard current != nil, wasShowing else {
                // First press: show where focus starts.
                if !(key == .left || key == .right) || !(scope.other?(key) ?? false) { focusFirst(in: scope.id) }
                return
            }
            if move(key, in: scope.id) { return }
            if scope.other?(key) == true { return }
            if key == .left { back(scope) }
            else if key == .up || key == .down { pageScroll(key) }
        case .select:
            guard let (_, item) = current, wasShowing else {
                if scope.other?(key) == true { return }
                focusFirst(in: scope.id)
                return
            }
            perform(item.kind)
        case .details:
            _ = scope.other?(key)
        case .back:
            back(scope)
        case .tabPrev, .tabNext:
            break
        }
    }

    private func perform(_ kind: HelixFocusKind) {
        switch kind {
        case .button(let action): action()
        case .toggle(let binding):
            binding.wrappedValue.toggle()
            UISelectionFeedbackGenerator().selectionChanged()
        case .choice(let next, _):
            UISelectionFeedbackGenerator().selectionChanged()
            next()
        }
    }

    private func back(_ scope: Scope) {
        // A page pushed inside a panel (a game in Storage) goes back first.
        let anchorID = focused ?? items.first { $0.value.scope == scope.id && $0.value.visible }?.key
        if let id = anchorID, let nav = scrollViews[id]?.anchor?.helixNavigationController, nav.viewControllers.count > 1 {
            nav.popViewController(animated: true)
            focused = nil
            return
        }
        focused = nil
        scope.onBack()
    }

    private func candidates(in scope: String) -> [(String, CGRect)] {
        items.compactMap { id, item in item.scope == scope && item.visible && item.frame.width > 1 ? (id, item.frame) : nil }
    }

    private func focusFirst(in scope: String) {
#if DEBUG
        NSLog("[HelixFocus] focusFirst %@: %d items total, %d in scope, scopes of items: %@", scope, items.count, candidates(in: scope).count, Set(items.values.map { String($0.scope.prefix(12)) + ($0.visible ? "" : "(hidden)") }).joined(separator: ","))
#endif
        let screen = UIScreen.main.bounds
        let all = candidates(in: scope)
        let onScreen = all.filter { $0.1.intersects(screen) }
        let pick = (onScreen.isEmpty ? all : onScreen).min { a, b in
            abs(a.1.minY - b.1.minY) > 4 ? a.1.minY < b.1.minY : a.1.minX < b.1.minX
        }
        guard let pick else { return }
        setFocus(pick.0)
    }

    /// Moves to the nearest control in that direction. False if there is none.
    @discardableResult
    private func move(_ key: HelixKey, in scope: String) -> Bool {
        guard let id = focused, let from = items[id]?.frame else { return false }
        var best: (String, CGFloat)?
        for (other, f) in candidates(in: scope) where other != id {
            let score: CGFloat
            switch key {
            case .down:
                guard f.midY > from.maxY - 2 || (f.minY >= from.midY) else { continue }
                score = max(0, f.minY - from.maxY) + abs(f.midX - from.midX) * 0.6
            case .up:
                guard f.midY < from.minY + 2 || (f.maxY <= from.midY) else { continue }
                score = max(0, from.minY - f.maxY) + abs(f.midX - from.midX) * 0.6
            case .right:
                guard f.minX >= from.midX, f.maxY > from.minY, f.minY < from.maxY else { continue }
                score = max(0, f.minX - from.maxX) + abs(f.midY - from.midY) * 2
            case .left:
                guard f.maxX <= from.midX, f.maxY > from.minY, f.minY < from.maxY else { continue }
                score = max(0, from.minX - f.maxX) + abs(f.midY - from.midY) * 2
            default: continue
            }
            if best == nil || score < best!.1 { best = (other, score) }
        }
        guard let best else { return false }
        setFocus(best.0)
        return true
    }

    private func setFocus(_ id: String) {
        UISelectionFeedbackGenerator().selectionChanged()
        withAnimation(.snappy(duration: 0.18)) { focused = id }
        reveal(id)
    }

    /// Scrolls the focused control into view.
    private func reveal(_ id: String) {
#if DEBUG
        NSLog("[HelixFocus] reveal %@ frame %@ scroll %@ list %@", id, NSCoder.string(for: items[id]?.frame ?? .zero), String(describing: scrollViews[id]?.view.map { type(of: $0) }), String(describing: verticalScroll(id).map { NSCoder.string(for: $0.frame) }))
#endif
        guard let scroll = scrollViews[id]?.view, let frame = items[id]?.frame else { return }
        // A sideways row (theme tiles): bring the item into view in it first.
        if Self.isSideways(scroll) {
            scroll.scrollRectToVisible(scroll.convert(frame, from: nil).insetBy(dx: -20, dy: 0), animated: true)
        }
        guard let list = verticalScroll(id) else { return }
        Self.revealVertically(frame, in: list, coveredTop: scopes.last?.coveredTop ?? 0)
    }

    private static func isSideways(_ s: UIScrollView) -> Bool {
        s.contentSize.width > s.bounds.width + 1 && s.contentSize.height <= s.bounds.height + 1
    }

    /// The list a control scrolls with: past any scroll area that can't move up and down (a row of
    /// theme tiles, whether or not it scrolls sideways), to the one around it.
    private func verticalScroll(_ id: String) -> UIScrollView? {
        var scroll = scrollViews[id]?.view
        while let s = scroll, s.contentSize.height <= s.bounds.height + 1 {
            var v = s.superview
            while let p = v, !(p is UIScrollView) { v = p.superview }
            guard let parent = v as? UIScrollView else { break }
            scroll = parent
        }
        return scroll
    }

    /// Scrolls so the item sits clear of what covers the list: the header at the top (the content inset)
    /// and the hint bar at the bottom. scrollRectToVisible counts those areas as visible, which on a
    /// short landscape iPhone screen hides the focused row.
    private static func revealVertically(_ frame: CGRect, in scroll: UIScrollView, coveredTop: CGFloat) {
        let r = scroll.convert(frame, from: nil)
        let inset = scroll.adjustedContentInset
        let offset = scroll.contentOffset.y
        // Where the visible part of the list starts and ends, in its own coordinates: below the header
        // drawn over it, above the hint bar.
        let windowHeight = scroll.window?.bounds.height ?? UIScreen.main.bounds.height
        let hintBar: CGFloat = HelixInput.shared.showsHints ? 74 : 0
        let headerEdge = scroll.convert(CGPoint(x: 0, y: coveredTop), from: nil).y
        let hintEdge = scroll.convert(CGPoint(x: 0, y: windowHeight - hintBar), from: nil).y
        let top = max(offset + inset.top, headerEdge) + 12
        let bottom = min(offset + scroll.bounds.height - inset.bottom, hintEdge) - 12
        var y = offset
        if r.height > bottom - top || r.minY < top { y -= top - r.minY }
        else if r.maxY > bottom { y += r.maxY - bottom }
        let minY = -inset.top
        let maxY = max(minY, scroll.contentSize.height + inset.bottom - scroll.bounds.height)
        y = min(max(y, minY), maxY)
        guard abs(y - offset) > 0.5 else { return }
        scroll.setContentOffset(CGPoint(x: scroll.contentOffset.x, y: y), animated: true)
    }

    /// Nothing further that way on screen: scroll a page (a long list draws rows as they come in), then try again.
    private func pageScroll(_ key: HelixKey) {
        guard let id = focused, let scroll = verticalScroll(id) else { return }
        let step = scroll.bounds.height * 0.6 * (key == .down ? 1 : -1)
        let maxY = max(0, scroll.contentSize.height + scroll.adjustedContentInset.bottom - scroll.bounds.height)
        let minY = -scroll.adjustedContentInset.top
        let y = min(max(scroll.contentOffset.y + step, minY), maxY)
#if DEBUG
        NSLog("[HelixFocus] page %@ offset %.0f -> %.0f content %.0f bounds %.0f inset %.0f/%.0f", key == .down ? "down" : "up", scroll.contentOffset.y, y, scroll.contentSize.height, scroll.bounds.height, scroll.adjustedContentInset.top, scroll.adjustedContentInset.bottom)
#endif
        guard abs(y - scroll.contentOffset.y) > 1 else { return }
        scroll.setContentOffset(CGPoint(x: scroll.contentOffset.x, y: y), animated: true)
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(320))
            if let scope = scopes.last?.id { move(key, in: scope) }
        }
    }
}

private struct WeakScroll { weak var view: UIScrollView?; weak var anchor: UIView? }

private extension UIView {
    var helixNavigationController: UINavigationController? {
        var responder: UIResponder? = self
        while let r = responder {
            if let vc = r as? UIViewController, let nav = vc.navigationController { return nav }
            responder = r.next
        }
        return nil
    }
}

// MARK: - Modifiers

private struct HelixFocusScopeKey: EnvironmentKey { static let defaultValue = "none" }

extension EnvironmentValues {
    var helixFocusScope: String {
        get { self[HelixFocusScopeKey.self] }
        set { self[HelixFocusScopeKey.self] = newValue }
    }
}

extension View {
    /// Makes this control reachable with a controller or keyboard inside the current scope.
    func helixFocusable(_ id: String, _ kind: HelixFocusKind) -> some View {
        modifier(HelixFocusableModifier(id: id, kind: kind))
    }

    /// Declares a screen that takes controller and keyboard input while it's the newest one open.
    func helixFocusScope(_ id: String, hints: Bool = true, coveredTop: CGFloat = 0, onBack: @escaping () -> Void,
                         other: ((HelixKey) -> Bool)? = nil) -> some View {
        modifier(HelixFocusScopeModifier(id: id, hints: hints, coveredTop: coveredTop, onBack: onBack, other: other))
    }
}

private struct HelixFocusableModifier: ViewModifier {
    let id: String
    let kind: HelixFocusKind
    @Environment(\.helixFocusScope) private var scope

    func body(content: Content) -> some View {
        // Outside any scope (the Library has its own navigation): nothing to do.
        if scope == HelixFocusScopeKey.defaultValue { content } else { registered(content) }
    }

    @ViewBuilder private func registered(_ content: Content) -> some View {
        let fullID = scope + "/" + id
        let focus = HelixFocus.shared
        let on = focus.showing && focus.focused == fullID
        let _ = focus.refreshKind(fullID, kind)
        content
            .background(HelixScrollFinder(id: fullID).allowsHitTesting(false))
            .onGeometryChange(for: CGRect.self, of: { $0.frame(in: .global) }) { frame in
                focus.update(fullID, scope: scope, frame: frame, kind: kind)
            }
            .onAppear { focus.setVisible(fullID, true) }
            .onDisappear { focus.setVisible(fullID, false) }
            .overlay {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(Helix.cream, lineWidth: 2.5)
                    .padding(.horizontal, -8).padding(.vertical, -5)
                    .shadow(color: Helix.cream.opacity(0.45), radius: 8)
                    .opacity(on ? 1 : 0)
                    .allowsHitTesting(false)
            }
            .scaleEffect(on ? 1.015 : 1)
            .environment(\.helixFocusManaged, true)
    }
}

private struct HelixFocusScopeModifier: ViewModifier {
    let id: String
    let hints: Bool
    let coveredTop: CGFloat
    let onBack: () -> Void
    let other: ((HelixKey) -> Bool)?
    @ObservedObject private var input = HelixInput.shared
    @State private var token = UUID().uuidString

    func body(content: Content) -> some View {
        let scopeID = id + "#" + token
        content
            .environment(\.helixFocusScope, scopeID)
            .environment(\.helixFocusManaged, false)
            .buttonStyle(HelixFocusButtonStyle())
            .toggleStyle(HelixFocusToggleStyle())
            .onAppear { HelixFocus.shared.pushScope(.init(id: scopeID, name: id, coveredTop: coveredTop, onBack: onBack, other: other)) }
            .onDisappear { HelixFocus.shared.popScope(scopeID) }
            .overlay(alignment: .bottom) {
                if hints && input.showsHints && HelixFocus.shared.activeScope == id + "#" + token {
                    HelixHintBar(tabs: id == "settings").padding(.bottom, 14)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
    }
}

/// Finds the scroll view a focusable control sits in, so focus can scroll it into view.
private struct HelixScrollFinder: UIViewRepresentable {
    let id: String
    func makeUIView(context: Context) -> FinderView { FinderView(id: id) }
    func updateUIView(_ view: FinderView, context: Context) { view.id = id; view.report() }

    final class FinderView: UIView {
        var id: String
        init(id: String) { self.id = id; super.init(frame: .zero); isUserInteractionEnabled = false }
        required init?(coder: NSCoder) { fatalError() }
        override func didMoveToWindow() { super.didMoveToWindow(); report() }
        func report() {
            guard window != nil else { return }
            var v = superview
            while let s = v, !(s is UIScrollView) { v = s.superview }
            let found = v as? UIScrollView
            // iPadOS's own keyboard focus in lists would fight Helix's (see HelixKeyGuard).
            var up: UIView? = self
            while let u = up {
                if let cv = u as? UICollectionView { cv.allowsFocus = false; cv.selectionFollowsFocus = false }
                if let tv = u as? UITableView { tv.allowsFocus = false }
                up = u.superview
            }
            let id = id
            let me = self
            MainActor.assumeIsolated { HelixFocus.shared.setScrollView(id, found, anchor: me) }
        }
    }
}

// MARK: - Hints

/// "✕ Select  ○ Back  L1 R1 Tabs", with the real buttons of the connected controller or keyboard.
struct HelixHintBar: View {
    var tabs = false
    @ObservedObject private var input = HelixInput.shared

    var body: some View {
        HStack(spacing: 16) {
            hint(.up, "Move")
            hint(.select, "Select")
            hint(.back, "Back")
            if tabs {
                if input.keyCap(for: .tabNext) == nil, let l = input.glyph(for: .tabPrev), let r = input.glyph(for: .tabNext) {
                    HStack(spacing: 4) { Image(systemName: l); Image(systemName: r); Text("Tabs") }
                } else {
                    hint(.tabNext, "Tabs")
                }
            }
        }
        .font(.system(size: 13, weight: .semibold))
        .foregroundStyle(.white.opacity(0.85))
        .lineLimit(1)
        .fixedSize()
        .padding(.horizontal, 16).padding(.vertical, 9)
        .background(.ultraThinMaterial.opacity(0.9), in: Capsule())
        .overlay(Capsule().strokeBorder(.white.opacity(0.12), lineWidth: 0.5))
        .environment(\.colorScheme, .dark)
    }

    @ViewBuilder private func hint(_ key: HelixKey, _ text: String) -> some View {
        if input.keyCap(for: key) != nil || input.glyph(for: key) != nil {
            HStack(spacing: 6) { HelixKeyGlyph(key: key, size: 15); Text(text) }
        }
    }

}

extension HelixFocusKind {
    /// A picker over a fixed list: steps through `all`, wrapping round.
    static func cycling<T: Equatable>(_ all: [T], get: @escaping () -> T, set: @escaping (T) -> Void) -> HelixFocusKind {
        func step(_ by: Int) {
            guard !all.isEmpty else { return }
            let i = all.firstIndex(of: get()) ?? 0
            set(all[(i + by + all.count) % all.count])
        }
        return .choice(next: { step(1) }, previous: { step(-1) })
    }
}

// MARK: - Automatic focus for buttons and toggles

private struct HelixFocusManagedKey: EnvironmentKey { static let defaultValue = false }

extension EnvironmentValues {
    /// Set inside a control that already called .helixFocusable, so the buttons it's built from don't register again.
    var helixFocusManaged: Bool {
        get { self[HelixFocusManagedKey.self] }
        set { self[HelixFocusManagedKey.self] = newValue }
    }
}

/// Registers a button or toggle with the focus engine on its own, when it sits inside a focus scope
/// and nothing around it registered already. Outside a scope (the Library) it costs nothing.
struct HelixAutoFocus<Content: View>: View {
    let content: Content
    let kind: HelixFocusKind
    @Environment(\.helixFocusScope) private var scope
    @Environment(\.helixFocusManaged) private var managed
    @State private var token = "auto." + UUID().uuidString

    var body: some View {
        if scope == HelixFocusScopeKey.defaultValue || managed {
            content
        } else {
            content.helixFocusable(token, kind)
        }
    }
}

/// The default look for buttons inside a focus scope, plus focus.
struct HelixFocusButtonStyle: PrimitiveButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        HelixAutoFocus(content: Button(role: configuration.role, action: configuration.trigger) { configuration.label }
                        .buttonStyle(.automatic),
                       kind: .button(configuration.trigger))
    }
}

/// .plain, plus focus.
struct HelixPlainStyle: PrimitiveButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        HelixAutoFocus(content: Button(role: configuration.role, action: configuration.trigger) { configuration.label }
                        .buttonStyle(.plain),
                       kind: .button(configuration.trigger))
    }
}

/// .borderless, plus focus.
struct HelixBorderlessStyle: PrimitiveButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        HelixAutoFocus(content: Button(role: configuration.role, action: configuration.trigger) { configuration.label }
                        .buttonStyle(.borderless),
                       kind: .button(configuration.trigger))
    }
}

/// The default switch inside a focus scope, plus focus.
struct HelixFocusToggleStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        HelixAutoFocus(content: Toggle(configuration).toggleStyle(.automatic), kind: .toggle(configuration.$isOn))
    }
}
