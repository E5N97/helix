//
//  HelixPanel.swift
//  Helix
//

/// Full-height cards opened from Settings.
public enum HelixPanel: String, Identifiable {
    case storage, data, legal, diagnose, multitask, tweaks, health, device, backups, welcome, repair, usage, jit, controllers, playTogether
    public var id: String { rawValue }
    var title: String {
        switch self {
        case .storage: String(localized: "Storage")
        case .data: String(localized: "Data")
        case .legal: String(localized: "Licences")
        case .diagnose: String(localized: "JIT-less check")
        case .multitask: String(localized: "Multitask")
        case .tweaks: String(localized: "Tweaks")
        case .health: String(localized: "Setup and health")
        case .device: String(localized: "Device and memory")
        case .backups: String(localized: "Save history")
        case .welcome: String(localized: "Get started")
        case .repair: String(localized: "Library repair")
        case .usage: String(localized: "Usage")
        case .jit: "JIT"
        case .controllers: String(localized: "Controllers")
        case .playTogether: String(localized: "Play Together (Beta)")
        }
    }
}
