//
//  HelixMultitask.swift
//  Helix
//
//  Helix's own multitasking, part of Helix Core. Games run in floating windows above all of
//  Helix (their own window layer, so full screen really is the whole screen), with a Helix-style
//  title bar, full screen, minimise into the Helix dock, and close.
//
//  HelixSceneHost (Helix's own file, adapted from LiveContainer's scene-hosting logic) hosts each
//  app's scene from the helper process; the window, its controls and the dock are Helix's too. LiveContainer's own windows
//  (DecoratedAppSceneViewController, MultitaskDockManager) are left as upstream and not used,
//  except for its separate-window mode on iPad (Settings → Multitask), which still opens
//  LiveContainer's native windows.
//

import SwiftUI
import UIKit
import notify

// MARK: - Manager

@objc final class HelixWindows: NSObject {
    @objc static let shared = HelixWindows()

    private(set) var windows: [HelixAppWindow] = [] {
        // A game window needs its keys; Helix's key guard steps aside while one is open.
        didSet { Task { @MainActor in HelixKeyGuard.refresh(); HelixInput.shared.gameWindowsChanged() } }
    }
    let dockModel = HelixDockModel()
    private var hostWindow: HelixWindowHost?
    private var dockHost: UIHostingController<HelixDockView>?

    /// The window Helix's Library is showing in (set by HelixRootView).
    static weak var mainScene: UIWindowScene?

    private var homeToken: Int32 = 0
    private var closeToken: Int32 = 0

    override init() {
        super.init()
        UserDefaults.standard.removeObject(forKey: "helix.multitask.fullScreen")   // old, shared by every game
        // The Helix bar's home button in a windowed game: Minimise minimises that game's window.
        notify_register_dispatch("com.E5N97.helix.window.home", &homeToken, .main) { [weak self] token in
            var pid: UInt64 = 0
            notify_get_state(token, &pid)
            let gamePid = Int32(truncatingIfNeeded: pid)
            if let window = self?.windows.first(where: { $0.gamePid == gamePid }) { window.minimise() }
            else { Self.showHelixScene(besides: gamePid) }   // the game is in its own iPadOS window
        }
        // A game's iPad window closed (from its own controls or its "terminated" screen): if Helix's own window
        // isn't showing, bring it back, rather than leaving the player on the Home Screen with Helix gone.
        NotificationCenter.default.addObserver(forName: UIScene.didDisconnectNotification, object: nil, queue: .main) { note in
            guard let scene = note.object as? UIWindowScene, scene !== Self.mainScene,
                  (scene.title ?? "").range(of: #" - \d+$"#, options: .regularExpression) != nil else { return }
            let helixShowing = Self.mainScene.map { $0.activationState == .foregroundActive || $0.activationState == .foregroundInactive } ?? false
            guard !helixShowing else { return }
            HelixPlayTogetherLogLine("Close: a game's iPad window closed with Helix not showing; opening Helix")
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { Self.showHelixScene(besides: 0) }
        }
        // Its Close option: close that game's window.
        notify_register_dispatch("com.E5N97.helix.window.close", &closeToken, .main) { [weak self] token in
            var pid: UInt64 = 0
            notify_get_state(token, &pid)
            let gamePid = Int32(truncatingIfNeeded: pid)
            if let window = self?.windows.first(where: { $0.gamePid == gamePid }) { window.close(); return }
            // In its own iPadOS window: close the window first. LiveContainer's window stops its game when its scene
            // goes away (the same as closing it from the window's own controls), so no "terminated" screen is left
            // in front. Stopping the game first showed that screen, and then Helix could mistake it for its own window.
            guard let (scene, game) = Self.gameScene(pid: gamePid) else { Self.showHelixScene(besides: gamePid); return }
            HelixPlayTogetherLogLine("Close: closing the game's iPad window (pid \(gamePid))")
            Self.showHelixScene(besides: gamePid, excluding: scene)
            UIApplication.shared.requestSceneSessionDestruction(scene.session, options: nil) { error in
                HelixPlayTogetherLogLine("Close: the window didn't close (\(error.localizedDescription)); stopping the game")
                game.terminate()
            }
            // If the game is somehow still running, stop it.
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
                if game.isAppRunning { HelixPlayTogetherLogLine("Close: game still running, stopping it"); game.terminate() }
            }
        }
    }

    /// A game in its own iPadOS window asked to minimise: bring Helix's Library window to the front instead
    /// (the game keeps running in its window). Its window's title ends in " - <pid>".
    /// When Helix's own window isn't open any more, a new one is opened.
    static func showHelixScene(besides pid: Int32, excluding gameScene: UIWindowScene? = nil) {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        // Helix's own window: the one Helix's Library opened in, while it's still there. Otherwise one that isn't a
        // game's window (no game in it, and not titled "<game> - <pid>", which a game's window keeps even after its
        // game has stopped). With none, a new Helix window opens.
        let isGameWindow: (UIWindowScene) -> Bool = { scene in
            scene === gameScene || !games(in: scene).isEmpty
                || (scene.title ?? "").range(of: #" - \d+$"#, options: .regularExpression) != nil
        }
        let helix = mainScene.flatMap { scenes.contains($0) && !isGameWindow($0) ? $0 : nil }
            ?? scenes.first { $0.session.role == .windowApplication && !isGameWindow($0) }
        UIApplication.shared.requestSceneSessionActivation(helix?.session, userActivity: nil, options: nil, errorHandler: nil)
    }

    /// Before a game opens in an iPad window: forget LiveContainer's record of an earlier window for its container
    /// (otherwise the launch only re-shows that old window, which shows "terminated"), and close any iPad window
    /// whose game has stopped. Returns whether one was closed, so the caller can give it a moment to go.
    @discardableResult
    static func forgetStaleIPadWindows(dataUUID: String) -> Bool {
        if #available(iOS 16.1, *) { MultitaskWindowManager.appDict[dataUUID] = nil }
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let stale = scenes.filter { scene in
            (scene.title ?? "").range(of: #" - \d+$"#, options: .regularExpression) != nil
                && !games(in: scene).contains { $0.isAppRunning }
        }
        for scene in stale {
            HelixPlayTogetherLogLine("Launch: closing a stopped game's iPad window (\(scene.title ?? ""))")
            UIApplication.shared.requestSceneSessionDestruction(scene.session, options: nil, errorHandler: nil)
        }
        return !stale.isEmpty
    }

    /// The iPadOS window showing the game with this pid.
    static func gameScene(pid: Int32) -> (UIWindowScene, AppSceneViewController)? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        for scene in scenes {
            if let game = games(in: scene).first(where: { $0.pid == pid }) { return (scene, game) }
        }
        // The window's title is "<game> - <pid>" (LiveContainer's MultitaskAppWindow).
        for scene in scenes where (scene.title ?? "").hasSuffix(" - \(pid)") {
            if let game = games(in: scene).first { return (scene, game) }
        }
        HelixPlayTogetherLogLine("Close: no iPad window found for the game (pid \(pid), \(scenes.count) windows)")
        return nil
    }

    /// Games shown in a scene's windows: found through view controllers and, since SwiftUI doesn't always make a
    /// representable's controller a child, through the views' responders too.
    private static func games(in scene: UIWindowScene) -> [AppSceneViewController] {
        var found: [AppSceneViewController] = []
        func add(_ game: AppSceneViewController) { if !found.contains(where: { $0 === game }) { found.append(game) } }
        func walk(_ vc: UIViewController) {
            if let game = vc as? AppSceneViewController { add(game) }
            vc.children.forEach(walk)
            if let presented = vc.presentedViewController { walk(presented) }
        }
        func walkViews(_ view: UIView, depth: Int) {
            if let game = view.next as? AppSceneViewController { add(game) }
            guard depth < 40 else { return }
            view.subviews.forEach { walkViews($0, depth: depth + 1) }
        }
        for window in scene.windows {
            if let root = window.rootViewController { walk(root) }
            walkViews(window, depth: 0)
        }
        return found
    }

    /// Opens the game picked for launch ("selected" / "selectedContainer") in a Helix window.
    func open(app: LCAppModel, completion: ((NSNumber?, Error?) -> Void)?) {
        guard LCUtils.liveProcessBundleIdentifier() != nil else {
            completion?(nil, NSError(domain: "Helix", code: 2, userInfo: [NSLocalizedDescriptionKey: String(localized: "Helix's helper extension is missing. Reinstall Helix in SideStore and keep app extensions.")]))
            return
        }
        let defaults = UserDefaults.standard
        guard let bundleId = defaults.string(forKey: "selected"), let dataUUID = defaults.string(forKey: "selectedContainer") else {
            completion?(nil, NSError(domain: "Helix", code: 3, userInfo: [NSLocalizedDescriptionKey: String(localized: "No app was chosen to open.")]))
            return
        }
        defaults.removeObject(forKey: "selected")
        defaults.removeObject(forKey: "selectedContainer")
        DispatchQueue.main.async {
            guard let host = self.ensureHost() else {
                completion?(nil, NSError(domain: "Helix", code: 4, userInfo: [NSLocalizedDescriptionKey: String(localized: "Helix couldn't create a window.")]))
                return
            }
            let window = HelixAppWindow(title: app.helixName, icon: app.helixIcon, bundleId: bundleId, dataUUID: dataUUID)
            window.pidHandler = completion
            self.windows.append(window)
            window.install(in: host.root)
            self.refreshDock()
            self.focus(window)
        }
    }

    /// A window for this data folder is open: show it and bring it to the front.
    @objc func bringToFront(dataUUID: String) -> Bool {
        guard let window = windows.first(where: { $0.dataUUID == dataUUID }) else { return false }
        window.restore()
        focus(window)
        return true
    }

    func focus(_ window: HelixAppWindow) {
        guard let host = hostWindow else { return }
        host.root.view.bringSubviewToFront(window.view)
        if let dock = dockHost?.view { host.root.view.bringSubviewToFront(dock) }
        windows.forEach { $0.setFocused($0 === window) }
        HelixInput.shared.gameWindowsChanged()
        host.makeKey()   // keyboard and controller input go to the focused game
        refreshDock()
    }

    func closed(_ window: HelixAppWindow) {
        windows.removeAll { $0 === window }
        refreshDock()
        if let next = windows.last(where: { !$0.isMinimised }) { focus(next) } else { returnKeyToHelixIfIdle() }
    }

    func minimised(_ window: HelixAppWindow) {
        HelixInput.shared.gameWindowsChanged()
        refreshDock()
        if let next = windows.last(where: { !$0.isMinimised && $0 !== window }) { focus(next) } else { returnKeyToHelixIfIdle() }
    }

    func fullScreenChanged() {
        hostWindow?.root.setNeedsStatusBarAppearanceUpdate()
        hostWindow?.root.setNeedsUpdateOfHomeIndicatorAutoHidden()
    }

    var hasFullScreenWindow: Bool { windows.contains { $0.isFullScreen && !$0.isMinimised } }

    /// Where the dock sits, so minimised windows can shrink towards it.
    var dockCenter: CGPoint {
        guard let host = hostWindow else { return .zero }
        if let dock = dockHost?.view, !dock.isHidden { return dock.center }
        return CGPoint(x: host.bounds.midX, y: host.bounds.maxY - 40)
    }

    func relayout() {
        windows.forEach { $0.hostResized() }
        layoutDock()
    }

    // MARK: Host and dock

    private func ensureHost() -> HelixWindowHost? {
        if let hostWindow { hostWindow.isHidden = false; return hostWindow }
        guard let scene = UIApplication.shared.connectedScenes
            .compactMap({ $0 as? UIWindowScene })
            .first(where: { $0.activationState == .foregroundActive }) ?? UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first
        else { return nil }
        let host = HelixWindowHost(windowScene: scene)
        host.windowLevel = .normal + 1
        host.backgroundColor = .clear
        host.isHidden = false
        hostWindow = host

        let dock = UIHostingController(rootView: HelixDockView(model: dockModel))
        dock.view.backgroundColor = .clear
        dock.sizingOptions = [.intrinsicContentSize]
        host.root.addChild(dock)
        host.root.view.addSubview(dock.view)
        dock.didMove(toParent: host.root)
        dock.view.addGestureRecognizer(UIPanGestureRecognizer(target: self, action: #selector(dragDock(_:))))
        dockHost = dock
        dockModel.onCompactChanged = { [weak self] in
            // Let SwiftUI resize first, then keep the dock where it was.
            DispatchQueue.main.async { self?.layoutDock() }
        }
        return host
    }

    private func refreshDock() {
        dockModel.items = windows.map { HelixDockModel.Item(id: $0.dataUUID, name: $0.windowTitle, icon: $0.icon, minimised: $0.isMinimised) }
        layoutDock()
        if windows.isEmpty {
            hostWindow?.isHidden = true
            returnKeyToHelixIfIdle()
        }
        fullScreenChanged()
    }

    private static let dockPositionKey = "helix.dock.position"

    private func layoutDock() {
        guard let host = hostWindow, let dock = dockHost else { return }
        // Shown while something is minimised, or while a window is full screen (to switch back).
        let show = windows.contains { $0.isMinimised } || windows.count > 1
        let size = dock.sizeThatFits(in: host.bounds.size)
        dock.view.bounds = CGRect(origin: .zero, size: size)
        // Where you last dragged it (stored as a fraction of the screen), else bottom centre.
        var center = CGPoint(x: host.bounds.midX, y: host.bounds.maxY - host.safeAreaInsets.bottom - size.height / 2 - 10)
        if let saved = UserDefaults.standard.array(forKey: Self.dockPositionKey) as? [Double], saved.count == 2 {
            center = CGPoint(x: host.bounds.width * saved[0], y: host.bounds.height * saved[1])
        }
        dock.view.center = clampedDockCenter(center, size: size, in: host)
        UIView.animate(withDuration: 0.3) {
            dock.view.alpha = show ? 1 : 0
            dock.view.transform = show ? .identity : CGAffineTransform(translationX: 0, y: 30)
        }
        dock.view.isUserInteractionEnabled = show
    }

    /// The dock's view has 10 pt of see-through padding (HelixDockView), so its visible edge can go
    /// to within 2 pt of the screen. Only the top keeps clear of the status bar.
    private static let dockPadding: CGFloat = 10

    private func clampedDockCenter(_ p: CGPoint, size: CGSize, in host: UIWindow) -> CGPoint {
        let reach = Self.dockPadding - 2
        let minX = size.width / 2 - reach, maxX = host.bounds.width - size.width / 2 + reach
        let minY = max(host.safeAreaInsets.top, 4) + size.height / 2 - reach
        let maxY = host.bounds.height - size.height / 2 + reach
        return CGPoint(x: min(max(p.x, minX), max(minX, maxX)), y: min(max(p.y, minY), max(minY, maxY)))
    }

    /// Drag the dock anywhere; it stays where you leave it. Near the left or right edge it stands up
    /// as a column and snaps flush to that side.
    @objc private func dragDock(_ pan: UIPanGestureRecognizer) {
        guard let host = hostWindow, let dockController = dockHost, let dock = dockHost?.view else { return }
        let finger = pan.location(in: host)
        let edgeZone: CGFloat = 56, flatZone: CGFloat = 110
        if !dockModel.vertical && (finger.x < edgeZone || finger.x > host.bounds.width - edgeZone) {
            setDockVertical(true, controller: dockController, around: finger, in: host)
        } else if dockModel.vertical && finger.x > flatZone && finger.x < host.bounds.width - flatZone {
            setDockVertical(false, controller: dockController, around: finger, in: host)
        }
        let t = pan.translation(in: host)
        pan.setTranslation(.zero, in: host)
        dock.center = clampedDockCenter(CGPoint(x: dock.center.x + t.x, y: dock.center.y + t.y), size: dock.bounds.size, in: host)
        if pan.state == .ended || pan.state == .cancelled {
            if dockModel.vertical {
                // Snap flush to the nearer side.
                let left = dock.center.x < host.bounds.midX
                let x = left ? -CGFloat.greatestFiniteMagnitude : CGFloat.greatestFiniteMagnitude
                let target = clampedDockCenter(CGPoint(x: x, y: dock.center.y), size: dock.bounds.size, in: host)
                UIView.animate(withDuration: 0.35, delay: 0, usingSpringWithDamping: 0.8, initialSpringVelocity: 0) { dock.center = target }
            }
            saveDockPosition(dock.center, in: host)
            UISelectionFeedbackGenerator().selectionChanged()
        }
    }

    private func setDockVertical(_ vertical: Bool, controller: UIHostingController<HelixDockView>, around point: CGPoint, in host: UIWindow) {
        UIImpactFeedbackGenerator(style: .soft).impactOccurred()
        dockModel.setVertical(vertical)
        controller.view.layoutIfNeeded()
        let size = controller.sizeThatFits(in: host.bounds.size)
        let center = controller.view.center
        UIView.animate(withDuration: 0.3, delay: 0, usingSpringWithDamping: 0.85, initialSpringVelocity: 0) {
            controller.view.bounds = CGRect(origin: .zero, size: size)
            controller.view.center = self.clampedDockCenter(center, size: size, in: host)
        }
    }

    private func saveDockPosition(_ center: CGPoint, in host: UIWindow) {
        UserDefaults.standard.set([Double(center.x / host.bounds.width), Double(center.y / host.bounds.height)], forKey: Self.dockPositionKey)
    }

    private func returnKeyToHelixIfIdle() {
        guard !windows.contains(where: { !$0.isMinimised }) else { return }
        UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap { $0.windows }
            .first { !($0 is HelixWindowHost) && !$0.isHidden && $0.windowLevel == .normal }?
            .makeKey()
    }

    /// Settings → Multitask → Reset dock: back to bottom centre, flat and full size.
    func resetDock() {
        UserDefaults.standard.removeObject(forKey: Self.dockPositionKey)
        dockModel.setVertical(false)
        if dockModel.compact { dockModel.toggleCompact() }
        layoutDock()
    }

    func restore(id: String) {
        guard let window = windows.first(where: { $0.dataUUID == id }) else { return }
        window.restore()
        focus(window)
    }

    func close(id: String) {
        windows.first(where: { $0.dataUUID == id })?.close()
    }
}

/// A full-screen, see-through window above Helix that holds the game windows and the dock.
/// Touches on empty space fall through to Helix underneath.
final class HelixWindowHost: UIWindow {
    let root = HelixWindowRootController()

    override init(windowScene: UIWindowScene) {
        super.init(windowScene: windowScene)
        rootViewController = root
    }

    required init?(coder: NSCoder) { fatalError() }

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        let view = super.hitTest(point, with: event)
        return view === root.view || view === self ? nil : view
    }
}

final class HelixWindowRootController: UIViewController {
    override func loadView() {
        view = UIView()
        view.backgroundColor = .clear
    }

    override var prefersStatusBarHidden: Bool { HelixWindows.shared.hasFullScreenWindow }
    override var prefersHomeIndicatorAutoHidden: Bool { HelixWindows.shared.hasFullScreenWindow }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        HelixWindows.shared.relayout()
    }
}

// MARK: - A game window

final class HelixAppWindow: UIViewController, HelixSceneHostDelegate {
    let windowTitle: String
    let icon: UIImage
    let dataUUID: String
    var pidHandler: ((NSNumber?, Error?) -> Void)?

    private var scene: HelixSceneHost!
    /// The game's process, so the Helix bar inside it can reach this window.
    var gamePid: Int32 { scene?.pid ?? 0 }
    private let clip = UIView()
    private let bar: UIHostingController<HelixWindowBar>
    private let handle: UIHostingController<HelixFullScreenHandle>
    private let grip = UIImageView()
    private let barModel = HelixWindowBarModel()

    private(set) var isFullScreen = false
    private(set) var isMinimised = false
    private var windowedFrame: CGRect = .zero
    private var closingByUser = false

    private static let barHeight: CGFloat = 44
    private static let corner: CGFloat = 22

    init(title: String, icon: UIImage, bundleId: String, dataUUID: String) {
        self.windowTitle = title
        self.icon = icon
        self.dataUUID = dataUUID
        bar = UIHostingController(rootView: HelixWindowBar(title: title, icon: icon, model: barModel))
        handle = UIHostingController(rootView: HelixFullScreenHandle(icon: icon, model: barModel))
        super.init(nibName: nil, bundle: nil)
        scene = HelixSceneHost(bundleId: bundleId, dataUUID: dataUUID, delegate: self)
        // Each game remembers whether you last had it full screen; new games open as a window.
        isFullScreen = UserDefaults.standard.bool(forKey: "helix.multitask.fullScreen.\(dataUUID)")
        barModel.fullScreen = isFullScreen
        barModel.onMinimise = { [weak self] in self?.minimise() }
        barModel.onFullScreen = { [weak self] in self?.toggleFullScreen() }
        barModel.onClose = { [weak self] in self?.close() }
    }

    required init?(coder: NSCoder) { fatalError() }

    func install(in root: UIViewController) {
        root.addChild(self)
        let bounds = root.view.bounds
        let landscape = bounds.width > bounds.height
        let size = CGSize(width: min(landscape ? 560 : 360, bounds.width - 40),
                          height: min((landscape ? 360 : 560) + Self.barHeight, bounds.height - 120))
        windowedFrame = CGRect(x: bounds.midX - size.width / 2, y: bounds.midY - size.height / 2, width: size.width, height: size.height)
        view.frame = isFullScreen ? bounds : windowedFrame
        root.view.addSubview(view)
        didMove(toParent: root)
        layoutChrome()

        // Opens with a little lift.
        view.alpha = 0
        view.transform = CGAffineTransform(scaleX: 0.9, y: 0.9)
        UIView.animate(withDuration: 0.45, delay: 0, usingSpringWithDamping: 0.82, initialSpringVelocity: 0) {
            self.view.alpha = 1
            self.view.transform = .identity
        }
    }

    override func loadView() {
        view = UIView()
        view.backgroundColor = .clear
        view.layer.shadowColor = UIColor.black.cgColor
        view.layer.shadowOpacity = 0.45
        view.layer.shadowRadius = 24
        view.layer.shadowOffset = CGSize(width: 0, height: 14)

        clip.backgroundColor = UIColor(Helix.ink)
        clip.layer.cornerCurve = .continuous
        clip.layer.masksToBounds = true
        clip.layer.borderWidth = 1
        clip.layer.borderColor = UIColor.white.withAlphaComponent(0.12).cgColor
        view.addSubview(clip)

        addChild(scene)
        clip.addSubview(scene.view)
        scene.didMove(toParent: self)

        addChild(bar)
        bar.view.backgroundColor = .clear
        clip.addSubview(bar.view)
        bar.didMove(toParent: self)
        bar.view.addGestureRecognizer(UIPanGestureRecognizer(target: self, action: #selector(dragWindow(_:))))

        addChild(handle)
        handle.view.backgroundColor = .clear
        handle.sizingOptions = [.intrinsicContentSize]
        view.addSubview(handle.view)
        handle.didMove(toParent: self)

        grip.image = UIImage(systemName: "arrow.up.left.and.arrow.down.right", withConfiguration: UIImage.SymbolConfiguration(pointSize: 11, weight: .bold))
        grip.tintColor = UIColor.white.withAlphaComponent(0.7)
        grip.contentMode = .center
        grip.backgroundColor = UIColor.black.withAlphaComponent(0.35)
        grip.layer.cornerRadius = 14
        grip.isUserInteractionEnabled = true
        grip.addGestureRecognizer(UIPanGestureRecognizer(target: self, action: #selector(resizeWindow(_:))))
        view.addSubview(grip)

        view.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(tapped)))
    }

    // MARK: Layout

    private func layoutChrome() {
        let bounds = view.bounds
        clip.frame = bounds
        clip.layer.cornerRadius = isFullScreen ? 0 : Self.corner
        clip.layer.borderWidth = isFullScreen ? 0 : 1
        let barHeight = isFullScreen ? 0 : Self.barHeight
        bar.view.frame = CGRect(x: 0, y: 0, width: bounds.width, height: Self.barHeight)
        bar.view.alpha = isFullScreen ? 0 : 1
        bar.view.isUserInteractionEnabled = !isFullScreen
        scene.view.frame = CGRect(x: 0, y: barHeight, width: bounds.width, height: bounds.height - barHeight)
        scene.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        grip.frame = CGRect(x: bounds.width - 34, y: bounds.height - 34, width: 28, height: 28)
        grip.alpha = isFullScreen ? 0 : 1
        let handleSize = handle.sizeThatFits(in: bounds.size)
        let top = isFullScreen ? max(view.window?.safeAreaInsets.top ?? 0, 8) : 0
        handle.view.frame = CGRect(x: bounds.midX - handleSize.width / 2, y: top, width: handleSize.width, height: handleSize.height)
        handle.view.isHidden = !isFullScreen
        view.layer.shadowOpacity = isFullScreen ? 0 : 0.45
    }

    func hostResized() {
        guard let bounds = view.superview?.bounds else { return }
        if isFullScreen {
            view.frame = bounds
        } else {
            // Keep the window on screen after a rotation.
            var frame = windowedFrame
            frame.size.width = min(frame.width, bounds.width - 20)
            frame.size.height = min(frame.height, bounds.height - 40)
            frame.origin.x = min(max(frame.minX, 10 - frame.width + 80), bounds.maxX - 80)
            frame.origin.y = min(max(frame.minY, bounds.minY + 20), bounds.maxY - Self.barHeight - 20)
            windowedFrame = frame
            view.frame = frame
        }
        layoutChrome()
        syncScene()
    }

    func setFocused(_ focused: Bool) {
        clip.layer.borderColor = (focused ? UIColor(Helix.cream).withAlphaComponent(0.55) : UIColor.white.withAlphaComponent(0.12)).cgColor
        barModel.focused = focused
    }

    // MARK: Actions

    @objc private func tapped() { HelixWindows.shared.focus(self) }

    @objc private func dragWindow(_ pan: UIPanGestureRecognizer) {
        guard !isFullScreen else { return }
        if pan.state == .began { HelixWindows.shared.focus(self) }
        let t = pan.translation(in: view.superview)
        pan.setTranslation(.zero, in: view.superview)
        view.center = CGPoint(x: view.center.x + t.x, y: view.center.y + t.y)
        windowedFrame = view.frame
        if pan.state == .ended { hostResized() }
    }

    @objc private func resizeWindow(_ pan: UIPanGestureRecognizer) {
        guard !isFullScreen else { return }
        let t = pan.translation(in: view.superview)
        pan.setTranslation(.zero, in: view.superview)
        var frame = view.frame
        frame.size.width = max(220, frame.width + t.x)
        frame.size.height = max(180, frame.height + t.y)
        view.frame = frame
        windowedFrame = frame
        layoutChrome()
        if pan.state == .ended || pan.state == .cancelled { syncScene() }
    }

    func toggleFullScreen() {
        guard let bounds = view.superview?.bounds else { return }
        UISelectionFeedbackGenerator().selectionChanged()
        isFullScreen.toggle()
        barModel.fullScreen = isFullScreen
        UserDefaults.standard.set(isFullScreen, forKey: "helix.multitask.fullScreen.\(dataUUID)")
        UIView.animate(withDuration: 0.45, delay: 0, usingSpringWithDamping: 0.85, initialSpringVelocity: 0) {
            self.view.frame = self.isFullScreen ? bounds : self.windowedFrame
            self.layoutChrome()
        }
        syncScene()
        if isFullScreen { barModel.showHandleBriefly() }
        HelixWindows.shared.fullScreenChanged()
    }

    func minimise() {
        guard !isMinimised else { return }
        isMinimised = true
        HelixHaptics.click()
        let target = HelixWindows.shared.dockCenter
        UIView.animate(withDuration: 0.38, delay: 0, options: .curveEaseIn) {
            let scale: CGFloat = 0.08
            self.view.transform = CGAffineTransform(translationX: target.x - self.view.center.x, y: target.y - self.view.center.y).scaledBy(x: scale, y: scale)
            self.view.alpha = 0
        } completion: { _ in
            self.view.isHidden = true
            self.view.transform = .identity
        }
        scene.keepForeground()
        HelixWindows.shared.minimised(self)
    }

    func restore() {
        guard isMinimised else { return }
        isMinimised = false
        view.isHidden = false
        let from = HelixWindows.shared.dockCenter
        view.transform = CGAffineTransform(translationX: from.x - view.center.x, y: from.y - view.center.y).scaledBy(x: 0.08, y: 0.08)
        view.alpha = 0
        UIView.animate(withDuration: 0.45, delay: 0, usingSpringWithDamping: 0.82, initialSpringVelocity: 0) {
            self.view.transform = .identity
            self.view.alpha = 1
        }
        scene.keepForeground()
        syncScene()
    }

    func close() {
        closingByUser = true
        HelixHaptics.unclick()
        if scene.isAppRunning { scene.terminate() } else { sceneHostAppDidExit(scene) }
    }

    // MARK: Scene

    /// Tells the app its size and safe area: none in a window, the screen's when full screen.
    private func syncScene() {
        let full = isFullScreen
        let insets = view.window?.safeAreaInsets ?? .zero
        let size = scene.view.bounds.size
        scene.updateSettings { settings in
            guard let settings else { return }
            settings.setForeground(true)
            let orientation = settings.interfaceOrientation()
            if full {
                settings.peripheryInsets = insets
                settings.safeAreaInsetsPortrait = UIDevice.current.userInterfaceIdiom == .pad ? insets : LCUIEdgeInsetsRotateToOrientation(insets, orientation)
            } else {
                settings.peripheryInsets = .zero
                settings.safeAreaInsetsPortrait = .zero
            }
            if orientation.isLandscape {
                settings.setFrame(CGRect(x: 0, y: 0, width: size.height, height: size.width))
            } else {
                settings.setFrame(CGRect(x: 0, y: 0, width: size.width, height: size.height))
            }
        }
    }

    func sceneHostAppDidExit(_ vc: HelixSceneHost) {
        DispatchQueue.main.async {
            // The app ended before it finished starting: the launch is still waiting to hear back.
            if let pending = self.pidHandler {
                self.pidHandler = nil
                pending(nil, NSError(domain: "Helix", code: 5, userInfo: [NSLocalizedDescriptionKey: String(localized: "\(self.windowTitle) closed before it finished opening.")]))
            }
            guard self.parent != nil else { return }   // already closed
            if !self.closingByUser { HelixHaptics.unclick() }
            UIView.animate(withDuration: 0.3, delay: 0, options: .curveEaseIn) {
                self.view.alpha = 0
                self.view.transform = CGAffineTransform(scaleX: 0.92, y: 0.92)
            } completion: { _ in
                self.willMove(toParent: nil)
                self.view.removeFromSuperview()
                self.removeFromParent()
            }
            HelixWindows.shared.closed(self)
        }
    }

    func sceneHost(_ vc: HelixSceneHost, didInitializeWithError error: (any Error)?) {
        DispatchQueue.main.async {
            if let error {
                vc.appTerminationCleanUp()
                self.pidHandler?(nil, error)
                self.pidHandler = nil
                self.closingByUser = true
                self.sceneHostAppDidExit(vc)
            } else {
                self.pidHandler?(NSNumber(value: vc.pid), nil)
                self.pidHandler = nil
                self.syncScene()
            }
        }
    }

    func sceneHostWillActivateScene(_ vc: HelixSceneHost) {
        vc.contentView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        syncScene()
    }

    func sceneHost(_ vc: HelixSceneHost, didUpdateFrom baseSettings: UIMutableApplicationSceneSettings, transitionContext context: Any, lifecycleActionType actionType: UInt32) {
        let full = isFullScreen
        let insets = view.window?.safeAreaInsets ?? .zero
        let size = scene.view.bounds.size
        vc.updateSettings { settings in
            guard let settings else { return }
            settings.userInterfaceStyle = baseSettings.userInterfaceStyle
            settings.setInterfaceOrientation(baseSettings.interfaceOrientation())
            settings.deviceOrientation = baseSettings.deviceOrientation
            settings.setForeground(true)
            let orientation = baseSettings.interfaceOrientation()
            if full {
                settings.peripheryInsets = insets
                settings.safeAreaInsetsPortrait = UIDevice.current.userInterfaceIdiom == .pad ? insets : LCUIEdgeInsetsRotateToOrientation(insets, orientation)
            } else {
                settings.peripheryInsets = .zero
                settings.safeAreaInsetsPortrait = .zero
            }
            if orientation.isLandscape {
                settings.setFrame(CGRect(x: 0, y: 0, width: size.height, height: size.width))
            } else {
                settings.setFrame(CGRect(x: 0, y: 0, width: size.width, height: size.height))
            }
        }
        if actionType == 2, let url = UserDefaults.standard.string(forKey: "launchAppUrlScheme") {
            UserDefaults.standard.removeObject(forKey: "launchAppUrlScheme")
            vc.openURLScheme(url)
        }
    }
}

// MARK: - Window chrome (SwiftUI, in Helix's style)

final class HelixWindowBarModel: ObservableObject {
    @Published var fullScreen = false
    @Published var focused = true
    @Published var handleExpanded = false
    var onMinimise: () -> Void = {}
    var onFullScreen: () -> Void = {}
    var onClose: () -> Void = {}
    private var collapseTask: Task<Void, Never>?

    func showHandleBriefly() {
        withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) { handleExpanded = true }
        collapseTask?.cancel()
        collapseTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(3))
            guard !Task.isCancelled else { return }
            withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) { self.handleExpanded = false }
        }
    }
}

/// The title bar: the game's icon and name, then minimise, full screen and close.
struct HelixWindowBar: View {
    let title: String
    let icon: UIImage
    @ObservedObject var model: HelixWindowBarModel

    var body: some View {
        HStack(spacing: 10) {
            Image(uiImage: icon).resizable().scaledToFill()
                .frame(width: 24, height: 24)
                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            Text(title).font(.system(size: 14, weight: .semibold)).foregroundStyle(.white.opacity(model.focused ? 1 : 0.6)).lineLimit(1)
            Spacer(minLength: 6)
            HelixWindowButton(symbol: "minus", tint: .white, action: model.onMinimise)
            HelixWindowButton(symbol: "arrow.up.left.and.arrow.down.right", tint: Helix.cream, action: model.onFullScreen)
            HelixWindowButton(symbol: "xmark", tint: .red, action: model.onClose)
        }
        .padding(.horizontal, 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.ultraThinMaterial)
        .background(Helix.ink.opacity(0.55))
        .overlay(alignment: .bottom) { Rectangle().fill(.white.opacity(0.08)).frame(height: 1) }
        .environment(\.colorScheme, .dark)
    }
}

struct HelixWindowButton: View {
    let symbol: String
    let tint: Color
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(tint == .white ? Helix.ink : tint)
                .frame(width: 28, height: 28)
                .background(tint == .white ? Color.white.opacity(0.85) : tint.opacity(0.18), in: Circle())
                .overlay(Circle().strokeBorder(tint.opacity(0.35), lineWidth: 1))
                .contentShape(Circle())
        }
        .buttonStyle(HelixPressStyle())
    }
}

/// In full screen: a small glass pill at the top. Tap it for exit full screen, minimise and close.
struct HelixFullScreenHandle: View {
    let icon: UIImage
    @ObservedObject var model: HelixWindowBarModel

    var body: some View {
        HStack(spacing: 8) {
            if model.handleExpanded {
                HelixWindowButton(symbol: "minus", tint: .white, action: model.onMinimise)
                HelixWindowButton(symbol: "arrow.down.right.and.arrow.up.left", tint: Helix.cream, action: model.onFullScreen)
                HelixWindowButton(symbol: "xmark", tint: .red, action: model.onClose)
            } else {
                Image(uiImage: icon).resizable().scaledToFill()
                    .frame(width: 18, height: 18)
                    .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
                Image(systemName: "chevron.down").font(.system(size: 10, weight: .bold)).foregroundStyle(.white.opacity(0.8))
            }
        }
        .padding(.horizontal, model.handleExpanded ? 8 : 10)
        .padding(.vertical, model.handleExpanded ? 6 : 5)
        .background(.ultraThinMaterial, in: Capsule())
        .overlay(Capsule().strokeBorder(.white.opacity(0.15)))
        .opacity(model.handleExpanded ? 1 : 0.55)
        .contentShape(Capsule())
        .onTapGesture { if !model.handleExpanded { UISelectionFeedbackGenerator().selectionChanged(); model.showHandleBriefly() } }
        .environment(\.colorScheme, .dark)
        .padding(4)
    }
}

// MARK: - Dock

final class HelixDockModel: ObservableObject {
    struct Item: Identifiable, Equatable {
        let id: String
        let name: String
        let icon: UIImage
        let minimised: Bool
        static func == (a: Item, b: Item) -> Bool { a.id == b.id && a.minimised == b.minimised }
    }
    @Published var items: [Item] = []
    /// Shrunk to a small pill (double-tap to switch).
    @Published var compact = UserDefaults.standard.bool(forKey: "helix.dock.compact")
    /// Standing up against the left or right edge.
    @Published var vertical = UserDefaults.standard.bool(forKey: "helix.dock.vertical")
    var onCompactChanged: () -> Void = {}

    func setVertical(_ on: Bool) {
        guard on != vertical else { return }
        withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) { vertical = on }
        UserDefaults.standard.set(on, forKey: "helix.dock.vertical")
    }

    func toggleCompact() {
        UIImpactFeedbackGenerator(style: .soft).impactOccurred()
        withAnimation(.spring(response: 0.4, dampingFraction: 0.8)) { compact.toggle() }
        UserDefaults.standard.set(compact, forKey: "helix.dock.compact")
        onCompactChanged()
    }
}

/// The games that are open, as a glass shelf. Tap a game to bring it back; hold it to close it.
/// Drag the dock to move it; double-tap its background (or the pill) to shrink or expand it.
struct HelixDockView: View {
    @ObservedObject var model: HelixDockModel

    private var stack: AnyLayout { model.vertical ? AnyLayout(VStackLayout(spacing: 12)) : AnyLayout(HStackLayout(spacing: 12)) }

    var body: some View {
        Group {
            if model.compact { compactDock } else { fullDock }
        }
        .environment(\.colorScheme, .dark)
        .padding(10)
    }

    private var fullDock: some View {
        let outer = model.vertical ? AnyLayout(HStackLayout(spacing: 6)) : AnyLayout(VStackLayout(spacing: 6))
        return outer {
            // Grab handle: along the top, or along the inner side when standing up.
            Capsule().fill(.white.opacity(0.35))
                .frame(width: model.vertical ? 4 : 34, height: model.vertical ? 34 : 4)
            stack {
                ForEach(model.items) { item in
                    Button {
                        UISelectionFeedbackGenerator().selectionChanged()
                        HelixWindows.shared.restore(id: item.id)
                    } label: {
                        let dot = Circle().fill(item.minimised ? Color.white.opacity(0.35) : Helix.cream).frame(width: 5, height: 5)
                        let icon = Image(uiImage: item.icon).resizable().scaledToFill()
                            .frame(width: 46, height: 46)
                            .clipShape(RoundedRectangle(cornerRadius: 46 * 0.2237, style: .continuous))
                            .opacity(item.minimised ? 0.75 : 1)
                        if model.vertical { HStack(spacing: 4) { icon; dot } } else { VStack(spacing: 4) { icon; dot } }
                    }
                    .buttonStyle(HelixPressStyle())
                    .contextMenu {
                        Button { HelixWindows.shared.restore(id: item.id) } label: { Label("Show", systemImage: "macwindow") }
                        Button(role: .destructive) { HelixWindows.shared.close(id: item.id) } label: { Label("Close \(item.name)", systemImage: "xmark") }
                        Button { model.toggleCompact() } label: { Label("Shrink dock", systemImage: "arrow.down.right.and.arrow.up.left") }
                    }
                    .transition(.scale.combined(with: .opacity))
                }
            }
        }
        .padding(.horizontal, model.vertical ? 8 : 14)
        .padding(.vertical, model.vertical ? 14 : 8)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).strokeBorder(.white.opacity(0.14)))
        .contentShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
        .onTapGesture(count: 2) { model.toggleCompact() }
        .shadow(color: .black.opacity(0.4), radius: 18, y: 8)
        .animation(.spring(response: 0.4, dampingFraction: 0.8), value: model.items)
    }

    /// Shrunk: the games' icons overlapping in a small pill (a column when standing up), with a count.
    private var compactDock: some View {
        let outer = model.vertical ? AnyLayout(VStackLayout(spacing: 8)) : AnyLayout(HStackLayout(spacing: 8))
        let icons = model.vertical ? AnyLayout(VStackLayout(spacing: -10)) : AnyLayout(HStackLayout(spacing: -10))
        return outer {
            icons {
                ForEach(model.items.prefix(3)) { item in
                    Image(uiImage: item.icon).resizable().scaledToFill()
                        .frame(width: 26, height: 26)
                        .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(.black.opacity(0.4)))
                }
            }
            if model.items.count > 1 {
                Text("\(model.items.count)").font(.system(size: 13, weight: .bold)).foregroundStyle(Helix.cream)
            }
        }
        .padding(.horizontal, model.vertical ? 7 : 10)
        .padding(.vertical, model.vertical ? 10 : 7)
        .background(.ultraThinMaterial, in: Capsule())
        .overlay(Capsule().strokeBorder(.white.opacity(0.16)))
        .contentShape(Capsule())
        .onTapGesture(count: 2) { model.toggleCompact() }
        .contextMenu {
            Button { model.toggleCompact() } label: { Label("Expand dock", systemImage: "arrow.up.left.and.arrow.down.right") }
            ForEach(model.items) { item in
                Button { HelixWindows.shared.restore(id: item.id) } label: { Label(item.name, systemImage: "macwindow") }
            }
        }
        .shadow(color: .black.opacity(0.4), radius: 12, y: 6)
    }
}
