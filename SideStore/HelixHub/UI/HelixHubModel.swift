//
//  HelixHubModel.swift
//  HelixHub
//
//  What HelixHub's screens show and do, on top of SideStore's own managers. Nothing here changes how SideStore
//  signs or installs: it calls the same AuthManager and AppManager entry points SideStore's screens call.
//

import SwiftUI
import CoreData
import Intents
import UniformTypeIdentifiers
import SideSign

@MainActor
final class HelixHubModel: ObservableObject {
    static let shared = HelixHubModel()

    struct AppRow: Identifiable, Equatable {
        let id: String              // bundle identifier
        let name: String
        let expiration: Date
        let isHelix: Bool
    }

    struct StoreRow: Identifiable, Equatable {
        let id: String              // bundle identifier
        let name: String
        let developer: String
        let subtitle: String?
        let iconURL: URL
        let downloadURL: URL?
        let source: String
    }

    enum Phase: Equatable {
        case idle
        case working(String)
        case done(String)
        case failed(HelixHubMessage)
    }

    @Published private(set) var accountName: String?
    @Published private(set) var appleID: String?
    @Published private(set) var apps: [AppRow] = []
    @Published private(set) var storeApps: [StoreRow] = []
    @Published private(set) var hasPairingFile = HelixHubPairing.hasPairingFile
    @Published var phase: Phase = .idle
    @Published var progress: Double?
    /// The sources already added (HelixHubModel.sourceKey), for the recommended list.
    @Published private(set) var sourceKeys: Set<String> = []
    @Published private(set) var refreshingIDs: Set<String> = []
    @Published var icons: [String: UIImage] = [:]
    @Published var showsPairingPicker = false
    /// The VPN answered at the last check (nil before the first one).
    @Published private(set) var vpnConnected: Bool?
    @Published private(set) var appIDUsage: AppIDUsage? = HelixHubModel.cachedAppIDUsage()
    /// Each App ID in use: which app or extension it's for, and when Apple frees it.
    @Published private(set) var appIDEntries: [AppIDEntry] = HelixHubModel.cachedAppIDEntries()
    /// Apps offloaded (taken off the iPhone with their data backed up), ready to turn back on.
    @Published private(set) var offloaded: [AppRow] = []

    /// Refresh everything when HelixHub opens, if an app has 2 days or less left.
    @Published var autoRefreshOnOpen = UserDefaults.standard.bool(forKey: "helixhub.autoRefresh") {
        didSet { UserDefaults.standard.set(autoRefreshOnOpen, forKey: "helixhub.autoRefresh") }
    }
    /// A notification the day before the first app runs out.
    @Published var expiryReminders = UserDefaults.standard.bool(forKey: "helixhub.reminders") {
        didSet {
            UserDefaults.standard.set(expiryReminders, forKey: "helixhub.reminders")
            HelixHubReminders.update(enabled: expiryReminders, apps: apps, askIfNeeded: expiryReminders)
        }
    }

    struct AppIDEntry: Identifiable, Equatable, Codable {
        let id: String          // the App ID's bundle identifier
        let title: String       // the app it belongs to
        let subtitle: String    // "App", "Widget extension", "Not on this iPhone"
        let expires: Date?
        let installed: Bool
        let isExtension: Bool
    }

    /// Free Apple Accounts get 10 App IDs at a time; each app and each of its extensions takes one, for 7 days.
    struct AppIDUsage: Equatable {
        let used: Int
        let limit: Int
        let nextFree: Date?
        /// How many of them are Helix's (the app and its extensions), as Apple lists them. Nil before it's known.
        var helix: Int? = nil
        var left: Int { max(0, limit - used) }
    }

    /// What to carry on with after the user picks a pairing file.
    private var afterPairingFile: (() -> Void)?

    private(set) var lastError: Error?
    weak var presenter: UIViewController?
    private var observers: [NSObjectProtocol] = []
    private var progressObservation: NSKeyValueObservation?

    var isSignedIn: Bool { accountName != nil && AuthManager.shared.isAuthenticated }
    var helixApp: AppRow? { apps.first(where: \.isHelix) }
    var otherApps: [AppRow] { apps.filter { !$0.isHelix } }
    var isWorking: Bool { if case .working = phase { return true } else { return false } }

    /// The one thing the user should do next, so the home screen only ever asks for one step.
    enum NextStep { case pairingFile, vpn, signIn, refresh }
    var nextStep: NextStep {
        if !hasPairingFile { return .pairingFile }
        if vpnConnected == false { return .vpn }
        if !isSignedIn { return .signIn }
        return .refresh
    }

    private init() {}

    func start() {
        Self.retireStandaloneSideStore()
        guard observers.isEmpty else { return }
        let context = DatabaseManager.shared.viewContext
        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: .NSManagedObjectContextObjectsDidChange, object: context, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.reload() }
        })
        observers.append(center.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                if HelixHubPairing.takeNewPairingFileIfAny(), let content = PairingFileManager.shared.fetchPairingFile() {
                    Task { try? await AppBootManager.shared.startMinimuxer(pairingFile: content) }
                }
                self?.hasPairingFile = HelixHubPairing.hasPairingFile
                self?.reload()
                Task { await self?.checkVPN() }
            }
        })
        reload()
        HelixHubPairing.shareWithHelixIfNeeded()
        Task { await checkVPN() }
        refreshAppIDUsage()
        refreshIfDueOnOpen()
    }

    /// "Refresh when HelixHub opens": only when something is close to running out, and only once per opening.
    func refreshIfDueOnOpen() {
        guard autoRefreshOnOpen, isSignedIn, !isWorking,
              let soonest = apps.map(\.expiration).min(), soonest.timeIntervalSinceNow < 2 * 86_400 else { return }
        HelixHubLog.note("Refreshing on open: an app has under 2 days left")
        refreshAll()
    }

    func checkVPN() async {
        vpnConnected = await HelixHubLoopback.check(wait: 4)
    }

    func reload() {
        let context = DatabaseManager.shared.viewContext
        let account = DatabaseManager.shared.activeAccount(in: context)
        let name = account.map { [$0.firstName, $0.lastName].filter { !$0.isEmpty }.joined(separator: " ") }
        accountName = account == nil ? nil : (name?.isEmpty == false ? name : account?.appleID)
        appleID = account?.appleID

        let installed = InstalledApp.all(satisfying: NSPredicate(format: "%K == YES", #keyPath(InstalledApp.isActive)),
                                         sortedBy: [NSSortDescriptor(keyPath: \InstalledApp.expirationDate, ascending: true)],
                                         in: context)
            .filter { HelixHubHost.looksAfter($0.bundleIdentifier) }
        let helixID = StoreApp.altstoreAppID
        let rows = installed.map {
            AppRow(id: $0.bundleIdentifier, name: $0.bundleIdentifier == helixID ? "Helix" : $0.name,
                   expiration: $0.expirationDate, isHelix: $0.bundleIdentifier == helixID)
        }
        if rows != apps { apps = rows }

        let inactive = InstalledApp.all(satisfying: NSPredicate(format: "%K == NO", #keyPath(InstalledApp.isActive)), in: context)
            .filter { $0.bundleIdentifier != helixID && HelixHubHost.looksAfter($0.bundleIdentifier) }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        let offloadedRows = inactive.map { AppRow(id: $0.bundleIdentifier, name: $0.name, expiration: $0.expirationDate, isHelix: false) }
        if offloadedRows != offloaded { offloaded = offloadedRows }
        HelixHubWidgetFeed.publish(rows)
        if expiryReminders { HelixHubReminders.update(enabled: true, apps: rows, askIfNeeded: false) }
        for app in installed + inactive where icons[app.bundleIdentifier] == nil {
            if app.bundleIdentifier == helixID, let icon = HelixHubHost.helixIcon {
                icons[helixID] = icon
                continue
            }
            let id = app.bundleIdentifier
            Task { [weak self] in
                if let image = try? await app.loadIcon() { self?.icons[id] = image }
            }
        }

        let installedIDs = Set(rows.map(\.id))
        let sources = Source.all(in: context)
        let keys = Set(sources.map { Self.sourceKey($0.sourceURL) })
        if keys != sourceKeys { sourceKeys = keys }
        var store: [StoreRow] = []
        var seen = Set<String>()
        for source in sources {
            for app in source.apps where !installedIDs.contains(app.bundleIdentifier) && seen.insert(app.bundleIdentifier).inserted {
                store.append(StoreRow(id: app.bundleIdentifier, name: app.name, developer: app.developerName,
                                      subtitle: app.subtitle, iconURL: app.iconURL,
                                      downloadURL: app.latestAvailableVersion?.downloadURL ?? app.downloadURL,
                                      source: source.name))
            }
        }
        store.sort { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        if store != storeApps { storeApps = store }
    }

    // MARK: - Actions

    func signIn() {
        guard !isWorking else { return }
        Task {
            phase = .working(String(localized: "Getting ready…"))
            guard await prepare(HelixHubDoctor.beforeSignIn, then: { [weak self] in self?.signIn() }) else { return }
            await performSignIn()
        }
    }

    /// The sign-in itself (HelixHub's sheet, SideStore's flow). True when it worked.
    @discardableResult
    private func performSignIn() async -> Bool {
        guard let presenter = topPresenter() else { phase = .idle; return false }
        phase = .working(String(localized: "Signing in…"))
        do {
            _ = try await AuthManager.shared.signIn(presentingViewController: presenter, skipHowTos: true)
            reload()
            phase = .done(String(localized: "Signed in"))
            HelixHubPairing.shareWithHelixIfNeeded()
            refreshAppIDUsage()
            return true
        } catch {
            handle(error, quietIfCancelled: true)
            return false
        }
    }

    func signOut() {
        Task {
            await AuthManager.shared.signOut()
            reload()
            appIDUsage = nil
            appIDEntries = []
            UserDefaults.standard.removeObject(forKey: "helixhub.appIDs.entries")
            phase = .idle
        }
    }

    /// Refreshes Helix, then every other app HelixHub looks after.
    func refreshAll() {
        let context = DatabaseManager.shared.viewContext
        refresh(InstalledApp.fetchAppsForRefreshingAll(in: context).map(\.bundleIdentifier).filter(HelixHubHost.looksAfter))
    }

    func refresh(appID: String) { refresh([appID]) }

    private func refresh(_ ids: [String]) {
        guard !isWorking else { return }
        guard !ids.isEmpty else {
            phase = .failed(HelixHubMessage(title: String(localized: "Nothing to refresh"),
                                            message: String(localized: "HelixHub hasn't found any apps it looks after yet."), fix: .none))
            return
        }
        Task {
            phase = .working(String(localized: "Getting ready…"))
            guard await prepare(HelixHubDoctor.beforeRefresh, then: { [weak self] in self?.refresh(ids) }) else { return }

            var results = await performRefresh(ids)
            // Apple ended this device's sign-in (another device signed in, or the token ran out): sign in again
            // with the saved password, then refresh, before the user sees an error.
            if let failure = firstFailure(results), HelixHubFailure.classify(failure) == .sessionExpired {
                HelixHubLog.note("Apple says this device's sign-in has expired (\(HelixHubAnisette.short(failure))): signing in again")
                HelixHubSignInHandler.useSavedPasswordOnce = true
                let signedIn = await performSignIn()
                HelixHubSignInHandler.useSavedPasswordOnce = false   // never carried over to a sign-in the user starts
                guard signedIn else { return }
                results = await performRefresh(ids)
            }
            // Something went wrong that the helper knows how to look into: let it fix what it can, then try again
            // once, before the user sees an error.
            if let failure = firstFailure(results), let checks = HelixHubDoctor.checks(after: failure) {
                HelixHubLog.note("Refresh failed (\(HelixHubAnisette.short(failure))); the helper is looking into it")
                phase = .working(String(localized: "Fixing a problem…"))
                let need = await HelixHubDoctor.shared.run(checks, visible: true)
                var fixed = need == nil
                if need == .connectVPN { fixed = await presentVPNSetup() }
                if fixed {
                    results = await performRefresh(ids)
                } else if let need {
                    show(need)
                    return
                }
            }
            finishRefresh(results)
        }
    }

    private func performRefresh(_ ids: [String]) async -> [String: Result<InstalledApp, Error>] {
        let context = DatabaseManager.shared.viewContext
        let installed = ids.compactMap { id in
            InstalledApp.first(satisfying: NSPredicate(format: "%K == %@", #keyPath(InstalledApp.bundleIdentifier), id), in: context)
        }
        guard !installed.isEmpty, let presenter = topPresenter() else { return [:] }

        lastError = nil
        refreshingIDs = Set(installed.map(\.bundleIdentifier))
        phase = .working(installed.count == 1 ? String(localized: "Refreshing \(installed[0].bundleIdentifier == StoreApp.altstoreAppID ? "Helix" : installed[0].name)…")
                                              : String(localized: "Refreshing \(installed.count) apps…"))
        progress = 0

        #if !os(tvOS)
        let interaction = INInteraction.refreshAllApps()
        Task { try? await interaction.donate() }
        #endif

        return await withCheckedContinuation { continuation in
            let group = AppManager.shared.refresh(installed, presentingViewController: presenter)
            progressObservation = group.progress.observe(\.fractionCompleted, options: [.new]) { [weak self] progress, _ in
                let value = progress.fractionCompleted
                Task { @MainActor in self?.progress = value }
            }
            group.completionHandler = { results in continuation.resume(returning: results) }
        }
    }

    private func firstFailure(_ results: [String: Result<InstalledApp, Error>]) -> Error? {
        results.values.lazy.compactMap { result -> Error? in
            if case .failure(let error) = result, !(error is CancellationError) { return error }
            return nil
        }.first
    }

    private func finishRefresh(_ results: [String: Result<InstalledApp, Error>]) {
        progressObservation = nil
        progress = nil
        refreshingIDs = []
        reload()
        refreshAppIDUsage()
        if let failure = firstFailure(results) {
            handle(failure, quietIfCancelled: true)
        } else if !results.isEmpty {
            phase = .done(String(localized: "All set for another 7 days"))
            UINotificationFeedbackGenerator().notificationOccurred(.success)
        } else {
            phase = .idle
        }
    }

    // MARK: - Getting ready (the helper)

    /// Runs the helper's checks for what's about to happen. Fixes what it can; for the VPN, shows "Connect the
    /// VPN" and carries on once it connects; for a pairing file, opens the picker and carries on with `then`
    /// after one is chosen. True when it's ready to go.
    private func prepare(_ checks: [HelixHubDoctor.Check], then: @escaping () -> Void, attempt: Int = 0) async -> Bool {
        let need = await HelixHubDoctor.shared.run(checks, visible: false)
        if let vpn = HelixHubDoctor.shared.steps.first(where: { $0.check == .vpn }) {
            switch vpn.state {
            case .ok, .fixed: vpnConnected = true
            case .needsYou: vpnConnected = false
            default: break
            }
        }
        guard let need else { return true }
        switch need {
        case .connectVPN where attempt < 2:
            phase = .idle
            guard await presentVPNSetup() else { return false }
            vpnConnected = true
            phase = .working(String(localized: "Getting ready…"))
            return await prepare(checks, then: then, attempt: attempt + 1)
        case .signIn where attempt < 2:
            guard await performSignIn() else { return false }
            return await prepare(checks, then: then, attempt: attempt + 1)
        case .chooseFile:
            afterPairingFile = then
            phase = .idle
            showsPairingPicker = true
            return false
        default:
            show(need)
            return false
        }
    }

    /// Tells the user the one thing they need to do.
    func show(_ need: HelixHubDoctor.NeedsYou) {
        switch need {
        case .chooseFile:
            phase = .failed(HelixHubMessage(title: String(localized: "Pairing file needed"),
                                            message: String(localized: "Choose the pairing file for this iPhone (from iloader or idevicepair)."), fix: .choosePairingFile))
        case .connectVPN:
            phase = .failed(HelixHubMessage(title: String(localized: "Connect the VPN"),
                                            message: String(localized: "Switch on WireGuard's Helix tunnel or LocalDevVPN, then try again."), fix: .turnOnVPN))
        case .signIn:
            phase = .failed(HelixHubMessage(title: String(localized: "Sign in first"),
                                            message: String(localized: "Sign in with your Apple Account."), fix: .signIn))
        case .tryLater(let reason):
            phase = .failed(HelixHubMessage(title: String(localized: "Not right now"), message: reason, fix: .tryAgain))
        }
        UINotificationFeedbackGenerator().notificationOccurred(.warning)
    }

    /// Shows "Connect the VPN" over whatever is on screen. True once the VPN connects; false if closed.
    func presentVPNSetup() async -> Bool {
        guard let top = topPresenter() else { return false }
        let setup = HelixHubVPNSetup()
        let host = HelixHubHostingController(rootView: HelixHubVPNView(setup: setup))
        host.modalPresentationStyle = .formSheet
        host.isModalInPresentation = true
        host.view.backgroundColor = UIColor(HH.ink)
        setup.host = host
        let connected = await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
            setup.finish = { [weak host] ok in
                if let host, host.presentingViewController != nil {
                    host.dismiss(animated: true) { continuation.resume(returning: ok) }
                } else {
                    continuation.resume(returning: ok)
                }
            }
            top.present(host, animated: true)
        }
        if connected { vpnConnected = true }
        return connected
    }

    /// Runs every check with the checklist on screen (Settings → Sign-in helper).
    func runHelper() {
        guard !HelixHubDoctor.shared.isRunning else { return }
        Task {
            let need = await HelixHubDoctor.shared.run(HelixHubDoctor.Check.allCases, visible: true)
            switch need {
            case nil:
                phase = .done(String(localized: "Everything's working"))
                vpnConnected = true
            case .connectVPN?:
                if await presentVPNSetup() { runHelper() }
            case .chooseFile?:
                showsPairingPicker = true
            case .signIn?:
                signIn()
            case .tryLater?:
                show(need!)
            }
        }
    }

    // MARK: - App IDs

    func refreshAppIDUsage() {
        guard isSignedIn else { return }
        let context = DatabaseManager.shared.viewContext
        guard let team = DatabaseManager.shared.activeTeam(in: context), team.type == .free else {
            appIDUsage = nil
            return
        }
        Task {
            guard let ids = try? await DeveloperPortalProxy.shared.fetchAppIDs() else { return }
            let now = Date()
            // Helix's App IDs are its own ID with the team added, and one more for each extension on top of that.
            let helixID = StoreApp.altstoreAppID
            let helix = ids.filter { $0.bundleIdentifier == helixID || $0.bundleIdentifier.hasPrefix(helixID + ".") }.count
            let usage = AppIDUsage(used: ids.count, limit: Team.maximumFreeAppIDs,
                                   nextFree: ids.compactMap(\.expirationDate).filter { $0 > now }.min(),
                                   helix: helix > 0 ? helix : nil)
            let entries = Self.describe(ids)
            withAnimation(.spring(response: 0.5, dampingFraction: 0.8)) {
                appIDUsage = usage
                appIDEntries = entries
            }
            if let data = try? JSONEncoder().encode(entries) { UserDefaults.standard.set(data, forKey: "helixhub.appIDs.entries") }
            let defaults = UserDefaults.standard
            defaults.set(usage.used, forKey: "helixhub.appIDs.used")
            defaults.set(usage.nextFree, forKey: "helixhub.appIDs.nextFree")
            defaults.set(usage.helix, forKey: "helixhub.appIDs.helix")
        }
    }

    /// Names each App ID after the app (or extension) HelixHub knows it by, soonest to free first.
    private static func describe(_ ids: [ALTAppID]) -> [AppIDEntry] {
        let context = DatabaseManager.shared.viewContext
        var owners: [String: (app: String, part: String?, installed: Bool)] = [:]
        for app in InstalledApp.all(in: context) where HelixHubHost.looksAfter(app.bundleIdentifier) {
            let name = app.bundleIdentifier == StoreApp.altstoreAppID ? "Helix" : app.name
            owners[app.resignedBundleIdentifier] = (name, nil, app.isActive)
            for ext in app.appExtensions {
                owners[ext.resignedBundleIdentifier] = (name, ext.name, app.isActive)
            }
        }
        return ids.map { id -> AppIDEntry in
            if let owner = owners[id.bundleIdentifier] {
                let part = owner.part.map { String(localized: "\($0) (extension)") } ?? String(localized: "App")
                return AppIDEntry(id: id.bundleIdentifier, title: owner.app,
                                  subtitle: owner.installed ? part : part + " · " + String(localized: "offloaded"),
                                  expires: id.expirationDate, installed: owner.installed, isExtension: owner.part != nil)
            }
            return AppIDEntry(id: id.bundleIdentifier, title: id.name.isEmpty ? id.bundleIdentifier : id.name,
                              subtitle: String(localized: "Not on this iPhone any more"), expires: id.expirationDate,
                              installed: false, isExtension: false)
        }
        .sorted { ($0.expires ?? .distantFuture) < ($1.expires ?? .distantFuture) }
    }

    private static func cachedAppIDEntries() -> [AppIDEntry] {
        guard AuthManager.shared.isAuthenticated, let data = UserDefaults.standard.data(forKey: "helixhub.appIDs.entries") else { return [] }
        return (try? JSONDecoder().decode([AppIDEntry].self, from: data)) ?? []
    }

    private static func cachedAppIDUsage() -> AppIDUsage? {
        let defaults = UserDefaults.standard
        guard defaults.object(forKey: "helixhub.appIDs.used") != nil, AuthManager.shared.isAuthenticated else { return nil }
        let nextFree = defaults.object(forKey: "helixhub.appIDs.nextFree") as? Date
        return AppIDUsage(used: defaults.integer(forKey: "helixhub.appIDs.used"), limit: Team.maximumFreeAppIDs,
                          nextFree: nextFree.flatMap { $0 > Date() ? $0 : nil },
                          helix: defaults.object(forKey: "helixhub.appIDs.helix") as? Int)
    }

    /// Hands an app from a source to Helix, which adds it to the library.
    func addToHelix(_ row: StoreRow) {
        guard let url = row.downloadURL else { return }
        HelixHubHost.installInHelix(url)
    }

    func importPairingFile(from url: URL) {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        do {
            try PairingFileManager.shared.importPairingFile(from: url)
            hasPairingFile = HelixHubPairing.hasPairingFile
            HelixHubPairing.shareWithHelixIfNeeded()
            phase = .done(String(localized: "Pairing file added"))
            let next = afterPairingFile
            afterPairingFile = nil
            if let content = PairingFileManager.shared.fetchPairingFile() {
                Task {
                    try? await AppBootManager.shared.startMinimuxer(pairingFile: content)
                    next?()
                }
            }
        } catch {
            handle(error, quietIfCancelled: false)
        }
    }

    /// Starts the sign-in helper afresh (servers, headers, provisioning), then checks everything.
    func fixSignInProblems() {
        HelixHubAnisette.resetAll()
        runHelper()
    }

    func copyDetails() {
        let log = HelixHubLog.shared
        Task {
            let text = HelixHubMessages.details(for: lastError) + "\n\n" + (await log.text())
            UIPasteboard.general.string = text
            phase = .done(String(localized: "Details copied"))
        }
    }

    func dismissMessage() {
        if case .working = phase { return }
        phase = .idle
    }

    // MARK: - Helpers

    private func handle(_ error: Error, quietIfCancelled: Bool) {
        lastError = error
        let message = HelixHubMessages.describe(error)
        if quietIfCancelled, message.fix == .none, message.message == String(localized: "Nothing was changed.") {
            phase = .idle
            return
        }
        phase = .failed(message)
        if message.fix == .choosePairingFile { hasPairingFile = false }
        UINotificationFeedbackGenerator().notificationOccurred(.error)
    }

    /// A failure with HelixHub's plain-words message for it, under `title`.
    func fail(_ error: Error, title: String) {
        handle(error, quietIfCancelled: true)
        if case .failed(let message) = phase {
            phase = .failed(HelixHubMessage(title: title, message: message.message.isEmpty ? message.title : message.message, fix: message.fix))
        }
    }

    /// Follows an install's progress in the bottom bar.
    func observeProgress(_ progress: Progress) {
        progressObservation = progress.observe(\.fractionCompleted, options: [.new]) { [weak self] progress, _ in
            let value = progress.fractionCompleted
            Task { @MainActor in self?.progress = value }
        }
    }

    func topPresenter() -> UIViewController? {
        var top = presenter
        while let next = top?.presentedViewController, !next.isBeingDismissed { top = next }
        return top
    }

    static var pairingFileTypes: [UTType] { PairingFileManager.supportedContentTypes }
}

extension HelixHubModel {
    /// Adds a source the same way SideStore's own Sources screen does, including its "only add sources you
    /// trust" confirmation.
    func addSource(_ text: String) {
        var trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty, !trimmed.contains("://") { trimmed = "https://" + trimmed }
        guard let url = URL(string: trimmed), url.host != nil, let presenter = topPresenter() else {
            phase = .failed(HelixHubMessage(title: String(localized: "That isn't a link"),
                                            message: String(localized: "Paste the full link to the source, starting with https://."), fix: .none))
            return
        }
        phase = .working(String(localized: "Adding source…"))
        Task {
            do {
                let context = DatabaseManager.shared.persistentContainer.newBackgroundContext()
                let source = try await AppManager.shared.fetchSource(sourceURL: url, managedObjectContext: context)
                phase = .idle
                try await AppManager.shared.add(source, message: nil, presentingViewController: presenter)
                reload()
                phase = .done(String(localized: "Source added"))
            } catch is CancellationError {
                phase = .idle
            } catch {
                lastError = error
                phase = .failed(HelixHubMessage(title: String(localized: "Couldn't add that source"),
                                                message: HelixHubAnisette.short(error), fix: .none))
            }
        }
    }
}

extension HelixHubModel {
    func promptForSource() {
        guard let presenter = topPresenter() else { return }
        let alert = UIAlertController(title: String(localized: "Add a source"),
                                      message: String(localized: "Paste the link to a source. Only add sources you trust."),
                                      preferredStyle: .alert)
        alert.addTextField { field in
            field.placeholder = "https://"
            field.keyboardType = .URL
            field.autocapitalizationType = .none
            field.autocorrectionType = .no
            field.text = UIPasteboard.general.hasURLs ? UIPasteboard.general.url?.absoluteString : nil
        }
        alert.addAction(UIAlertAction(title: String(localized: "Cancel"), style: .cancel))
        alert.addAction(UIAlertAction(title: String(localized: "Add"), style: .default) { [weak self, weak alert] _ in
            self?.addSource(alert?.textFields?.first?.text ?? "")
        })
        presenter.present(alert, animated: true)
    }
}
