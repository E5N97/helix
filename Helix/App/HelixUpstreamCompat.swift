//
//  HelixUpstreamCompat.swift
//  Helix
//
//  Types LiveContainer declares inside its own screens that Helix doesn't build (LCSettingsView.swift
//  is replaced by HelixSettingsView). LiveContainer's engine code still refers to them, so they're
//  copied here unchanged, letting that code stay exactly as upstream ships it.
//

/// Copied from LiveContainer's LCSettingsView.swift. Helix enables JIT itself (built-in, or
/// StikDebug from a game's card), so LCUtils.askForJIT and this setting are unused by Helix.
enum JITEnablerType: Int, CaseIterable, Identifiable {
    var id: Int { rawValue }
    case SideJITServer = 0
    case StikJIT = 1
    case JITStreamerEBLegacy = 2
    case StikJITLC = 3
    case SideStore = 4
    case StosDebug = 5
    case StosDebugLC = 6

    var displayName: String {
        switch self {
        case .StikJIT: "StikDebug"
        case .StikJITLC: "StikDebug (Another LiveContainer/Multitask)"
        case .StosDebug: "StosDebug"
        case .StosDebugLC: "StosDebug (Another LiveContainer/Multitask)"
        case .SideStore: "SideStore"
        case .JITStreamerEBLegacy: String(localized: "JitStreamer-EB (Relaunch)")
        case .SideJITServer: "SideJITServer/JITStreamer 2.0"
        }
    }
}
