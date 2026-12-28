//
//  HelixHubAnisette.swift
//  HelixHub
//
//  Gets anisette data without the user having to pick servers, sync headers or reset anything:
//  - stays on the source that last worked (no rotation mid-sign-in);
//  - before using a server for the first time it takes that server's client info and user agent, with the OS
//    spelling fixed (what "Remote Server Sync, save as overrides" did by hand);
//  - the provisioning data (adi.pb) belongs to the source that made it, so moving to another source starts it
//    afresh rather than mixing one server's provisioning with another's headers;
//  - when Apple refuses the provisioning, it clears adi.pb once and tries again (what "Reset adi.pb" did);
//  - when servers fail it falls back to on-device anisette, and the other way round, and remembers which worked.
//
//  AnisetteProvider.fetch hands over to this (one hook, see HELIXHUB.md).
//

import Foundation
import SideSign

enum HelixHubAnisette {
    /// Servers to start from when nothing has worked yet, best first. Other servers from the list follow.
    static let preferredServers = ["https://new.ani.sidestore.io", "https://ani.sidestore.io", "https://ani.iloader.app", "https://mac-ani.jkcoxson.com"]
    /// How many servers one fetch tries before giving up, so a sign-in never sits for minutes.
    static let maxServersPerFetch = 5
    static let onDeviceSource = "device"

    private enum Keys {
        static let headersFrom = "helixhub.anisette.headersFrom"
        static let blobSource = "helixhub.anisette.blobSource"
        static let lastWorked = "helixhub.anisette.lastWorked"
        static let trustedIdentity = "helixhub.anisette.trustedIdentity"
        static let freshIdentityTimes = "helixhub.anisette.freshIdentityTimes"
    }

    // MARK: - Fetch

    static func fetch(handler: AnisetteServerHandler?) async throws -> ALTAnisetteData {
        HelixHubClientInfo.migrateIfNeeded()
        await HelixHubClientInfo.refreshIfNeeded()
        let onDeviceFirst = UserDefaults.standard.useOnDeviceAnisette

        var data: ALTAnisetteData
        do {
            data = onDeviceFirst ? try await fetchOnDevice() : try await fetchRemote()
        } catch let firstError {
            guard HelixHubFailure.classify(firstError) != .network else { throw firstError }
            HelixHubLog.note("\(onDeviceFirst ? "On-device anisette" : "Anisette servers") failed (\(short(firstError))), trying \(onDeviceFirst ? "servers" : "on-device anisette")")
            do {
                data = onDeviceFirst ? try await fetchRemote() : try await fetchOnDevice()
            } catch {
                throw firstError
            }
        }
        data.clientInfo = HelixHubClientInfo.sanitize(data.clientInfo)
        data.userAgent = HelixHubClientInfo.currentMacUserAgent
        return data
    }

    /// Called when Apple turned the sign-in away even with fresh provisioning: moves to another source (the next
    /// server, or between servers and on-device anisette) and fetches from there.
    static func fetchFromAnotherSource(after error: Error) async throws -> ALTAnisetteData {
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
            do {
                return try await fetch(from: server)
            } catch {
                lastError = error
                if HelixHubFailure.classify(error) == .network, !(await AnisetteServersManager.shared.isPublicInternetAvailable()) {
                    throw error
                }
                HelixHubLog.note("Anisette server \(server.host ?? server.absoluteString) failed: \(short(error))")
            }
        }
        throw lastError
    }

    private static func fetch(from server: URL) async throws -> ALTAnisetteData {
        let defaults = UserDefaults.standard
        if defaults.string(forKey: Keys.headersFrom) != server.absoluteString {
            await adoptHeaders(from: server)
        }
        claimProvisioning(for: server.absoluteString)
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
        defaults.customAnisetteClientInfo = HelixHubClientInfo.sanitize(HelixHubClientInfo.currentMac)
        defaults.customAnisetteUserAgent = HelixHubClientInfo.currentMacUserAgent
        defaults.set(server.absoluteString, forKey: Keys.headersFrom)
        SideSign.AnisetteDataManager.shared.clearCache()
        HelixHubLog.note("Using a current Mac's client info with \(server.host ?? "server")")
    }

    // MARK: - Provisioning (adi.pb)

    /// Provisioning made by one source isn't reused by another: start it afresh when the source changes.
    private static func claimProvisioning(for source: String) {
        let defaults = UserDefaults.standard
        let owner = defaults.string(forKey: Keys.blobSource)
        guard owner != source else { return }
        // An identity Apple accepted is kept when moving between servers: starting afresh would be a new Mac to
        // Apple. If the new source can't use it, the provisioning error resets it there (shouldResetProvisioning).
        if identityIsTrusted, owner != nil, owner != onDeviceSource, source != onDeviceSource {
            defaults.set(source, forKey: Keys.blobSource)
            HelixHubLog.note("Keeping the accepted sign-in identity with \(URL(string: source)?.host ?? source)")
            return
        }
        if owner != nil, AnisetteConfigManager.shared.anisetteAdiBlob != nil {
            AnisetteConfigManager.shared.anisetteAdiBlob = nil
            SideSign.AnisetteDataManager.shared.clearCache()
            HelixHubLog.note("Started provisioning afresh for \(source == onDeviceSource ? "on-device anisette" : URL(string: source)?.host ?? source)")
        }
        defaults.set(source, forKey: Keys.blobSource)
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

    /// A new sign-in identity: a new device identifier and no provisioning, so the next fetch provisions a fresh
    /// one. Used when Apple refuses the current identity (-29004); remote servers and on-device anisette share it.
    static func newIdentity(reason: String, counted: Bool = false) {
        if counted { recordFreshIdentity() }
        UserDefaults.standard.removeObject(forKey: Keys.trustedIdentity)
        AnisetteConfigManager.shared.anisetteIdentifier = UUID().uuidString
        AnisetteConfigManager.shared.anisetteAdiBlob = nil
        SideSign.AnisetteDataManager.shared.clearCache()
        HelixHubLog.note("New sign-in identity after: \(reason)")
    }

    static func short(_ error: Error) -> String {
        let text = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        let firstLine = text.split(separator: "\n").first.map(String.init) ?? text
        return String(firstLine.prefix(140))
    }
}
