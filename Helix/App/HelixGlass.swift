//
//  HelixGlass.swift
//  Helix
//
//  Liquid Glass: Helix's buttons, section bar and side panels as tinted "stained" glass (Apple's glassEffect).
//  One switch for Helix and HelixHub, kept here in Helix's settings (helix.liquidGlass) and changed from HelixHub's
//  settings. Off, Helix keeps its flat look.
//

import SwiftUI

enum HelixGlass {
    static let key = "helix.liquidGlass"

    /// On unless switched off in HelixHub.
    static var isOn: Bool { UserDefaults.standard.object(forKey: key) as? Bool ?? true }

    /// Jewel tones for tinted glass, shared with HelixHub.
    static let teal = Color(red: 0.2, green: 0.78, blue: 0.95)
    static let amethyst = Color(red: 0.62, green: 0.36, blue: 1.0)
}

extension View {
    /// A glass surface in `shape`, tinted with `tint`. `prominent` tints it strongly, for a main button. When Liquid
    /// Glass is off, `fallback` draws the flat look instead.
    @ViewBuilder
    func helixGlass<S: Shape, Fallback: View>(_ shape: S, tint: Color? = nil, prominent: Bool = false, interactive: Bool = true,
                                               @ViewBuilder fallback: () -> Fallback) -> some View {
        if HelixGlass.isOn {
            glassEffect(Self.helixGlassStyle(tint: tint, prominent: prominent, interactive: interactive), in: shape)
        } else {
            background { fallback() }
        }
    }

    fileprivate static func helixGlassStyle(tint: Color?, prominent: Bool, interactive: Bool) -> Glass {
        var style = Glass.regular
        if let tint { style = style.tint(tint.opacity(prominent ? 0.9 : 0.32)) }
        if interactive { style = style.interactive() }
        return style
    }
}
