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
        case .storage: "Storage"
        case .data: "Data"
        case .legal: "Licences"
        case .diagnose: "JIT-less check"
        case .multitask: "Multitask"
        case .tweaks: "Tweaks"
        case .health: "Setup and health"
        case .device: "Device and memory"
        case .backups: "Save history"
        case .welcome: "Get started"
        case .repair: "Library repair"
        case .usage: "Usage"
        case .jit: "JIT"
        case .controllers: "Controllers"
        case .playTogether: "Play Together"
        }
    }
}
