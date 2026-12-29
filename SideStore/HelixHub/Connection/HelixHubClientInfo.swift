//
//  HelixHubClientInfo.swift
//  HelixHub
//
//  Apple's sign-in server (gsa.apple.com) turns away some spellings of the Mac's OS name in the X-Mme-Client-Info
//  header. Since 20 November 2026 it answers "<macOS;…>" with HTTP 503 before reading anything else, while
//  "<Mac OS X;…>" gets through (SideStore issue #1745). Some anisette servers and on-device anisette still send
//  "macOS;", which is why people were told to edit the client info by hand.
//
//  HelixHub asks the sign-in server which spelling gets through, with a junk request that carries no account,
//  and rewrites every client info it sends to use that spelling. If Apple blocks another spelling later, the
//  check finds the one that works without an update.
//

import Foundation

enum HelixHubClientInfo {
    /// Since about 26 December 2026 Apple refuses sign-ins (-29004 "environment mismatch") from the older Macs
    /// that anisette servers describe. A current macOS gets through, so HelixHub always presents one and leaves
    /// the server's own description out (the same identity iloader 2.4.7 sends).
    static let currentMac = "<MacBookPro17,1> <Mac OS X;27.2.1;26B131> <com.apple.AuthKit/1 (com.apple.akd/1.0)>"
    static let currentMacUserAgent = "akd/1.0 CFNetwork/3896.200.61 Darwin/27.2.0"
    /// Since about 20 December 2026 Apple refuses most new identities whose anisette carries no Mac serial number
    /// (-29004), and never takes one it has refused; with a serial number of a Mac's shape it takes the first one
    /// (SideInstaller 2.7.3; iloader 2.4.7 sends the same one in the sign-in header, as SideSign here does). New
    /// identities carry it in every anisette request: provisioning, then the headers and the sign-in body.
    static let serialNumber = "C02000000000"
    /// Bumped when the identity above changes, so provisioning made under the old one is started afresh.
    static let identityVersion = 2
    private static let identityVersionKey = "helixhub.clientInfo.identityVersion"

    /// Once per identity change: drop provisioning made while describing another Mac.
    static func migrateIfNeeded() {
        let defaults = UserDefaults.standard
        guard defaults.integer(forKey: identityVersionKey) < identityVersion else { return }
        defaults.customAnisetteClientInfo = currentMac
        defaults.customAnisetteUserAgent = currentMacUserAgent
        HelixHubAnisette.newIdentity(reason: "presenting a current Mac (macOS 27.2.1) to Apple")
        defaults.set(identityVersion, forKey: identityVersionKey)
    }

    /// Spellings Apple's own software has used, in the order HelixHub tries them.
    static let labels = ["Mac OS X", "macOS", "OS X"]

    private static let labelKey = "helixhub.clientInfo.osLabel"
    private static let checkedKey = "helixhub.clientInfo.checkedAt"
    private static let appleDownKey = "helixhub.clientInfo.appleDown"
    private static let recheckAfter: TimeInterval = 6 * 60 * 60

    /// The spelling to send. "Mac OS X" until a check says otherwise.
    static var osLabel: String {
        let saved = UserDefaults.standard.string(forKey: labelKey)
        return saved.flatMap { labels.contains($0) ? $0 : nil } ?? labels[0]
    }

    /// True when the last check found Apple's sign-in server turning every spelling away (an Apple outage).
    static var appleSignInUnavailable: Bool { UserDefaults.standard.bool(forKey: appleDownKey) }

    /// "<Mac15,7> <macOS;27.0;26A5378j> <…>" becomes "<Mac15,7> <Mac OS X;27.0;26A5378j> <…>".
    static func sanitize(_ clientInfo: String) -> String {
        rewrite(currentMac, to: osLabel)
    }

    static func rewrite(_ clientInfo: String, to label: String) -> String {
        var result = clientInfo
        // "<OS X;" can't match inside "<Mac OS X;", because the "<" has to come straight before it.
        for other in labels where other != label {
            result = result.replacingOccurrences(of: "<\(other);", with: "<\(label);")
        }
        return result
    }

    /// Checks which spelling gets past the block, at most every 6 hours unless forced (after a 503).
    static func refreshIfNeeded(force: Bool = false) async {
        let defaults = UserDefaults.standard
        if !force, let checked = defaults.object(forKey: checkedKey) as? Date,
           Date().timeIntervalSince(checked) < recheckAfter {
            return
        }

        let current = osLabel
        let order = [current] + labels.filter { $0 != current }
        var anyAnswer = false
        for label in order {
            guard let status = await status(forLabel: label) else { continue }
            anyAnswer = true
            if status != 503 {
                defaults.set(label, forKey: labelKey)
                defaults.set(Date(), forKey: checkedKey)
                defaults.set(false, forKey: appleDownKey)
                if label != current {
                    HelixHubLog.note("Apple's sign-in server now accepts \"\(label);\" in client info, switched from \"\(current);\"")
                }
                return
            }
        }

        if anyAnswer {
            // Every spelling got a 503: that's Apple being down, not a header block. Keep the current spelling.
            defaults.set(true, forKey: appleDownKey)
            defaults.set(Date(), forKey: checkedKey)
            HelixHubLog.note("Apple's sign-in server is answering 503 to every client info: likely an Apple outage")
        }
        // No answer at all: offline. Try again next time.
    }

    /// The status gsa.apple.com gives a junk body with this spelling: 503 if the spelling is blocked, 401 or 400
    /// if it got through. nil if there was no answer.
    private static func status(forLabel label: String) async -> Int? {
        guard let url = URL(string: "https://gsa.apple.com/grandslam/GsService2") else { return nil }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 10)
        request.httpMethod = "POST"
        request.httpBody = Data("t".utf8)
        request.setValue("<Mac15,7> <\(label);27.0;26A5378j> <com.apple.AuthKit/1 (com.apple.akd/1.0)>",
                         forHTTPHeaderField: "X-Mme-Client-Info")
        let session = URLSession(configuration: .ephemeral)
        defer { session.finishTasksAndInvalidate() }
        guard let (_, response) = try? await session.data(for: request) else { return nil }
        return (response as? HTTPURLResponse)?.statusCode
    }
}
