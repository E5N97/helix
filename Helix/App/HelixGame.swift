//
//  HelixGame.swift
//  Helix
//
//  Helix's own game type. Screens and services work with HelixGame; LiveContainer's app record
//  (LCAppModel) sits underneath as `engine`, the handle Helix gives back to LiveContainer when a
//  game is launched, signed or moved. Only Helix Core code should reach for `engine`: everything a
//  screen or service needs is here, in Helix's terms.
//
//  One HelixGame per installed app, handed out by HelixLibrary, so a game keeps its identity while
//  the Library redraws. It forwards the engine's change notifications, so views that observe a
//  HelixGame redraw when LiveContainer updates the app underneath.
//

import SwiftUI
import Combine

final class HelixGame: ObservableObject, Identifiable, Hashable {
    /// LiveContainer's record of this app: the execution engine's handle.
    let engine: LCAppModel
    private var relay: AnyCancellable?

    fileprivate init(_ engine: LCAppModel) {
        self.engine = engine
        relay = engine.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }
    }

    static func == (a: HelixGame, b: HelixGame) -> Bool { a.engine === b.engine }
    func hash(into h: inout Hasher) { h.combine(ObjectIdentifier(engine)) }

    // MARK: Identity

    /// Stable id for lists and selection.
    var id: String { engine.helixId }
    /// The key Helix stores this game's settings, stats and history under.
    var key: String { engine.appInfo.relativeBundlePath ?? engine.helixId }
    var name: String { engine.helixName }
    var icon: UIImage { engine.helixIcon }
    var bundleId: String { engine.helixBundleId }
    var version: String? { engine.appInfo.version() }
    var bundlePath: String? { engine.appInfo.bundlePath() }
    var installedOn: Date? { engine.appInfo.installationDate }
    var lastLaunched: Date? { engine.appInfo.lastLaunched }

    // MARK: State

    var isRunning: Bool { engine.isAppRunning }
    /// Installed in the shared (App Group) folder rather than Helix's own.
    var isShared: Bool { engine.uiIsShared }
    var isLocked: Bool { engine.appInfo.isLocked }
    var is32bit: Bool { engine.uiIs32bit }

    // MARK: Data containers

    var containers: [LCContainer] { engine.uiContainers }
    var selectedContainer: LCContainer? {
        get { engine.uiSelectedContainer }
        set { engine.uiSelectedContainer = newValue }
    }
    /// The container a launch uses: the selected one, else the first.
    var dataContainer: LCContainer? { engine.uiSelectedContainer ?? engine.uiContainers.first }

    // MARK: Launch settings

    var needsJIT: Bool {
        get { engine.uiIsJITNeeded }
        set { engine.uiIsJITNeeded = newValue }
    }
    var jitMethod: HelixJITMethod {
        get { engine.jitMethod }
        set { engine.jitMethod = newValue }
    }
    var jitScript: HelixJITScript {
        get { engine.jitScript }
        set { engine.jitScript = newValue }
    }
    /// The user's own imported JIT script (base64), if any.
    var customJITScript: String? {
        get { engine.jitLaunchScriptJs }
        set { engine.jitLaunchScriptJs = newValue }
    }
    var openIn: HelixOpenIn {
        get { engine.helixOpenIn }
        set { engine.helixOpenIn = newValue }
    }
    /// iOS's compatibility mode ("classic"), as for older apps. Some games (PPSSPP) only run this way.
    /// It opens full screen: multitask windows don't apply.
    var compatibilityMode: Bool {
        get { engine.uiClassicMode }
        set { objectWillChange.send(); engine.uiClassicMode = newValue }
    }
    /// Launch in safe mode every time (some games, like PPSSPP, only start that way).
    var alwaysSafe: Bool {
        get { engine.helixAlwaysSafe }
        set { objectWillChange.send(); engine.helixAlwaysSafe = newValue }
    }
    var safeKeepsJIT: Bool {
        get { engine.helixSafeKeepsJIT }
        set { objectWillChange.send(); engine.helixSafeKeepsJIT = newValue }
    }
    var keepAwake: Bool {
        get { engine.keepAwake }
        set { engine.keepAwake = newValue }
    }
    var gameBar: Bool {
        get { engine.gameBar }
        set { engine.gameBar = newValue }
    }
    var orientation: LCOrientationLock {
        get { engine.uiOrientationLock }
        set { engine.uiOrientationLock = newValue }
    }
    var tweakFolder: String? {
        get { engine.uiTweakFolder }
        set { engine.uiTweakFolder = newValue }
    }
    /// Launches with Helix's built-in JIT (rather than StikDebug or none).
    var usesBuiltInJIT: Bool { engine.helixUsesBuiltInJIT }

    /// A launch option Helix keeps with the app (language, arguments, environment).
    func option(_ key: String) -> Any? { engine.appInfo.helixOption(forKey: key) }
    func setOption(_ value: Any?, _ key: String) { engine.appInfo.setHelixOption(value, forKey: key) }
    /// The app ships its own JIT script (offered as a script choice).
    var hasOwnJITScript: Bool { engine.appOwnJITScript != nil }

    // MARK: Engine details
    // Everything else Helix needs from LiveContainer's record goes through here, so upstream changes land in one file.

    /// The name the app gives itself, before any Helix rename.
    var originalName: String? { engine.appInfo.displayName() }
    /// The bundle identifier the app was installed with.
    var installedBundleId: String? { engine.appInfo.bundleIdentifier() }
    /// The app's folder inside Helix's Applications folder.
    var bundleFolder: String? { engine.appInfo.relativeBundlePath }
    /// Where this app's custom cover art is stored.
    var coverKey: String { HelixCovers.key(engine.appInfo) }
    /// The data folders recorded with the installed app (what an uninstall may delete).
    var installedContainers: [LCContainer] { engine.appInfo.containers }
    /// Apps Helix never signs: marked "don't sign", or 32-bit (run through an emulator).
    var skipsSigning: Bool { engine.appInfo.dontSign || engine.appInfo.is32bit }

    /// Whether every binary's signature is still valid. Off the main thread: it reads the whole bundle.
    func signaturesValid() async -> Bool {
        let box = HelixInfoBox(engine.appInfo)
        return await Task.detached(priority: .utility) { box.info.helixSignaturesValid() }.value
    }
    /// Signs the app again with the current certificate.
    func resign() async throws { try await engine.signApp(force: true) }

    /// Whether a launch opens a multitask window (LiveContainer decides, from the app's and Helix's settings).
    var launchesInMultitask: Bool { engine.shouldLaunchInMultitaskMode }
    func run() async throws { try await engine.runApp() }

    func webClipConfig(container: String?, style: GeneratedIconStyle) -> [AnyHashable: Any] {
        engine.appInfo.generateWebClipConfig(withContainerId: container, iconStyle: style)
    }

    /// Adds a data folder (a save profile) to the app and writes LiveContainer's record into it.
    func addContainer(_ container: LCContainer, keychainGroup: Int) {
        engine.uiContainers.append(container)
        engine.appInfo.containers = containers
        container.makeLCContainerInfoPlist(appIdentifier: installedBundleId ?? "", keychainGroupId: keychainGroup)
    }

    /// Tells views watching this game to redraw (after changing something stored outside it).
    func changed() { objectWillChange.send() }
}

/// Carries an app record into a background task (it's only read there).
private final class HelixInfoBox: @unchecked Sendable {
    let info: LCAppInfo
    init(_ info: LCAppInfo) { self.info = info }
}

/// Hands out one HelixGame per LiveContainer app record.
enum HelixLibrary {
    private static var games: [ObjectIdentifier: HelixGame] = [:]
    private static let lock = NSLock()

    static func game(for engine: LCAppModel) -> HelixGame {
        lock.lock(); defer { lock.unlock() }
        let id = ObjectIdentifier(engine)
        if let g = games[id], g.engine === engine { return g }
        let g = HelixGame(engine)
        games[id] = g
        return g
    }

    static func games(for engines: [LCAppModel]) -> [HelixGame] { engines.map(game(for:)) }

    /// Drops games whose apps are gone (after an uninstall or a library reload).
    static func prune(keeping engines: [LCAppModel]) {
        lock.lock(); defer { lock.unlock() }
        let live = Set(engines.map(ObjectIdentifier.init))
        games = games.filter { live.contains($0.key) }
    }
}

extension LCAppModel {
    /// This app as Helix sees it.
    var game: HelixGame { HelixLibrary.game(for: self) }
}
