//
//  HelixHubSignInRecovery.swift
//  HelixHub
//
//  Wraps the Apple sign-in request. When Apple turns it away for a reason HelixHub can fix, it fixes it and tries
//  again, at most twice, before the user sees anything:
//  - 503 before Apple read the request (blocked client info): check which spelling gets through, then another
//    anisette source if that wasn't it;
//  - provisioning refused (-22410, -45063 and friends): fresh provisioning, then another source;
//  - identity refused (-29004 "possible environment mismatch", Apple's first step, before the password is read):
//    a fresh identity, up to four in one sign-in (and four an hour), a few seconds apart, without asking the user. Many in a row seemed to make
//    Apple refuse them all, so HelixHub pauses and says when to try again. An identity Apple accepted before is
//    never replaced on its own.
//  Wrong passwords, wrong codes and cancels go straight back to the user.
//
//  AuthManager.signIn(appleID:password:anisetteData:…) runs through this (one hook, see HELIXHUB.md).
//

import Foundation
import SideSign

enum HelixHubSignInRecovery {
    static let maxRetries = 2
    static var maxFreshIdentities: Int { HelixHubAnisette.maxFreshIdentitiesPerWindow }
    /// Seconds between fresh identities, so they don't arrive at Apple in a burst.
    static let freshIdentityGap: UInt64 = 8
    /// Posted on the main queue with a short status line (String) while HelixHub retries, for the sign-in screen.
    static let statusNotification = Notification.Name("HelixHubSignInRecoveryStatus")

    static func run<T>(_ anisetteData: ALTAnisetteData,
                       _ attempt: (ALTAnisetteData) async throws -> T) async throws -> T {
        guard HelixHub.isEnabled else { return try await attempt(anisetteData) }

        var data = anisetteData
        data.clientInfo = HelixHubClientInfo.sanitize(data.clientInfo)
        data.userAgent = HelixHubClientInfo.currentMacUserAgent
        var retries = 0
        var freshIdentities = 0
        var resetOnce = false
        while true {
            do {
                let result = try await attempt(data)
                HelixHubAnisette.noteSignInWorked()
                if freshIdentities > 0 { HelixHubLog.note("Signed in with fresh identity \(freshIdentities)") }
                return result
            } catch {
                let kind = HelixHubFailure.classify(error)

                if kind == .identityRefused {
                    // Safe to repeat: Apple turns the identity away before it looks at the password.
                    if HelixHubAnisette.identityIsTrusted {
                        HelixHubLog.note("Sign-in -29004 with an identity Apple accepted before: keeping it, not making a new one")
                        throw error
                    }
                    if let wait = HelixHubAnisette.freshIdentityWait {
                        HelixHubLog.note("Sign-in -29004: pausing new identities for about \(Int(wait / 60)) min")
                        throw error
                    }
                    guard freshIdentities < maxFreshIdentities else { throw error }
                    freshIdentities += 1
                    post(String(localized: "Getting Apple to accept this device (\(freshIdentities) of \(maxFreshIdentities))… This only happens the first time."))
                    try await Task.sleep(nanoseconds: freshIdentityGap * 1_000_000_000)
                    HelixHubAnisette.newIdentity(reason: "sign-in -29004, try \(freshIdentities)", counted: true)
                    data = try await HelixHubAnisette.fetch(handler: nil)
                    continue
                }

                guard retries < maxRetries, kind == .signInBlocked || kind == .provisioning else { throw error }
                retries += 1

                switch kind {
                case .signInBlocked:
                    let before = HelixHubClientInfo.osLabel
                    await HelixHubClientInfo.refreshIfNeeded(force: true)
                    if HelixHubClientInfo.appleSignInUnavailable { throw error }
                    if HelixHubClientInfo.osLabel != before {
                        HelixHubLog.note("Sign-in got 503, retrying with \"\(HelixHubClientInfo.osLabel);\" client info")
                        data.clientInfo = HelixHubClientInfo.sanitize(data.clientInfo)
                    } else {
                        data = try await HelixHubAnisette.fetchFromAnotherSource(after: error)
                    }
                default:
                    post(String(localized: "Refreshing the sign-in helper…"))
                    if !resetOnce {
                        resetOnce = true
                        HelixHubAnisette.resetProvisioning(reason: "sign-in: \(HelixHubAnisette.short(error))")
                        data = try await HelixHubAnisette.fetch(handler: nil)
                    } else {
                        data = try await HelixHubAnisette.fetchFromAnotherSource(after: error)
                    }
                }
            }
        }
    }

    private static func post(_ status: String) {
        DispatchQueue.main.async { NotificationCenter.default.post(name: statusNotification, object: status) }
    }
}
