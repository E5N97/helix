//
//  HelixMotion.swift
//  Helix
//
//  Shared motion and touch feedback: the launch drop every Play goes through, the haptic
//  "clicks", and small entrance effects. Continuous effects follow Settings → Theme → Motion
//  effects (HelixThemeStore.animates); one-off feedback (the drop, haptics) always runs.
//

import SwiftUI
import UIKit
import Observation

// MARK: - Haptics

/// Mechanical-feeling feedback, made from short sharp taps.
enum HelixHaptics {
    /// A game slotting in: one firm click.
    static func click() {
        let g = UIImpactFeedbackGenerator(style: .rigid)
        g.impactOccurred(intensity: 1)
    }

    /// A game updated: two quick clicks.
    static func doubleClick() {
        let g = UIImpactFeedbackGenerator(style: .rigid)
        g.prepare()
        g.impactOccurred(intensity: 0.85)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.09) { g.impactOccurred(intensity: 1) }
    }

    /// A game removed: the click let go. A soft press, then a lighter release.
    static func unclick() {
        let soft = UIImpactFeedbackGenerator(style: .soft)
        let light = UIImpactFeedbackGenerator(style: .light)
        soft.prepare(); light.prepare()
        soft.impactOccurred(intensity: 0.9)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.075) { light.impactOccurred(intensity: 0.45) }
    }
}

// MARK: - Launch drop

/// Every Play (touch, mouse, Return, controller, the card, a link) goes through here: the game's
/// cartridge or icon drops into the slot, clicks, and only then does the game launch.
@Observable
final class HelixLaunchDrop {
    static let shared = HelixLaunchDrop()

    /// The game whose cartridge or icon is dropping right now.
    private(set) var dropping: String?
    @ObservationIgnored private var cleared: String?

    static let fall: Double = 0.3

    /// True once the drop for this game has played, so the launch can go ahead.
    func takeClearance(_ id: String) -> Bool {
        guard cleared == id else { return false }
        cleared = nil
        return true
    }

    func drop(_ id: String, then launch: @escaping () -> Void) {
        guard dropping == nil else { return }
        UIImpactFeedbackGenerator(style: .light).impactOccurred(intensity: 0.5)
        withAnimation(.easeIn(duration: Self.fall)) { dropping = id }
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(Int(Self.fall * 1000)))
            HelixHaptics.click()
            cleared = id
            launch()
            // Still here a moment later (a prompt or an alert came up instead): bring it back up.
            try? await Task.sleep(for: .milliseconds(900))
            cleared = nil
            withAnimation(.spring(response: 0.45, dampingFraction: 0.75)) { dropping = nil }
        }
    }
}

/// Drops the view (a tile, the hero icon) into the slot while its game is launching.
struct HelixDropEffect: ViewModifier {
    let id: String
    var distance: CGFloat = 60

    func body(content: Content) -> some View {
        let down = HelixLaunchDrop.shared.dropping == id
        content
            .offset(y: down ? distance : 0)
            .scaleEffect(down ? 0.9 : 1)
            .opacity(down ? 0 : 1)
    }
}

// MARK: - Entrances

/// Tiles arrive one after another, rising into place, the first time they appear.
struct HelixCascade: ViewModifier {
    let index: Int
    @State private var shown = false

    func body(content: Content) -> some View {
        let animates = HelixThemeStore.shared.animates
        content
            .opacity(shown || !animates ? 1 : 0)
            .offset(y: shown || !animates ? 0 : 18)
            .onAppear {
                guard !shown else { return }
                withAnimation(.spring(response: 0.5, dampingFraction: 0.78).delay(Double(min(index, 8)) * 0.045)) { shown = true }
            }
    }
}
