//
//  HelixHubAnisette.swift
//  HelixHub
//
//  Gets anisette data without the user having to pick servers, sync headers or reset anything:
//  - stays on the source that last worked (no rotation mid-sign-in);
//  - before using a server for the first time it takes that server's client info and user agent, with the OS
//    spelling fixed (what "Remote Server Sync, save as overrides" did by hand);
//  - every server gets the same current-Mac headers, so the provisioning data (adi.pb) is kept when moving between
//    servers; servers and on-device anisette describe different Macs, so each keeps its own, and the one being
//    left is put aside rather than thrown away;
//  - when Apple refuses the provisioning, it clears adi.pb once and tries again (what "Reset adi.pb" did);
//  - when servers fail it falls back to on-device anisette, and the other way round, and remembers which worked;
//  - Apple takes one provisioning request per identifier: another one soon after (a server failing halfway, a
//    retry, "Start afresh") gets 503, for an hour or more. So before Apple is asked to provision an identifier,
//    HelixHub checks the server can see it through; when a server fails halfway anyway, or Apple answers 503, it
//    moves to a new identifier, whose first request gets through. If Apple turns that one away too, Apple is busy
//    for everyone, and HelixHub waits a few minutes before asking again;
//  - the identity stays on this device (HelixHubDeviceKeychain), not shared with others through iCloud.
//
//  AnisetteProvider.fetch hands over to this (one hook, see HELIXHUB.md).
//

import Foundation
import SideSign

enum HelixHubAnisette {
    /// Servers to start from when nothing has worked yet, best first. Other servers from the list follow.
    /// iloader's first: on 29 December 2026 both sidestore.io servers kept failing halfway through provisioning.
    static let preferredServers = ["https://ani.iloader.app", "https://new.ani.sidestore.io", "https://ani.sidestore.io", "https://mac-ani.jkcoxson.com"]
    /// How long the check before provisioning waits for a server's provisioning session to answer.
    private static let serverCheckTimeout: UInt64 = 8_000_000_000
    /// How many servers one fetch tries before giving up, so a sign-in never sits for minutes.
    static let maxServersPerFetch = 5
    static let onDeviceSource = "device"

    private enum Keys {
        static let headersFrom = "helixhub.anisette.headersFrom"
        static let blobSource = "helixhub.anisette.blobSource"
        static let lastWorked = "helixhub.anisette.lastWorked"
        static let trustedIdentity = "helixhub.anisette.trustedIdentity"
        static let freshIdentityTimes = "helixhub.anisette.freshIdentityTimes"
        static let serverBlob = "helixhub.anisette.serverBlob"
        static let deviceBlob = "helixhub.anisette.deviceBlob"
        static let appleBusyUntil = "helixhub.anisette.appleBusyUntil"
        static let serialIdentity = "helixhub.anisette.serialIdentity"
    }

    // MARK: - Apple busy

    /// Apple's provisioning service (gsa.apple.com lookup, start or finish provisioning) answered 5xx. Kept as its
    /// own error domain so it is still recognised after SideStore wraps it for an operation.
    struct AppleBusy: LocalizedError, CustomNSError {
        static let errorDomain = "HelixHub.AppleBusy"
        var errorCode: Int { 503 }
        var errorDescription: String? {
            String(localized: "Apple's sign-in service is busy. Try again in a few minutes.")
        }
        var errorUserInfo: [String: Any] { [NSLocalizedDescriptionKey: errorDescription ?? ""] }
    }

    /// How long HelixHub leaves Apple's provisioning service alone after it answered 5xx.
    static let appleBusyPause: TimeInterval = 3 * 60

    /// Seconds left before HelixHub asks Apple for provisioning again, or nil if it may ask now.
    static var appleBusyWait: TimeInterval? {
        guard let until = UserDefaults.standard.object(forKey: Keys.appleBusyUntil) as? Date else { return nil }
        let left = until.timeIntervalSinceNow
        return left > 0 ? left : nil
    }

    private static func noteAppleBusy(_ error: Error, pause: TimeInterval = appleBusyPause) -> AppleBusy {
        if appleBusyWait == nil {
            UserDefaults.standard.set(Date().addingTimeInterval(pause), forKey: Keys.appleBusyUntil)
            HelixHubLog.note("Apple's provisioning service is busy (\(short(error))): every helper goes through it, so HelixHub stops and waits \(Int((pause / 60).rounded(.up))) min")
        }
        return AppleBusy()
    }

    /// True while Apple asked to be left alone and this device has no provisioning, so a fetch would have to ask
    /// Apple for some.
    private static var mustWaitForApple: Bool {
        appleBusyWait != nil && AnisetteConfigManager.shared.anisetteAdiBlob == nil
    }

    // MARK: - Fetch

    static func fetch(handler: AnisetteServerHandler?) async throws -> ALTAnisetteData {
        try await fetch(mayChangeIdentity: true)
    }

    private static func fetch(mayChangeIdentity: Bool) async throws -> ALTAnisetteData {
        HelixHubClientInfo.migrateIfNeeded()
        matchSerialNumberToIdentity()
        await HelixHubClientInfo.refreshIfNeeded()
        if mustWaitForApple {
            HelixHubLog.note("Not asking Apple for provisioning yet: it was busy a moment ago")
            throw AppleBusy()
        }

        var data: ALTAnisetteData
        do {
            data = try await fetchFromSources(onDeviceFirst: UserDefaults.standard.useOnDeviceAnisette)
        } catch let error where HelixHubFailure.classify(error) == .appleBusy {
            // Apple turns away another provisioning request for an identifier it was asked about recently; a new
            // identifier's first request gets through unless Apple is busy for everyone. Once per fetch.
            guard mayChangeIdentity else {
                HelixHubLog.note("Apple turned away a new identity's first request too, so it's busy for everyone")
                throw noteAppleBusy(error)
            }
            if let wait = freshIdentityWait {
                HelixHubLog.note("Apple won't provision this identity again, and HelixHub has made enough new ones this hour")
                throw noteAppleBusy(error, pause: wait)
            }
            newIdentity(reason: "Apple won't provision this identity again (\(short(error)))", counted: true)
            return try await fetch(mayChangeIdentity: false)
        }
        data.clientInfo = HelixHubClientInfo.sanitize(data.clientInfo)
        data.userAgent = HelixHubClientInfo.currentMacUserAgent
        return data
    }

    /// The source in use, then the other kind (servers or on-device anisette). Apple being busy is passed straight
    /// on: the other kind would ask Apple the same thing.
    private static func fetchFromSources(onDeviceFirst: Bool) async throws -> ALTAnisetteData {
        do {
            return onDeviceFirst ? try await fetchOnDevice() : try await fetchRemote()
        } catch let firstError {
            let kind = HelixHubFailure.classify(firstError)
            guard kind != .appleBusy, kind != .network else { throw firstError }
            HelixHubLog.note("\(onDeviceFirst ? "On-device anisette" : "Anisette servers") failed (\(short(firstError))), trying \(onDeviceFirst ? "servers" : "on-device anisette")")
            do {
                return onDeviceFirst ? try await fetchRemote() : try await fetchOnDevice()
            } catch let error where HelixHubFailure.classify(error) == .appleBusy {
                throw error
            } catch {
                throw firstError
            }
        }
    }

    /// Called when Apple turned the sign-in away even with fresh provisioning: moves to another source (the next
    /// server, or between servers and on-device anisette) and fetches from there.
    static func fetchFromAnotherSource(after error: Error) async throws -> ALTAnisetteData {
        // Apple itself was busy: another source would ask Apple the same thing.
        if HelixHubFailure.classify(error) == .appleBusy { throw noteAppleBusy(error) }
        let defaults = UserDefaults.standard
        if defaults.useOnDeviceAnisette {
            HelixHubLog.note("Apple refused on-device anisette (\(short(error))), moving to anisette servers")
            defaults.useOnDeviceAnisette = false
        } else {
            let current = defaults.menuAnisetteURL
            HelixHubLog.note("Apple refused anisette from \(URL(string: current)?.host ?? "the server") (\(short(error))), moving on")
            let others = (try? await orderedServers()).map { $0.filter { $0.absoluteString != current } } ?? []
            if let next = others.first {
                defaults.menuAnisetteURL = next.absoluteString
            } else {
                defaults.useOnDeviceAnisette = true
            }
        }
        return try await fetch(handler: nil)
    }

    /// The anisette source in use, in plain words for HelixHub's settings.
    static var currentSourceName: String {
        if UserDefaults.standard.useOnDeviceAnisette { return String(localized: "This device") }
        let url = UserDefaults.standard.menuAnisetteURL
        return URL(string: url)?.host ?? String(localized: "Automatic")
    }

    /// When the current source last gave anisette data that Apple accepted.
    static var lastWorked: Date? { UserDefaults.standard.object(forKey: Keys.lastWorked) as? Date }

    static func noteSignInWorked() {
        let defaults = UserDefaults.standard
        defaults.set(Date(), forKey: Keys.lastWorked)
        if let identifier = AnisetteConfigManager.shared.anisetteIdentifier, !identifier.isEmpty,
           defaults.string(forKey: Keys.trustedIdentity) != identifier {
            defaults.set(identifier, forKey: Keys.trustedIdentity)
            HelixHubLog.note("Apple accepted this sign-in identity, keeping it")
        }
    }

    // MARK: - Identity trust and pacing

    /// True when Apple has accepted the current identity before. HelixHub never throws such an identity away on
    /// its own: a fresh one is a "new Mac" to Apple, which is exactly what Apple is refusing (-29004).
    static var identityIsTrusted: Bool {
        guard let identifier = AnisetteConfigManager.shared.anisetteIdentifier, !identifier.isEmpty else { return false }
        return UserDefaults.standard.string(forKey: Keys.trustedIdentity) == identifier
    }

    /// At most this many fresh identities in `freshIdentityWindow`. Making many in a row seems to make Apple
    /// refuse them all (18 in four minutes on one iPad, 28 December 2026), so HelixHub pauses instead.
    static let maxFreshIdentitiesPerWindow = 4
    static let freshIdentityWindow: TimeInterval = 60 * 60

    private static var recentFreshIdentities: [Date] {
        let times = UserDefaults.standard.array(forKey: Keys.freshIdentityTimes) as? [Date] ?? []
        return times.filter { Date().timeIntervalSince($0) < freshIdentityWindow }
    }

    /// How long until another fresh identity may be made, or nil if one may be made now.
    static var freshIdentityWait: TimeInterval? {
        let recent = recentFreshIdentities
        guard recent.count >= maxFreshIdentitiesPerWindow, let oldest = recent.min() else { return nil }
        return max(60, freshIdentityWindow - Date().timeIntervalSince(oldest))
    }

    private static func recordFreshIdentity() {
        UserDefaults.standard.set(recentFreshIdentities + [Date()], forKey: Keys.freshIdentityTimes)
    }

    /// Back to a clean start: automatic server choice, fresh provisioning, no header overrides.
    static func resetAll() {
        let defaults = UserDefaults.standard
        defaults.useOnDeviceAnisette = false
        defaults.menuAnisetteURL = preferredServers[0]
        defaults.customAnisetteClientInfo = nil
        defaults.customAnisetteUserAgent = nil
        defaults.removeObject(forKey: Keys.headersFrom)
        defaults.removeObject(forKey: Keys.trustedIdentity)
        defaults.removeObject(forKey: Keys.appleBusyUntil)
        forgetSavedProvisioning()
        resetProvisioning(reason: "reset from HelixHub settings")
        Task { await HelixHubClientInfo.refreshIfNeeded(force: true) }
    }

    // MARK: - On-device

    private static func fetchOnDevice() async throws -> ALTAnisetteData {
        let defaults = UserDefaults.standard
        if defaults.string(forKey: Keys.headersFrom) != nil {
            // Server headers don't belong on on-device anisette: go back to the built-in ones.
            defaults.customAnisetteClientInfo = nil
            defaults.customAnisetteUserAgent = nil
            defaults.removeObject(forKey: Keys.headersFrom)
        }
        claimProvisioning(for: onDeviceSource)
        let data: ALTAnisetteData
        do {
            data = try await OnDeviceAnisetteManager.shared.fetchAnisetteData()
        } catch let error where shouldResetProvisioning(after: error) {
            resetProvisioning(reason: "on-device anisette: \(short(error))")
            data = try await OnDeviceAnisetteManager.shared.fetchAnisetteData()
        }
        if !defaults.useOnDeviceAnisette {
            defaults.useOnDeviceAnisette = true
            HelixHubLog.note("Now using on-device anisette")
        }
        return data
    }

    // MARK: - Servers

    private static func fetchRemote() async throws -> ALTAnisetteData {
        let servers = try await orderedServers()
        var lastError: Error = SideSign.AnisetteError.noServersConfigured
        for server in servers.prefix(maxServersPerFetch) {
            let name = server.host ?? server.absoluteString
            await prepare(for: server)
            let provisioning = AnisetteConfigManager.shared.anisetteAdiBlob == nil
            do {
                if provisioning { try await checkServerCanProvision(server) }
                return try await fetch(from: server)
            } catch let error as ServerNotReady {
                lastError = error
                HelixHubLog.note("Anisette server \(name) can't set up a new identity right now (\(error.reason)): skipped before asking Apple")
            } catch {
                lastError = error
                if HelixHubFailure.classify(error) == .network, !(await AnisetteServersManager.shared.isPublicInternetAvailable()) {
                    throw error
                }
                HelixHubLog.note("Anisette server \(name) failed: \(short(error))")
                // The device asked Apple itself and Apple was busy: the next server would ask Apple again.
                if HelixHubFailure.classify(error) == .appleBusy { throw error }
                // Apple was asked to provision this identifier and the server didn't see it through: Apple won't
                // take another request for it soon, so the next server starts with a new one.
                if provisioning, AnisetteConfigManager.shared.anisetteAdiBlob == nil {
                    guard freshIdentityWait == nil else { throw error }
                    newIdentity(reason: "\(name) failed partway through setting up this identity", counted: true)
                }
            }
        }
        throw lastError
    }

    /// Headers and provisioning for this server, before anything is asked.
    private static func prepare(for server: URL) async {
        if UserDefaults.standard.string(forKey: Keys.headersFrom) != server.absoluteString {
            await adoptHeaders(from: server)
        }
        claimProvisioning(for: server.absoluteString)
    }

    private static func fetch(from server: URL) async throws -> ALTAnisetteData {
        let defaults = UserDefaults.standard
        let data: ALTAnisetteData
        do {
            data = try await fetchOnce(from: server)
        } catch let error where shouldResetProvisioning(after: error) {
            resetProvisioning(reason: "\(server.host ?? "server"): \(short(error))")
            data = try await fetchOnce(from: server)
        }
        if defaults.useOnDeviceAnisette || defaults.menuAnisetteURL != server.absoluteString {
            HelixHubLog.note("Using anisette server \(server.host ?? server.absoluteString)")
        }
        defaults.useOnDeviceAnisette = false
        defaults.menuAnisetteURL = server.absoluteString
        return data
    }

    private static func fetchOnce(from server: URL) async throws -> ALTAnisetteData {
        let config = AnisetteConfigManager.shared
        let blob = config.anisetteAdiBlob.flatMap { Data(base64Encoded: $0, options: .ignoreUnknownCharacters) }
        let identifier = await config.resolveDeviceIdentifier()
        let headers = await config.makeRequestHeaders()
        let (data, newBlob) = try await SideSign.AnisetteDataManager.shared.fetchAnisetteData(
            mode: .remote(server: server),
            identifier: identifier,
            existingAdiBlob: blob,
            headers: headers,
            onError: { _ in false }
        )
        if let newBlob { config.anisetteAdiBlob = newBlob.base64EncodedString() }
        return data
    }

    /// The servers to try: the one that last worked first, then HelixHub's preferred ones, then the rest.
    private static func orderedServers() async throws -> [URL] {
        var list = await AnisetteServersManager.shared.getActiveServerURLs()
        if list.isEmpty {
            list = (try? await AnisetteServersManager.shared.syncWithRemote(forceRemote: true))?
                .filter { !$0.isHidden }.map(\.address) ?? []
        }
        if list.isEmpty { list = preferredServers }
        var ordered: [String] = []
        let last = UserDefaults.standard.menuAnisetteURL
        if !last.isEmpty { ordered.append(last) }
        // iloader's server isn't on SideStore's list, so it's always added as a fallback.
        ordered += preferredServers.filter { list.contains($0) || $0 == "https://ani.iloader.app" }
        ordered += list
        var seen = Set<String>()
        let urls = ordered.filter { seen.insert($0).inserted }.compactMap(URL.init(string:))
        guard !urls.isEmpty else { throw SideSign.AnisetteError.noServersConfigured }
        return urls
    }

    /// The headers to send with this server: always the current Mac's (see HelixHubClientInfo.currentMac), since
    /// Apple now refuses the older Macs servers describe. This replaces SideStore's "Remote Server Sync, save as
    /// overrides", done for the user.
    static func adoptHeaders(from server: URL) async {
        let defaults = UserDefaults.standard
        let clientInfo = HelixHubClientInfo.sanitize(HelixHubClientInfo.currentMac)
        let changed = defaults.customAnisetteClientInfo != clientInfo
            || defaults.customAnisetteUserAgent != HelixHubClientInfo.currentMacUserAgent
        defaults.customAnisetteClientInfo = clientInfo
        defaults.customAnisetteUserAgent = HelixHubClientInfo.currentMacUserAgent
        defaults.set(server.absoluteString, forKey: Keys.headersFrom)
        SideSign.AnisetteDataManager.shared.clearCache()
        if changed { HelixHubLog.note("Using a current Mac's client info with \(server.host ?? "server")") }
    }

    // MARK: - Serial number

    /// True when the current identity was made with HelixHub's serial number.
    static var identityHasSerialNumber: Bool {
        guard let identifier = AnisetteConfigManager.shared.anisetteIdentifier, !identifier.isEmpty else { return false }
        return UserDefaults.standard.string(forKey: Keys.serialIdentity) == identifier
    }

    /// Identities are made with a serial number (see HelixHubClientInfo.serialNumber) and keep it. An identity Apple
    /// accepted without one keeps going without one: its provisioning was made that way, and it works. Any other
    /// identity without one (none yet, or not accepted) is replaced once by one with a serial number, since Apple
    /// refuses most of those and never takes one it has refused.
    private static func matchSerialNumberToIdentity() {
        let defaults = UserDefaults.standard
        if !identityHasSerialNumber {
            if identityIsTrusted {
                if defaults.customAnisetteSerialNumber != nil { defaults.customAnisetteSerialNumber = nil }
                return
            }
            newIdentity(reason: "giving the sign-in identity a Mac serial number, which Apple now wants (-29004)")
        }
        if defaults.customAnisetteSerialNumber != HelixHubClientInfo.serialNumber {
            defaults.customAnisetteSerialNumber = HelixHubClientInfo.serialNumber
            SideSign.AnisetteDataManager.shared.clearCache()
        }
    }

    // MARK: - Before provisioning

    /// The server can't see a new identifier through right now. Found before Apple was asked anything.
    struct ServerNotReady: LocalizedError {
        let reason: String
        var errorDescription: String? { String(localized: "The sign-in server can't set up this device right now: \(reason)") }
    }

    /// Before Apple is asked to provision an identifier, checks the server's provisioning session answers. Apple takes
    /// one provisioning request per identifier, so a server failing halfway costs the identifier (29 December 2026:
    /// the sidestore.io servers failed with "bad response" and 502 after Apple had been asked). Asks Apple nothing.
    private static func checkServerCanProvision(_ server: URL) async throws {
        let base = server.absoluteString.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard var components = URLComponents(string: "\(base)/v3/provisioning_session") else {
            throw ServerNotReady(reason: "no provisioning address")
        }
        components.scheme = components.scheme == "http" ? "ws" : "wss"
        guard let url = components.url else { throw ServerNotReady(reason: "no provisioning address") }

        let session = URLSession(configuration: .ephemeral)
        let socket = session.webSocketTask(with: url)
        socket.resume()
        let answered = await withTaskGroup(of: Bool.self) { group -> Bool in
            group.addTask {
                let data: Data?
                switch try? await socket.receive() {
                case .string(let text)?: data = Data(text.utf8)
                case .data(let bytes)?: data = bytes
                default: data = nil
                }
                guard let data, let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return false }
                return json["result"] as? String == "GiveIdentifier"
            }
            group.addTask {
                try? await Task.sleep(nanoseconds: serverCheckTimeout)
                return false
            }
            let first = await group.next() ?? false
            socket.cancel(with: .normalClosure, reason: nil)
            group.cancelAll()
            return first
        }
        session.invalidateAndCancel()
        if !answered { throw ServerNotReady(reason: "its provisioning session didn't answer") }
    }

    // MARK: - This device's identities

    /// True when `identifier` is this device's own: Apple accepted it here, or HelixHub made it here.
    static func isOwnIdentity(_ identifier: String) -> Bool {
        let defaults = UserDefaults.standard
        return defaults.string(forKey: Keys.trustedIdentity) == identifier || defaults.string(forKey: Keys.serialIdentity) == identifier
    }

    /// The identity Apple accepted on this device, if any.
    static var ownTrustedIdentity: String? {
        UserDefaults.standard.string(forKey: Keys.trustedIdentity).flatMap { $0.isEmpty ? nil : $0 }
    }

    // MARK: - Provisioning (adi.pb)

    /// Every server gets the same current-Mac headers, so provisioning made with one server's help is kept when
    /// moving to another: a server being down used to throw away a working sign-in and send the device to Apple for
    /// fresh provisioning (29 December 2026). If Apple refuses it there, shouldResetProvisioning starts it afresh.
    /// Servers and on-device anisette describe different Macs, so each keeps its own provisioning; the one being
    /// left is put aside and comes back when HelixHub returns to it.
    private static func claimProvisioning(for source: String) {
        let defaults = UserDefaults.standard
        let owner = defaults.string(forKey: Keys.blobSource)
        guard owner != source else { return }
        defer { defaults.set(source, forKey: Keys.blobSource) }
        guard let owner else { return }
        let leavingDevice = owner == onDeviceSource
        let goingToDevice = source == onDeviceSource
        if !leavingDevice && !goingToDevice { return }

        let config = AnisetteConfigManager.shared
        // Nil when Apple refused it there: then nothing is put aside.
        defaults.set(config.anisetteAdiBlob, forKey: leavingDevice ? Keys.deviceBlob : Keys.serverBlob)
        let saved = defaults.string(forKey: goingToDevice ? Keys.deviceBlob : Keys.serverBlob)
        guard saved != nil || config.anisetteAdiBlob != nil else { return }
        config.anisetteAdiBlob = saved
        SideSign.AnisetteDataManager.shared.clearCache()
        let name = goingToDevice ? "on-device anisette" : URL(string: source)?.host ?? source
        HelixHubLog.note(saved != nil ? "Back to the provisioning \(name) had before" : "Started provisioning afresh for \(name)")
    }

    /// Forgets provisioning put aside for the other kind of source (it belongs to an identity being replaced).
    private static func forgetSavedProvisioning() {
        UserDefaults.standard.removeObject(forKey: Keys.serverBlob)
        UserDefaults.standard.removeObject(forKey: Keys.deviceBlob)
    }

    private static func shouldResetProvisioning(after error: Error) -> Bool {
        HelixHubFailure.classify(error) == .provisioning && AnisetteConfigManager.shared.anisetteAdiBlob != nil
    }

    /// Clears adi.pb so the next fetch provisions afresh, keeping the headers (SideStore's "Reset adi.pb, keep
    /// headers"). Apple may send a "new Mac signed in" notice after this, so HelixHub only does it when Apple has
    /// refused the provisioning or the source changed, never as a routine step.
    static func resetProvisioning(reason: String) {
        AnisetteConfigManager.shared.anisetteAdiBlob = nil
        SideSign.AnisetteDataManager.shared.clearCache()
        HelixHubLog.note("Reset provisioning (adi.pb) after: \(reason)")
    }

    /// A new sign-in identity: a new device identifier with HelixHub's serial number and no provisioning, so the next
    /// fetch provisions a fresh one. Used when Apple refuses the current identity (-29004); remote servers and
    /// on-device anisette share it.
    static func newIdentity(reason: String, counted: Bool = false, identifier: UUID = UUID()) {
        if counted { recordFreshIdentity() }
        UserDefaults.standard.removeObject(forKey: Keys.trustedIdentity)
        forgetSavedProvisioning()
        AnisetteConfigManager.shared.anisetteIdentifier = identifier.uuidString
        AnisetteConfigManager.shared.anisetteAdiBlob = nil
        UserDefaults.standard.set(identifier.uuidString, forKey: Keys.serialIdentity)
        UserDefaults.standard.customAnisetteSerialNumber = HelixHubClientInfo.serialNumber
        SideSign.AnisetteDataManager.shared.clearCache()
        HelixHubLog.note("New sign-in identity after: \(reason)")
    }

    static func short(_ error: Error) -> String {
        let text = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        let firstLine = text.split(separator: "\n").first.map(String.init) ?? text
        return String(firstLine.prefix(140))
    }
}
