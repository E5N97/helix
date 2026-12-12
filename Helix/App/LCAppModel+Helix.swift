//
//  LCAppModel+Helix.swift
//  Helix
//
//  Helix's per-game settings and launch steps, added to LiveContainer's LCAppModel as an
//  extension so LCAppModel.swift stays close to upstream.
//

import SwiftUI

extension LCAppModel {

    /// Which StikDebug script this app uses (universal unless changed).
    var jitScript: HelixJITScript {
        get { HelixJITScript.stored(for: appInfo.relativeBundlePath ?? "", hasCustom: !(jitLaunchScriptJs ?? "").isEmpty) }
        set { objectWillChange.send(); HelixJITScript.store(newValue, for: appInfo.relativeBundlePath ?? "") }
    }
    var jitScriptParam: String? {
        if jitScript == .app, let own = appOwnJITScript { return own }
        return jitScript.param(custom: jitLaunchScriptJs)
    }

    /// The script this app sent when it asked StikDebug for JIT (base64), if Helix caught one.
    var appOwnJITScript: String? {
        UserDefaults.standard.string(forKey: "helix.jit.appScript.\(appInfo.relativeBundlePath ?? "")")
    }

    /// Built-in JIT unless this app is set to use StikDebug.
    var jitMethod: HelixJITMethod {
        get { HelixJITMethod.stored(for: appInfo.relativeBundlePath ?? "") }
        set { objectWillChange.send(); HelixJITMethod.store(newValue, for: appInfo.relativeBundlePath ?? "") }
    }

    /// Keeps the screen on while this app runs (handy for games played with a controller).
    /// Every launch in safe mode: the game's own tweaks and JIT off (HelixSafeLaunch), its settings kept.
    var helixAlwaysSafe: Bool {
        get { UserDefaults.standard.bool(forKey: "helix.alwaysSafe.\(appInfo.relativeBundlePath ?? "")") }
        set { objectWillChange.send(); UserDefaults.standard.set(newValue, forKey: "helix.alwaysSafe.\(appInfo.relativeBundlePath ?? "")") }
    }
    /// Safe mode every time, but with JIT left as set: only the game's own tweaks are switched off. Default on.
    var helixSafeKeepsJIT: Bool {
        get { UserDefaults.standard.object(forKey: "helix.safeKeepsJIT.\(appInfo.relativeBundlePath ?? "")") as? Bool ?? true }
        set { objectWillChange.send(); UserDefaults.standard.set(newValue, forKey: "helix.safeKeepsJIT.\(appInfo.relativeBundlePath ?? "")") }
    }
    var keepAwake: Bool {
        get { UserDefaults.standard.bool(forKey: "helix.keepAwake.\(appInfo.relativeBundlePath ?? "")") }
        set { objectWillChange.send(); UserDefaults.standard.set(newValue, forKey: "helix.keepAwake.\(appInfo.relativeBundlePath ?? "")") }
    }
    
    /// Shows the Helix bar (frame rate, JIT, keep awake, sound, screenshot, back to Helix) over this app while it runs.
    /// On for every game unless switched off on its card.
    var gameBar: Bool {
        get { UserDefaults.standard.object(forKey: "helix.gameBar.\(appInfo.relativeBundlePath ?? "")") as? Bool ?? true }
        set { objectWillChange.send(); UserDefaults.standard.set(newValue, forKey: "helix.gameBar.\(appInfo.relativeBundlePath ?? "")") }
    }

    /// Keeps the screen on while this game runs, if it's set to.
    func helixApplyKeepAwake() {
        let awake = keepAwake
        DispatchQueue.main.async { UIApplication.shared.isIdleTimerDisabled = awake }
    }

    private var helixWindowTypeKey: String { "helix.multitask.type.\(appInfo.relativeBundlePath ?? "")" }

    /// Where this game opens, chosen on its card: full screen, a Helix window, or a separate iPad
    /// window. "Default" follows Settings → Advanced → Multitask.
    var helixOpenIn: HelixOpenIn {
        get {
            let globalNative = UIApplication.shared.supportsMultipleScenes && LCUtils.appGroupUserDefault.integer(forKey: "LCMultitaskMode") == 1
            let type = UserDefaults.standard.string(forKey: helixWindowTypeKey)
            let windowed: HelixOpenIn = (type == "native" || (type == nil && globalNative)) && UIApplication.shared.supportsMultipleScenes ? .iPadWindow : .helixWindow
            switch uiIsMultitaskModeSpecificed {
            case .no: return .fullScreen
            case .yes: return windowed
            default: return UserDefaults.standard.bool(forKey: "LCLaunchInMultitaskMode") ? windowed : .fullScreen
            }
        }
        set {
            objectWillChange.send()
            switch newValue {
            case .fullScreen:
                uiIsMultitaskModeSpecificed = .no
            case .helixWindow:
                uiIsMultitaskModeSpecificed = .yes
                UserDefaults.standard.set("helix", forKey: helixWindowTypeKey)
            case .iPadWindow:
                uiIsMultitaskModeSpecificed = .yes
                UserDefaults.standard.set("native", forKey: helixWindowTypeKey)
            }
        }
    }

    /// Multitasking: Helix's own windows, unless this game (or Settings → Advanced → Multitask) asks
    /// for separate iPad windows (LiveContainer's native windows).
    func helixLaunchMultitask(completion: @escaping (NSNumber?, Error?) -> Void) {
        HelixSharedPrefs.mirror()
        // Tells the game's Helix bar how it's shown (read once as the game starts).
        LCUtils.appGroupUserDefault.set(helixOpenIn == .iPadWindow, forKey: "helix.launch.iPadWindow")
        if helixOpenIn == .iPadWindow {
            LCUtils.launchMultitaskGuestApp(appInfo.displayName()) { pid, error in completion(pid, error) }
            return
        }
        HelixWindows.shared.open(app: self, completion: completion)
    }

    func helixLaunchMultitask() async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            helixLaunchMultitask { _, error in
                if let error { continuation.resume(throwing: error) } else { continuation.resume() }
            }
        }
    }

    /// Built-in JIT: the game launches full screen as usual and Helix's helper attaches as the
    /// debugger. Returns whether built-in JIT is used, or nil if the launch should stop.
    /// This launch will turn on JIT with Helix's built-in debugger, so it needs LocalDevVPN.
    var helixUsesBuiltInJIT: Bool {
        (appInfo.isJITNeeded || appInfo.is32bit) && HelixDebugger.isReady && jitMethod == .builtIn
    }

    func helixPrepareBuiltInJIT(jitNeeded: Bool) async -> Bool? {
        guard jitNeeded && HelixDebugger.isReady && jitMethod == .builtIn else { return false }
        guard await HelixBuiltInJIT.shared.prepare(appName: appInfo.displayName()) else {
            UserDefaults.standard.removeObject(forKey: "selected")
            return nil
        }
        HelixDebugger.setPendingLaunch(script: jitScriptParam)
        return true
    }
}

enum HelixOpenIn: String, CaseIterable, Identifiable {
    case fullScreen, helixWindow, iPadWindow
    var id: String { rawValue }
    var title: String {
        switch self {
        case .fullScreen: String(localized: "Full screen")
        case .helixWindow: String(localized: "Helix window")
        case .iPadWindow: String(localized: "iPad window")
        }
    }
    /// One line: what happens when a game opens this way.
    var summary: String {
        switch self {
        case .fullScreen: String(localized: "The game takes over the whole screen, like a normal app.")
        case .helixWindow: String(localized: "The game floats in a window over Helix. Run several at once.")
        case .iPadWindow: String(localized: "The game opens as its own iPad window, arranged by iPadOS.")
        }
    }

    /// What you can do with it, and when it suits.
    var details: [String] {
        switch self {
        case .fullScreen: [
            String(localized: "One game at a time. Helix steps aside while you play."),
            String(localized: "Best performance and memory. Games using built-in JIT always open this way."),
            String(localized: "To leave, go to the Home Screen and open Helix again."),
        ]
        case .helixWindow: [
            String(localized: "Move it by its title bar, resize it from the corner."),
            String(localized: "Full screen button fills the screen; the small tab at the top brings the controls back."),
            String(localized: "Minimise sends it to the Helix dock; tap its icon to bring it back."),
            String(localized: "Works on iPhone and iPad."),
        ]
        case .iPadWindow: [
            String(localized: "Each game is a separate iPadOS window, like a second app."),
            String(localized: "Arrange it with Stage Manager or Split View, next to other apps."),
            String(localized: "iPad only. Helix's dock and window controls don't apply."),
        ]
        }
    }

    /// iPad windows need iPadOS's multiple-window support.
    static var available: [HelixOpenIn] {
        UIApplication.shared.supportsMultipleScenes ? allCases : [.fullScreen, .helixWindow]
    }
}

/// Settings the game itself reads (the performance overlay), copied to the shared app group so a game
/// running in the helper process (a Helix window) sees them too. Full-screen games read Helix's own copy.
enum HelixSharedPrefs {
    /// The performance overlay used to be switched on per game, on its card. It's one setting now (Settings →
    /// In game): on if it was on for any game.
    static func migratePerfOverlay() {
        let defaults = UserDefaults.standard
        guard defaults.object(forKey: "helix.perfOverlay.enabled") == nil else { return }
        let perGame = defaults.dictionaryRepresentation().filter { $0.key.hasPrefix("helix.perfOverlay.") && $0.key.hasSuffix(".app") }
        defaults.set(perGame.values.contains { ($0 as? Bool) == true }, forKey: "helix.perfOverlay.enabled")
        perGame.keys.forEach { defaults.removeObject(forKey: $0) }
    }

    static func mirror() {
        migratePerfOverlay()
        let shared = LCUtils.appGroupUserDefault
        let all = UserDefaults.standard.dictionaryRepresentation()
        for (key, value) in all where key.hasPrefix("helix.perfOverlay.") || key.hasPrefix("helix.gameBar.") || key.hasPrefix("helix.playTogether.") {
            shared.set(value, forKey: key)
        }
        // A switched-off overlay leaves no key behind in Helix's defaults; clear stale copies too.
        for key in shared.dictionaryRepresentation().keys where (key.hasPrefix("helix.perfOverlay.") || key.hasPrefix("helix.gameBar.")) && all[key] == nil {
            shared.removeObject(forKey: key)
        }
    }
}
