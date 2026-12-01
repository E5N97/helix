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
    var keepAwake: Bool {
        get { UserDefaults.standard.bool(forKey: "helix.keepAwake.\(appInfo.relativeBundlePath ?? "")") }
        set { objectWillChange.send(); UserDefaults.standard.set(newValue, forKey: "helix.keepAwake.\(appInfo.relativeBundlePath ?? "")") }
    }
    
    /// Shows the performance pill (frame rate, memory, CPU, heat) over this app while it runs.
    var perfOverlay: Bool {
        get { UserDefaults.standard.bool(forKey: "helix.perfOverlay.\(appInfo.relativeBundlePath ?? "")") }
        set { objectWillChange.send(); UserDefaults.standard.set(newValue, forKey: "helix.perfOverlay.\(appInfo.relativeBundlePath ?? "")") }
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
        case .fullScreen: "Full screen"
        case .helixWindow: "Helix window"
        case .iPadWindow: "iPad window"
        }
    }
    /// iPad windows need iPadOS's multiple-window support.
    static var available: [HelixOpenIn] {
        UIApplication.shared.supportsMultipleScenes ? allCases : [.fullScreen, .helixWindow]
    }
}
