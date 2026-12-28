//
//  HelixHubHost.swift
//  HelixHub
//
//  What HelixHub needs from Helix, the app it runs inside. Helix (LiveContainer) exposes these from its own
//  binary, so they're looked up at run time: in a plain SideStore build they're simply missing and HelixHub
//  falls back quietly.
//

import UIKit

enum HelixHubHost {
    /// Helix's own settings (its standard UserDefaults), kept by LiveContainer as +[NSUserDefaults lcUserDefaults].
    static var helixDefaults: UserDefaults? {
        let selector = NSSelectorFromString("lcUserDefaults")
        guard (UserDefaults.self as AnyObject).responds(to: selector) else { return nil }
        return (UserDefaults.self as AnyObject).perform(selector)?.takeUnretainedValue() as? UserDefaults
    }

    /// Helix's URL scheme, e.g. "helix" or "helix2" on a second copy.
    static var helixScheme: String? {
        let selector = NSSelectorFromString("lcAppUrlScheme")
        guard (UserDefaults.self as AnyObject).responds(to: selector) else { return nil }
        return (UserDefaults.self as AnyObject).perform(selector)?.takeUnretainedValue() as? String
    }

    /// Helix's home folder (the real app container, not HelixHub's).
    static var helixHome: URL? {
        guard let path = ProcessInfo.processInfo.environment["LC_HOME_PATH"], !path.isEmpty else { return nil }
        return URL(fileURLWithPath: path, isDirectory: true)
    }

    static var isInsideHelix: Bool { helixScheme != nil }

    /// Helix reopens HelixHub at its next start while this is set (LCBootstrap, Helix's side), so closing the app
    /// on HelixHub brings you back to HelixHub, and closing it on Helix brings you back to Helix.
    /// The standalone SideStore app. It shares Helix's app group, so its database (with its own record in it) is
    /// HelixHub's too. HelixHub replaces it, so it never lists or refreshes that record: refreshing it would put
    /// SideStore back on the iPhone and use App IDs. The record itself is left alone for anyone still using SideStore.
    static let standaloneSideStoreID = "com.SideStore.SideStore"

    /// Apps HelixHub looks after: everything SideStore would, except the standalone SideStore itself.
    static func looksAfter(_ bundleIdentifier: String) -> Bool {
        bundleIdentifier == StoreApp.altstoreAppID || bundleIdentifier != standaloneSideStoreID
    }

    static let resumeKey = "helix.hub.resume"

    /// HelixHub is what's on screen now.
    static func markOpen() { helixDefaults?.set(true, forKey: resumeKey) }

    /// Switches back to Helix's library, the same way Helix's game bar does.
    @MainActor
    static func returnToHelix() {
        helixDefaults?.set(false, forKey: resumeKey)
        open(helixURL(path: "livecontainer-launch", query: [URLQueryItem(name: "bundle-name", value: "ui")]))
    }

    /// Hands an app's download link to Helix, which installs it into the library, then switches to Helix.
    @MainActor
    static func installInHelix(_ downloadURL: URL) {
        helixDefaults?.set(downloadURL.absoluteString, forKey: "helix.hub.pendingInstall")
        returnToHelix()
    }

    @MainActor
    private static func open(_ url: URL?) {
        guard let url else { return }
        guard let utils = NSClassFromString("LCSharedUtils") as AnyObject?,
              utils.responds(to: NSSelectorFromString("launchToGuestAppWithURL:")) else {
            UIApplication.shared.open(url)
            return
        }
        _ = utils.perform(NSSelectorFromString("launchToGuestAppWithURL:"), with: url)
    }

    private static func helixURL(path: String, query: [URLQueryItem]) -> URL? {
        var components = URLComponents()
        components.scheme = helixScheme ?? "livecontainer"
        components.host = path
        components.queryItems = query
        return components.url
    }

    /// LiveContainer puts a small version label over its built-in SideStore. HelixHub shows versions in its own
    /// settings instead, so the label is hidden (it's a separate pass-through window LiveContainer adds).
    @MainActor
    static func hideLiveContainerOverlays() {
        for case let scene as UIWindowScene in UIApplication.shared.connectedScenes {
            for window in scene.windows where String(describing: type(of: window)) == "PassthroughWindow" {
                window.isHidden = true
            }
        }
    }

    @MainActor
    static func startHidingLiveContainerOverlays() {
        hideLiveContainerOverlays()
        NotificationCenter.default.addObserver(forName: UIScene.didActivateNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { hideLiveContainerOverlays() }
        }
    }
}

extension HelixHubHost {
    /// Helix's own app bundle, kept by LiveContainer as +[NSUserDefaults lcMainBundle].
    static var helixBundle: Bundle? {
        let selector = NSSelectorFromString("lcMainBundle")
        guard (UserDefaults.self as AnyObject).responds(to: selector) else { return nil }
        return (UserDefaults.self as AnyObject).perform(selector)?.takeUnretainedValue() as? Bundle
    }

    /// Helix's Home Screen icon, for HelixHub's "Keep Helix running" card.
    static var helixIcon: UIImage? {
        guard let bundle = helixBundle else { return nil }
        let icons = bundle.infoDictionary?["CFBundleIcons"] as? [String: Any]
        let primary = icons?["CFBundlePrimaryIcon"] as? [String: Any]
        let files = (primary?["CFBundleIconFiles"] as? [String]) ?? []
        for name in files.reversed() {
            if let image = UIImage(named: name, in: bundle, compatibleWith: nil) { return image }
        }
        if let name = primary?["CFBundleIconName"] as? String {
            return UIImage(named: name, in: bundle, compatibleWith: nil)
        }
        return nil
    }

    /// The WireGuard Helix tunnel worked for HelixHub: tell Helix, so its built-in JIT uses the same tunnel.
    static func noteWireGuardInUse() {
        guard let defaults = helixDefaults, !defaults.bool(forKey: "helix.jit.wireguard") else { return }
        defaults.set(true, forKey: "helix.jit.wireguard")
        defaults.set(true, forKey: "helix.jit.wireguard.added")
    }

    /// Liquid Glass look, shared by Helix and HelixHub (switched in HelixHub's settings).
    static let liquidGlassKey = "helix.liquidGlass"
    static var liquidGlass: Bool {
        get { helixDefaults?.object(forKey: liquidGlassKey) as? Bool ?? UserDefaults.standard.object(forKey: liquidGlassKey) as? Bool ?? true }
        set { helixDefaults?.set(newValue, forKey: liquidGlassKey); UserDefaults.standard.set(newValue, forKey: liquidGlassKey) }
    }

    /// Helix's colour theme, so HelixHub looks like part of the same app.
    static var helixThemeID: String { helixDefaults?.string(forKey: "helix.theme") ?? "classic" }
    static var helixMotion: Bool { helixDefaults?.object(forKey: "helix.motion") as? Bool ?? true }
}
