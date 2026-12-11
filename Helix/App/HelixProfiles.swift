//
//  HelixProfiles.swift
//  Helix
//
//  Launch profiles: a named bundle of per-app launch settings (JIT and script,
//  keep screen awake, orientation) you can apply to any app in one tap.
//

import SwiftUI

struct HelixProfile: Codable, Identifiable, Equatable {
    var id: String
    var name: String
    var jit: Bool
    var script: String          // HelixJITScript raw value
    var keepAwake: Bool
    var orientation: Int        // LCOrientationLock raw value

    var isBuiltIn: Bool { Self.builtIn.contains { $0.id == id } }

    static let builtIn: [HelixProfile] = [
        .init(id: "standard", name: String(localized: "Standard"), jit: false, script: "universal", keepAwake: false, orientation: 0),
        .init(id: "game", name: String(localized: "Game"), jit: false, script: "universal", keepAwake: true, orientation: Int(LCOrientationLock.Landscape.rawValue)),
        .init(id: "emulator", name: String(localized: "Emulator (JIT)"), jit: true, script: "universal", keepAwake: true, orientation: Int(LCOrientationLock.Landscape.rawValue)),
    ]
}

@MainActor
final class HelixProfiles: ObservableObject {
    static let shared = HelixProfiles()
    @Published private(set) var custom: [HelixProfile] = []

    private let listKey = "helix.profiles.v1"

    var all: [HelixProfile] { HelixProfile.builtIn + custom }

    private init() {
        if let data = UserDefaults.standard.data(forKey: listKey),
           let list = try? JSONDecoder().decode([HelixProfile].self, from: data) { custom = list }
    }

    private func persist() {
        UserDefaults.standard.set(try? JSONEncoder().encode(custom), forKey: listKey)
    }

    private func key(_ app: HelixGame) -> String { "helix.profile.\(app.key)" }

    func selectedID(for app: HelixGame) -> String? { UserDefaults.standard.string(forKey: key(app)) }

    func selected(for app: HelixGame) -> HelixProfile? {
        guard let id = selectedID(for: app) else { return nil }
        return all.first { $0.id == id }
    }

    func apply(_ profile: HelixProfile, to app: HelixGame) {
        app.changed()
        app.needsJIT = profile.jit && !app.is32bit
        // A built-in profile leaves an imported script alone.
        let hasCustom = !(app.customJITScript ?? "").isEmpty
        if profile.script != HelixJITScript.universal.rawValue || !hasCustom {
            app.jitScript = HelixJITScript(rawValue: profile.script) ?? .universal
        }
        app.keepAwake = profile.keepAwake
        app.orientation = LCOrientationLock(rawValue: profile.orientation) ?? .Disabled
        UserDefaults.standard.set(profile.id, forKey: key(app))
        objectWillChange.send()
    }

    func clearSelection(for app: HelixGame) {
        UserDefaults.standard.removeObject(forKey: key(app))
        objectWillChange.send()
    }

    /// Saves the app's current launch settings under a new name and selects it.
    func saveCurrent(of app: HelixGame, as name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let profile = HelixProfile(id: UUID().uuidString, name: trimmed, jit: app.needsJIT,
                                   script: app.jitScript.rawValue, keepAwake: app.keepAwake,
                                   orientation: Int(app.orientation.rawValue))
        custom.append(profile)
        persist()
        UserDefaults.standard.set(profile.id, forKey: key(app))
        objectWillChange.send()
    }

    func delete(_ profile: HelixProfile) {
        custom.removeAll { $0.id == profile.id }
        persist()
        objectWillChange.send()
    }
}

/// How the controller drives the Library.
enum HelixControllerLayout: String, CaseIterable, Identifiable {
    case standard, nintendo, off
    var id: String { rawValue }

    static let key = "helix.controller.layout"
    static var current: HelixControllerLayout {
        HelixControllerLayout(rawValue: UserDefaults.standard.string(forKey: key) ?? "") ?? .standard
    }

    var title: String {
        switch self {
        case .standard: "Xbox / PlayStation"
        case .nintendo: "Nintendo"
        case .off: String(localized: "Off")
        }
    }

    var detail: String {
        switch self {
        case .standard: String(localized: "A or Cross plays, X or Square opens the card, B or Circle goes back.")
        case .nintendo: String(localized: "The right button plays, the top button opens the card, the bottom button goes back.")
        case .off: String(localized: "The controller doesn't move around the Library.")
        }
    }
}
