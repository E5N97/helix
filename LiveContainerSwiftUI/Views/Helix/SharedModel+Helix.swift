//
//  SharedModel+Helix.swift
//  Helix
//
//  Helix's own app-wide state, kept out of LiveContainer's SharedModel (Shared.swift stays as
//  upstream). Screens still write `sharedModel.panel` and the like: these properties live in
//  HelixUIState and tell SharedModel's observers when they change, so views redraw as before.
//

import SwiftUI

final class HelixUIState {
    static let shared = HelixUIState()
    /// The card open over Settings or the Library (Storage, JIT, Controllers…).
    var panel: HelixPanel?
    /// A problem to explain in an alert.
    var pendingIssue: HelixIssue?
    /// Something asked the Library to start adding an app.
    var requestAddApp = false
}

extension SharedModel {
    var panel: HelixPanel? {
        get { HelixUIState.shared.panel }
        set { objectWillChange.send(); HelixUIState.shared.panel = newValue }
    }
    var pendingIssue: HelixIssue? {
        get { HelixUIState.shared.pendingIssue }
        set { objectWillChange.send(); HelixUIState.shared.pendingIssue = newValue }
    }
    var requestAddApp: Bool {
        get { HelixUIState.shared.requestAddApp }
        set { objectWillChange.send(); HelixUIState.shared.requestAddApp = newValue }
    }
}

extension LCTabIdentifier {
    /// Helix calls LiveContainer's Apps tab the Library.
    static var library: LCTabIdentifier { .apps }
}
