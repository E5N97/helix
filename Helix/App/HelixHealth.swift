//
//  HelixHealth.swift
//  Helix
//
//  Setup health checks (app group, certificate, multitask helper, JIT, signing),
//  a launch log with plain-English explanations of failures, device and memory
//  info, and a privacy-safe diagnostics report.
//

import SwiftUI
import UserNotifications
import os

// MARK: - Status, checks, fixes

enum HelixStatus {
    case ok, warn, fail

    var color: Color {
        switch self {
        case .ok: Helix.ready
        case .warn: .orange
        case .fail: .red
        }
    }

    var icon: String {
        switch self {
        case .ok: "checkmark.circle.fill"
        case .warn: "exclamationmark.triangle.fill"
        case .fail: "xmark.octagon.fill"
        }
    }
}

/// What the "Fix" button does. Most problems can only be fixed in SideStore, so most fixes take you there or explain how.
enum HelixFix {
    case importCertificate, setUpJIT, getStikDebug, openSideStore, openLocalDevVPN

    var title: String {
        switch self {
        case .importCertificate: HelixHubLink.isAvailable ? String(localized: "Open HelixHub") : String(localized: "Import from SideStore")
        case .setUpJIT: String(localized: "Set up JIT")
        case .getStikDebug: String(localized: "Get StikDebug")
        case .openSideStore: String(localized: "Open SideStore")
        case .openLocalDevVPN: HelixWireGuard.named(String(localized: "Open LocalDevVPN"))
        }
    }

    @MainActor func perform() {
        switch self {
        case .importCertificate:
            if HelixHubLink.isAvailable {
                // HelixHub built in: Helix takes its certificate by itself; HelixHub makes it when it signs in.
                DataManager.shared.model.panel = nil
                Task { @MainActor in
                    await HelixHubLink.adoptCertificate()
                    if LCUtils.certificateData() == nil { HelixHubLink.open(delegate: nil) }
                }
            } else {
                // Ask SideStore directly; the certificate comes back through helix://certificate.
                Task { _ = await HelixCertificateImport.requestFromStore() }
            }
        case .setUpJIT:
            DataManager.shared.model.panel = .jit
        case .getStikDebug:
            UIApplication.shared.open(URL(string: "https://github.com/StikDebug/StikDebug")!)
        case .openSideStore:
            UIApplication.shared.open(URL(string: "sidestore://")!)
        case .openLocalDevVPN:
            HelixVPN.open()
        }
    }
}

struct HelixCheck: Identifiable {
    let id: String
    let title: String
    var status: HelixStatus
    var detail: String
    var fix: HelixFix?
}

/// A problem explained in plain English, shown as an alert.
struct HelixIssue: Identifiable {
    let id = UUID()
    var title: String
    let advice: String
    var fix: HelixFix?
    var raw = ""
}

// MARK: - Explaining errors

enum HelixExplain {
    /// Turns LiveContainer's raw error text into something a person can act on.
    static func issue(for raw: String) -> HelixIssue {
        var result = build(raw)
        result.raw = raw
        return result
    }

    private static func build(_ raw: String) -> HelixIssue {
        let m = raw.lowercased()
        if m.contains("jitless mode is required") || m.contains("certnotimported") || (m.contains("certificate") && m.contains("not")) {
            return HelixIssue(title: String(localized: "JIT-less mode isn't set up"),
                              advice: String(localized: "Helix needs your SideStore certificate to run apps. Open Settings, then Import Certificate from SideStore."),
                              fix: .importCertificate)
        }
        if m.contains("jit was not enabled") {
            return HelixIssue(title: String(localized: "This app needs JIT"),
                              advice: HelixDebugger.isReady
                                ? HelixWireGuard.named(String(localized: "JIT wasn't enabled. Make sure LocalDevVPN is connected, then try again. Settings → JIT shows the last JIT log."))
                                : String(localized: "JIT wasn't enabled. Turn on Launch with JIT on the app's card, and set up JIT in Settings → JIT."),
                              fix: .setUpJIT)
        }
        if m.contains("liveprocess extension not found") || m.contains("keep extensions") {
            return HelixIssue(title: String(localized: "Multitask helper missing"),
                              advice: String(localized: "Multitask windows need Helix's helper extension, and the install removed it. Reinstall Helix in SideStore and choose to keep app extensions."))
        }
        if m.contains("ran out of memory") {
            return HelixIssue(title: String(localized: "iOS closed the app for memory"),
                              advice: String(localized: "It was using more memory than iOS allows. Close other apps before playing, lower the game's resolution or settings, and use full screen rather than a multitask window."))
        }
        if m.hasPrefix("crashed (") {
            return HelixIssue(title: String(localized: "The app crashed"),
                              advice: String(localized: "It stopped unexpectedly (\(String(raw.dropFirst(9).prefix { $0 != ")" }))). If it happens again, open its card and choose Launch in safe mode: a tweak or setting is often the cause."))
        }
        if m.contains("app bundle not found") || m.contains("lcappinfo.plist") {
            return HelixIssue(title: String(localized: "Helix can't find that app's files"),
                              advice: String(localized: "The app may have been removed or only half installed. If it's still in your Library, uninstall it and install the IPA again. Your data is kept unless you choose to delete it."))
        }
        if m.contains("failed to obtain pid") {
            return HelixIssue(title: String(localized: "The multitask window couldn't start"),
                              advice: String(localized: "The helper didn't answer. Close Helix completely and try again. If it keeps happening, copy diagnostics from Settings, Setup and health."))
        }
        if m.contains("app group") || m.contains("lcshareddefaults") {
            return HelixIssue(title: String(localized: "Shared app group isn't available"),
                              advice: String(localized: "Helix needs its entitlements to share data with its helper. Install the official Helix IPA with SideStore, not one built without signing."))
        }
        if m.contains("sign") && (m.contains("fail") || m.contains("error")) {
            return HelixIssue(title: String(localized: "Signing the app failed"),
                              advice: String(localized: "Check your certificate in Settings, Setup and health. You can also try the app's Advanced settings, then Force re-sign."))
        }
        return HelixIssue(title: String(localized: "The app couldn't open"), advice: raw)
    }
}

// MARK: - Launch log

struct HelixLaunchEntry: Codable, Identifiable {
    var id = UUID()
    var date: Date
    var appKey: String
    var appName: String
    var mode: String
    var jit: Bool
    var ok: Bool
    var message: String?
}

@MainActor
final class HelixLaunchLog: ObservableObject {
    static let shared = HelixLaunchLog()
    @Published private(set) var entries: [HelixLaunchEntry] = []

    private let url: URL = {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Helix")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("launch-log.json")
    }()

    private init() {
        if let data = try? Data(contentsOf: url), let list = try? JSONDecoder().decode([HelixLaunchEntry].self, from: data) {
            entries = list
        }
    }

    func record(app: HelixGame, mode: String, ok: Bool, message: String? = nil) {
        let appKey = app.key
        HelixAppStats.opened(appKey, previousOK: entries.first { $0.appKey == appKey }?.ok ?? true)
        entries.insert(HelixLaunchEntry(date: Date(), appKey: app.key, appName: app.name,
                                        mode: mode, jit: app.needsJIT, ok: ok, message: message), at: 0)
        if entries.count > 200 { entries.removeLast(entries.count - 200) }
        UserDefaults.standard.set(app.name, forKey: "helix.lastLaunchedApp")
        UserDefaults.standard.set(app.key, forKey: "helix.lastLaunchedKey")
        persist()
    }

    /// An error reported after the app was relaunched (it can't be tied to a call stack, so it goes to the last app).
    func recordLateError(_ message: String) {
        let key = UserDefaults.standard.string(forKey: "helix.lastLaunchedKey") ?? ""
        let name = UserDefaults.standard.string(forKey: "helix.lastLaunchedApp") ?? "An app"
        // Usually this belongs to the launch that was just recorded: mark that one as failed.
        if let first = entries.first, first.appKey == key, first.ok, -first.date.timeIntervalSinceNow < 180 {
            markLastFailed(message)
            return
        }
        entries.insert(HelixLaunchEntry(date: Date(), appKey: key, appName: name, mode: "classic", jit: false, ok: false, message: message), at: 0)
        HelixAppStats.failed(key)
        persist()
    }

    /// An app that ended badly while Helix wasn't running (crash or memory kill), found from its usage record.
    func recordEnding(appKey: String, appName: String, date: Date, message: String) {
        entries.insert(HelixLaunchEntry(date: date, appKey: appKey, appName: appName, mode: "classic", jit: false, ok: false, message: message), at: 0)
        entries.sort { $0.date > $1.date }
        HelixAppStats.failed(appKey)
        persist()
    }

    func markLastFailed(_ message: String) {
        guard !entries.isEmpty else { return }
        if entries[0].ok { HelixAppStats.failed(entries[0].appKey) }
        entries[0].ok = false
        entries[0].message = message
        persist()
    }

    func entries(for key: String) -> [HelixLaunchEntry] { entries.filter { $0.appKey == key } }

    private func persist() {
        if let data = try? JSONEncoder().encode(entries) { try? data.write(to: url, options: .atomic) }
    }
}

// MARK: - Signing

enum HelixSigning {
    /// SideStore puts the provisioning profile in the app; its expiry is when Helix stops opening.
    static var profile: [String: Any]? {
        guard let url = Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision"),
              let data = try? Data(contentsOf: url),
              let start = data.range(of: Data("<?xml".utf8)),
              let end = data.range(of: Data("</plist>".utf8)) else { return nil }
        let xml = Data(data[start.lowerBound..<end.upperBound])
        return (try? PropertyListSerialization.propertyList(from: xml, options: [], format: nil)) as? [String: Any]
    }

    /// The profile baked into the app. SideStore's refresh installs a new profile on the device
    /// without reinstalling Helix, so this one goes stale after the first refresh.
    static var bundledExpiry: Date? { profile?["ExpirationDate"] as? Date }

    private struct StoreSnapshot: Decodable {
        struct Item: Decodable { var bundleIdentifier: String; var expirationDate: Date; var refreshedDate: Date? }
        var allApps: [Item]?
        var activeApps: [Item]?
    }

    /// What SideStore itself knows: it writes widget_data.json (for its widget) into the app group
    /// Helix shares, with each app's current expiry. Read once per call; it's a ~1 KB file.
    static var storeRecord: (expiry: Date, refreshed: Date?)? {
        let mine = Bundle.main.bundleIdentifier ?? ""
        let team = LCSharedUtils.teamIdentifier() ?? ""
        for group in ["group.com.SideStore.SideStore.\(team)", "group.com.rileytestut.AltStore.\(team)", LCSharedUtils.appGroupID() ?? ""] {
            guard !group.isEmpty,
                  let dir = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group),
                  let data = try? Data(contentsOf: dir.appendingPathComponent("widget_data.json")),
                  let snap = try? JSONDecoder().decode(StoreSnapshot.self, from: data) else { continue }
            let items = (snap.allApps ?? []) + (snap.activeApps ?? [])
            // SideStore records the original ID (com.E5N97.helix); the installed one has the team ID appended.
            if let item = items.filter({ mine == $0.bundleIdentifier || mine.hasPrefix($0.bundleIdentifier + ".") })
                .max(by: { $0.expirationDate < $1.expirationDate }) {
                return (item.expirationDate, item.refreshedDate)
            }
        }
        return nil
    }

    /// The later of the two: a refresh only ever moves expiry forward.
    static var expiry: Date? {
        let dates = [bundledExpiry, storeRecord?.expiry].compactMap { $0 }
        return dates.max()
    }

    /// Where the date came from, for the health detail.
    static var expirySource: String {
        if let store = storeRecord?.expiry, store >= (bundledExpiry ?? .distantPast) { return String(localized: "from SideStore") }
        return String(localized: "from the install profile")
    }

    static var daysLeft: Int? {
        guard let expiry else { return nil }
        // Whole days left, like SideStore shows; 1 until it actually runs out, then 0.
        let left = expiry.timeIntervalSinceNow
        return left <= 0 ? 0 : max(1, Int(left / 86_400))
    }

    static let reminderKey = "helix.expiryReminder"

    /// Call on each health run: if a refresh moved the expiry, move the reminders with it.
    static func rescheduleIfMoved() async {
        guard remindersOn, let e = expiry else { return }
        let key = "helix.expiryScheduledFor"
        if abs(UserDefaults.standard.double(forKey: key) - e.timeIntervalSince1970) > 60 {
            UserDefaults.standard.set(e.timeIntervalSince1970, forKey: key)
            await scheduleReminders()
        }
    }
    static var remindersOn: Bool { UserDefaults.standard.bool(forKey: reminderKey) }

    /// Schedules a reminder a day before, and a few hours before, Helix expires.
    static func scheduleReminders() async {
        let center = UNUserNotificationCenter.current()
        let ids = ["helix.expiry.1d", "helix.expiry.3h"]
        center.removePendingNotificationRequests(withIdentifiers: ids)
        guard remindersOn, let expiry else { return }
        let plan: [(String, TimeInterval, String)] = [
            (ids[0], 86_400, String(localized: "Helix expires tomorrow. Open SideStore and refresh it so your apps keep opening.")),
            (ids[1], 3 * 3_600, String(localized: "Helix expires in a few hours. Refresh it in SideStore now.")),
        ]
        for (id, lead, text) in plan {
            let fire = expiry.addingTimeInterval(-lead)
            guard fire.timeIntervalSinceNow > 60 else { continue }
            let content = UNMutableNotificationContent()
            content.title = "Helix"
            content.body = text
            content.sound = .default
            let trigger = UNTimeIntervalNotificationTrigger(timeInterval: fire.timeIntervalSinceNow, repeats: false)
            try? await center.add(UNNotificationRequest(identifier: id, content: content, trigger: trigger))
        }
    }

    static func setReminders(_ on: Bool) async -> Bool {
        if on {
            let granted = (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])) ?? false
            guard granted else { return false }
        }
        UserDefaults.standard.set(on, forKey: reminderKey)
        await scheduleReminders()
        return true
    }
}

// MARK: - Device and memory

enum HelixDevice {
    static var model: String {
        var size = 0
        sysctlbyname("hw.machine", nil, &size, nil, 0)
        var buf = [CChar](repeating: 0, count: max(size, 1))
        sysctlbyname("hw.machine", &buf, &size, nil, 0)
        return String(cString: buf)
    }

    static var ramBytes: Int64 { Int64(ProcessInfo.processInfo.physicalMemory) }

    /// What this process can still allocate before iOS ends it (Apple's recommended measure).
    static var availableBytes: Int64 { Int64(os_proc_available_memory()) }

    static var thermal: String {
        switch ProcessInfo.processInfo.thermalState {
        case .nominal: String(localized: "Normal")
        case .fair: String(localized: "Warm")
        case .serious: String(localized: "Hot")
        case .critical: String(localized: "Very hot")
        @unknown default: String(localized: "Unknown")
        }
    }

    static var thermalStatus: HelixStatus {
        switch ProcessInfo.processInfo.thermalState {
        case .nominal, .fair: .ok
        case .serious: .warn
        default: .fail
        }
    }

    static func batteryText() -> String {
        UIDevice.current.isBatteryMonitoringEnabled = true
        let level = UIDevice.current.batteryLevel
        let pct = level < 0 ? "unknown" : "\(Int(level * 100))%"
        switch UIDevice.current.batteryState {
        case .charging: return String(localized: "\(pct), charging")
        case .full: return String(localized: "\(pct), full")
        default: return pct
        }
    }

    static var lowPower: Bool { ProcessInfo.processInfo.isLowPowerModeEnabled }

    /// nil = not present in this build's signature, true/false = the entitlement's value.
    static func entitlement(_ key: String) -> Bool? {
        let task = SecTaskCreateFromSelf(nil)
        guard let value = SecTaskCopyValueForEntitlement(task, key as CFString, nil) else { return nil }
        return (value.takeRetainedValue() as? NSNumber)?.boolValue
    }

    /// Whether the signature has the entitlement at all, whatever its type (app groups are a list, not a yes/no).
    static func hasEntitlement(_ key: String) -> Bool {
        let task = SecTaskCreateFromSelf(nil)
        guard let value = SecTaskCopyValueForEntitlement(task, key as CFString, nil) else { return false }
        _ = value.takeRetainedValue()
        return true
    }

    static let memoryEntitlements: [(String, String)] = [
        ("com.apple.developer.kernel.increased-memory-limit", String(localized: "Increased memory limit")),
        ("com.apple.developer.kernel.extended-virtual-addressing", String(localized: "Extended virtual addressing")),
        ("com.apple.developer.kernel.increased-debugging-memory-limit", String(localized: "Increased debugging memory limit")),
    ]

    static func bytes(_ n: Int64) -> String {
        let f = ByteCountFormatter()
        f.countStyle = .memory
        f.allowsNonnumericFormatting = false
        return f.string(fromByteCount: n)
    }
}

// MARK: - Health

@MainActor
final class HelixHealth: ObservableObject {
    static let shared = HelixHealth()
    @Published private(set) var checks: [HelixCheck] = []
    @Published private(set) var running = false
    @Published var migrationNote: String?

    var overall: HelixStatus {
        if checks.contains(where: { $0.status == .fail }) { return .fail }
        if checks.contains(where: { $0.status == .warn }) { return .warn }
        return .ok
    }

    /// Short line for the Library banner and Settings row.
    var summary: String {
        let fails = checks.filter { $0.status == .fail }.count
        let warns = checks.filter { $0.status == .warn }.count
        if checks.isEmpty { return String(localized: "Checking…") }
        if fails > 0 { return fails == 1 ? String(localized: "1 thing needs fixing") : String(localized: "\(fails) things need fixing") }
        if warns > 0 { return warns == 1 ? String(localized: "1 thing to look at") : String(localized: "\(warns) things to look at") }
        return String(localized: "All good")
    }

    /// If the certificate went into a private store (the shared group wasn't available when it was imported),
    /// move it to the shared one now that the group works, so the multitask helper can read it.
    @discardableResult
    func migrateCertificateIfNeeded() -> Bool {
        guard LCSharedUtils.appGroupPath() != nil else { return false }
        let group = LCUtils.appGroupUserDefault
        guard group.object(forKey: "LCCertificateData") == nil else { return false }
        let sources: [UserDefaults] = [UserDefaults.standard, UserDefaults(suiteName: "Unknown")].compactMap { $0 }
        for src in sources where src !== group {
            if let data = src.data(forKey: "LCCertificateData"), let password = src.string(forKey: "LCCertificatePassword") {
                group.set(data, forKey: "LCCertificateData")
                group.set(password, forKey: "LCCertificatePassword")
                group.set(src.object(forKey: "LCCertificateUpdateDate") ?? Date(), forKey: "LCCertificateUpdateDate")
                migrationNote = String(localized: "Moved your certificate to the shared location, so you don't need to import it again.")
                return true
            }
        }
        return false
    }

    private var rerunRequested = false

    /// Runs the checks. Asked again while a run is going (say, a certificate arrives mid-check), it runs once more
    /// afterwards, so the result always reflects the latest state.
    func run() async {
        if running { rerunRequested = true; return }
        repeat {
            rerunRequested = false
            await runOnce()
        } while rerunRequested
    }

    private func runOnce() async {
        guard !running else { return }
        running = true
        defer { running = false }
        migrateCertificateIfNeeded()

        var list: [HelixCheck] = []

        // 1. Shared app group
        let groupOK = LCSharedUtils.appGroupPath() != nil
        list.append(HelixCheck(id: "group", title: String(localized: "Shared app group"),
                               status: groupOK ? .ok : .fail,
                               detail: groupOK ? String(localized: "Helix and its multitask helper can share data.")
                                               : String(localized: "Not available. This Helix was installed without its entitlements, so the certificate and multitasking can't work. Install the official Helix IPA with SideStore."),
                               fix: nil))

        // 2. Certificate
        let hasData = LCUtils.certificateData() != nil
        let hasPassword = LCSharedUtils.certificatePassword() != nil
        let certificate = certificateFacts()
        certificateNote = certificate.note
        if !hasData || !hasPassword {
            list.append(HelixCheck(id: "cert", title: HelixHubLink.isAvailable ? String(localized: "Certificate") : String(localized: "SideStore certificate"), status: .fail,
                                   detail: HelixHubLink.isAvailable
                                       ? String(localized: "Not here yet. Games need it to run. Open HelixHub, sign in and refresh Helix once: Helix takes the certificate by itself.")
                                       : String(localized: "Not imported yet. Games need it to run. Tap Import from SideStore: SideStore opens for a moment and sends you back."),
                                   fix: .importCertificate))
        } else if !certificate.signerLoaded {
            list.append(HelixCheck(id: "cert", title: String(localized: "SideStore certificate"), status: .fail,
                                   detail: String(localized: "Imported, but Helix couldn't load its signing component, so it can't use or check the certificate. Reinstall Helix from SideStore (keeping app extensions), then import the certificate again."),
                                   fix: nil))
        } else if !certificate.opens {
            list.append(HelixCheck(id: "cert", title: String(localized: "SideStore certificate"), status: .fail,
                                   detail: String(localized: "Imported, but its password doesn't open it, so Helix can't sign apps with it. Import it again from SideStore. If your SideStore can save its certificate as a file, import that file instead (Settings → More → Import Certificate)."),
                                   fix: .importCertificate))
        } else if certificate.matchesSigning == false {
            let store = LCUtils.store() == .AltStore ? "AltStore" : "SideStore"
            list.append(HelixCheck(id: "cert", title: String(localized: "SideStore certificate"), status: .fail,
                                   detail: certificate.sameTeamAsHelix == false
                                       ? String(localized: "Imported, but it's from a different Apple ID or \(store) than the one that installed Helix, so apps may not open. Import it from the \(store) that refreshes Helix.")
                                       : String(localized: "Out of date. \(store) has made a newer certificate since you imported this one (Apple revokes the old one when that happens). Import it again to get the current one."),
                                   fix: .importCertificate))
        } else if let state = await certificateState() {
            let until = state.expiry.map { DateFormatter.localizedString(from: $0, dateStyle: .medium, timeStyle: .none) }
            let otherSideStore = certificate.sameTeamAsHelix == false
                ? String(localized: " It also isn't from the SideStore that installed Helix: import it from that SideStore instead.") : ""
            if state.status == 1 || (state.expiry.map { $0 < Date() } ?? false) {
                list.append(HelixCheck(id: "cert", title: String(localized: "SideStore certificate"), status: .fail,
                                       detail: (state.expiry.map { $0 < Date() } ?? false)
                                           ? String(localized: "Imported, but it expired on \(until ?? "an earlier date"). Refresh SideStore, then import it again.\(otherSideStore)")
                                           : String(localized: "Imported, but Apple has revoked it. This happens when another SideStore (or a sideloading tool) using the same Apple ID makes a new certificate. Import the current one from SideStore.\(otherSideStore)"),
                                       fix: .importCertificate))
            } else if state.status != 0 {
                list.append(HelixCheck(id: "cert", title: String(localized: "SideStore certificate"), status: .warn,
                                       detail: String(localized: "Imported, but Helix couldn't check it with Apple (\(state.error ?? "no answer")). It may still work. Check your connection and tap Check again.\(otherSideStore)"),
                                       fix: nil))
            } else if certificate.sameTeamAsHelix == false {
                list.append(HelixCheck(id: "cert", title: String(localized: "SideStore certificate"), status: .warn,
                                       detail: String(localized: "Valid\(until.map { " until \($0)" } ?? ""), but it's from a different Apple ID or SideStore than the one that installed Helix. If apps won't open, import the certificate from the SideStore that installed Helix."),
                                       fix: .importCertificate))
            } else if let expiry = state.expiry, expiry.timeIntervalSinceNow < 14 * 86_400 {
                list.append(HelixCheck(id: "cert", title: String(localized: "SideStore certificate"), status: .warn,
                                       detail: String(localized: "Valid until \(until ?? "soon"). Refresh it in SideStore and import it again before then."),
                                       fix: .importCertificate))
            } else {
                list.append(HelixCheck(id: "cert", title: String(localized: "SideStore certificate"), status: .ok,
                                       detail: until.map { String(localized: "Valid until \($0).") } ?? String(localized: "Valid."), fix: nil))
            }
        } else {
            list.append(HelixCheck(id: "cert", title: String(localized: "SideStore certificate"), status: .warn,
                                   detail: String(localized: "Imported, but checking it took too long. Try again."), fix: nil))
        }

        // 3. Multitask helper
        let helper: String? = LCUtils.liveProcessBundleIdentifier()
        list.append(HelixCheck(id: "helper", title: String(localized: "Multitask helper"),
                               status: helper != nil ? .ok : .warn,
                               detail: helper != nil ? String(localized: "Installed. Apps can open in multitask windows.")
                                                     : String(localized: "Missing, so multitask windows won't open. SideStore removes extensions unless you choose to keep them: reinstall Helix and keep app extensions."),
                               fix: nil))

        // 4. JIT provider
        let stik = UIApplication.shared.canOpenURL(URL(string: "stikjit://")!)
        if HelixDebugger.isReady {
            let vpn = (await HelixVPN.isReachable()).helixRecordVPN()
            list.append(HelixCheck(id: "jit", title: "JIT", status: .ok,
                                   detail: HelixWireGuard.named(String(localized: "Built-in. Helix enables JIT itself while LocalDevVPN is connected. ")
                                       + (vpn ? String(localized: "LocalDevVPN is connected right now.") : String(localized: "LocalDevVPN is off right now; turn it on before playing games that use JIT."))),
                                   fix: vpn ? nil : .openLocalDevVPN))
        } else if !stik {
            list.append(HelixCheck(id: "jit", title: "JIT", status: .warn,
                                   detail: String(localized: "Not set up. You only need it for apps that use JIT, such as emulators. Import a pairing file or pair this device in Settings → JIT."),
                                   fix: .setUpJIT))
        } else {
        list.append(HelixCheck(id: "jit", title: String(localized: "StikDebug (for JIT)"),
                               status: stik ? .ok : .warn,
                               detail: stik ? String(localized: "Found. Apps with Launch with JIT use it. Set up built-in JIT in Settings → JIT to do without it.")
                                            : String(localized: "Not found. You only need it for apps that use JIT, such as emulators."),
                               fix: stik ? nil : .getStikDebug))
        }

        // 5. Signing expiry
        if let days = HelixSigning.daysLeft, let expiry = HelixSigning.expiry {
            let date = DateFormatter.localizedString(from: expiry, dateStyle: .medium, timeStyle: .short)
            if days <= 0 {
                list.append(HelixCheck(id: "sign", title: String(localized: "Helix signing"), status: .fail,
                                       detail: String(localized: "Expired on \(date). Open SideStore (with its VPN on) and refresh Helix."), fix: .openSideStore))
            } else if days <= 2 {
                list.append(HelixCheck(id: "sign", title: String(localized: "Helix signing"), status: .warn,
                                       detail: days == 1 ? String(localized: "Expires within a day (\(date)). Refreshing needs SideStore to be reachable: turn on its VPN or use the same Wi-Fi as your computer.") : String(localized: "Expires in \(days) days (\(date)). Refreshing needs SideStore to be reachable: turn on its VPN or use the same Wi-Fi as your computer."), fix: .openSideStore))
            } else {
                list.append(HelixCheck(id: "sign", title: String(localized: "Helix signing"), status: .ok,
                                       detail: String(localized: "Expires in \(days) days (\(date)), \(HelixSigning.expirySource)."), fix: nil))
            }
            Task { await HelixSigning.rescheduleIfMoved() }
        }

        checks = list
        await HelixSigning.scheduleReminders()
    }

    /// What the report says about the certificate, without any identifiers.
    private var certificateNote = ""

    /// Whether the imported certificate opens with its password, and whether it's from the same team (Apple ID) that
    /// signed Helix itself.
    /// `signerLoaded`: whether SideStore's signing code (ZSign, bundled in Helix) loaded. When it didn't, the
    /// certificate can't be read at all, which is not the same as a wrong password.
    private func certificateFacts() -> (opens: Bool, signerLoaded: Bool, sameTeamAsHelix: Bool?, matchesSigning: Bool?, note: String) {
        guard let data = LCUtils.certificateData() else { return (false, true, nil, nil, "none imported") }
        let password = LCSharedUtils.certificatePassword() ?? ""
        let certTeam = LCUtils.getCertTeamId(withKeyData: data, password: password)
        let signerLoaded = NSClassFromString("ZSigner") != nil
        let ownTeam = LCSharedUtils.teamIdentifier()
        let same: Bool? = (certTeam == nil || ownTeam == nil) ? nil : (certTeam == ownTeam)
        let (matches, unknownBecause) = HelixCertificateMatch.check(p12: data, password: password)
        let note = [
            String(localized: "\(data.count) bytes"),
            password.isEmpty ? "empty password" : "password set",
            !signerLoaded ? "signing code did NOT load" : certTeam == nil ? "password does NOT open it" : "opens with its password",
            same == nil ? "team match unknown" : (same! ? "same team as Helix" : "DIFFERENT team from Helix"),
            matches == nil ? "signing match unknown (\(unknownBecause ?? "no reason given"))" : (matches! ? "same certificate Helix is signed with" : "NOT the certificate Helix is signed with"),
        ].joined(separator: " · ")
        return (certTeam != nil, signerLoaded, same, matches, note)
    }

    /// status 0: valid, 1: revoked by Apple, anything else: the check itself failed (`error` says why).
    private func certificateState() async -> (status: Int, expiry: Date?, error: String?)? {
        await withCheckedContinuation { (c: CheckedContinuation<(status: Int, expiry: Date?, error: String?)?, Never>) in
            var done = false
            func finish(_ v: (status: Int, expiry: Date?, error: String?)?) {
                if !done { done = true; c.resume(returning: v) }
            }
            LCUtils.validateCertificate { status, date, _, error in
                DispatchQueue.main.async {
                    if let error { finish((2, date, error.loc)) } else { finish((Int(status), date, nil)) }
                }
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 6) { finish(nil) }
        }
    }

    /// Checked right before a launch, so a known problem is explained instead of failing inside the app.
    func preflight(_ app: HelixGame, multitask: Bool) -> HelixIssue? {
#if targetEnvironment(simulator)
        return nil
#else
        let trollStore = access("\(Bundle.main.bundlePath)/../_TrollStore", 0) == 0
        if #available(iOS 26.0, *), !trollStore, LCSharedUtils.certificatePassword() == nil {
            return HelixExplain.issue(for: "JITLess mode is required")
        }
        if multitask {
            let helper: String? = LCUtils.liveProcessBundleIdentifier()
            if helper == nil { return HelixExplain.issue(for: "LiveProcess extension not found") }
        }
        return nil
#endif
    }

    // MARK: Diagnostics

    /// Diagnostics plus the full launch log, as a file to attach to a GitHub issue.
    func reportFile() async -> URL? {
        var text = await diagnostics()
        text += String(localized: "\n\nLaunch log (last 30)\n")
        for e in HelixLaunchLog.shared.entries.prefix(30) {
            let when = DateFormatter.localizedString(from: e.date, dateStyle: .short, timeStyle: .medium)
            text += "\(when) · \(e.appName) · \(e.mode)\(e.jit ? " · JIT" : "") · \(e.ok ? "started" : "FAILED")\(e.message.map { "\n    " + $0 } ?? "")\n"
        }
        if let team = LCSharedUtils.teamIdentifier(), !team.isEmpty { text = text.replacingOccurrences(of: team, with: "<team>") }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("Helix-report.txt")
        do { try text.write(to: url, atomically: true, encoding: .utf8) } catch { return nil }
        return url
    }

    /// A report safe to paste into an issue: no UDID, no team ID, no Apple ID.
    func diagnostics() async -> String {
        if checks.isEmpty { await run() }
        let info = Bundle.main.infoDictionary ?? [:]
        let version = info["CFBundleShortVersionString"] as? String ?? "?"
        let build = info["CFBundleVersion"] as? String ?? "?"
        let source = info["LCVersionInfo"] as? String ?? ""
        var lines: [String] = []
        lines.append(String(localized: "Helix \(version) (\(build)) \(source)"))
        lines.append("iOS \(UIDevice.current.systemVersion) · \(HelixDevice.model) · \(HelixDevice.bytes(HelixDevice.ramBytes)) RAM")
        if let ms = HelixStartup.lastMs { lines.append(String(localized: "Startup to Library: \(ms) ms")) }
        lines.append(String(localized: "Memory available to Helix now: \(HelixDevice.bytes(HelixDevice.availableBytes)) · thermal: \(HelixDevice.thermal) · low power: \(HelixDevice.lowPower ? "on" : "off")"))
        lines.append("")
        lines.append(String(localized: "Setup"))
        for c in checks {
            let mark = c.status == .ok ? "OK  " : (c.status == .warn ? "WARN" : "FAIL")
            lines.append("  [\(mark)] \(c.title): \(c.detail)")
        }
        lines.append("")
        lines.append(String(localized: "Certificate: \(certificateNote.isEmpty ? "not checked" : certificateNote)"))
        // Test build: whether the file picker's app ID matched the signed one (the Recents tab needs them to match).
        lines.append("File picker identity: \(UserDefaults.standard.string(forKey: "helix.pickerIdentity") ?? "not checked")")
        lines.append("")
        lines.append(String(localized: "Entitlements"))
        let keys = ["com.apple.security.application-groups", "get-task-allow"] + HelixDevice.memoryEntitlements.map(\.0)
        for key in keys {
            lines.append("  \(key.replacingOccurrences(of: "com.apple.developer.", with: "").replacingOccurrences(of: "com.apple.security.", with: "")): \(HelixDevice.hasEntitlement(key) ? "present" : "not present")")
        }
        lines.append("")
        lines.append(String(localized: "Recent launches"))
        for e in HelixLaunchLog.shared.entries.prefix(8) {
            let when = DateFormatter.localizedString(from: e.date, dateStyle: .short, timeStyle: .short)
            lines.append("  \(when) · \(e.appName) · \(e.mode)\(e.jit ? " · JIT" : "") · \(e.ok ? "started" : "FAILED")\(e.message.map { ": " + $0 } ?? "")")
        }
        var text = lines.joined(separator: "\n")
        // Take identifiers out: the team ID appears in bundle IDs after SideStore signs the app.
        if let team = LCSharedUtils.teamIdentifier(), !team.isEmpty { text = text.replacingOccurrences(of: team, with: "<team>") }
        return text
    }
}
