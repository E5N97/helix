//
//  HelixHubMessages.swift
//  HelixHub
//
//  Errors in plain words, each with the one thing the user can do about it. HelixHub has already tried the
//  automatic fixes by the time one of these is shown.
//

import Foundation
import SideSign

struct HelixHubMessage: Equatable {
    enum Fix: Equatable {
        case none
        case signIn
        case choosePairingFile
        case turnOnVPN
        case tryAgain
    }

    let title: String
    let message: String
    let fix: Fix
}

enum HelixHubMessages {
    static func describe(_ error: Error) -> HelixHubMessage {
        if let refused = profileRefusal(error) { return refused }
        // Apple's -20970 "Your account information was entered incorrectly" is about the client's sign-in details,
        // which Apple changes what it accepts of (25 December 2026, 1 January 2027), not the password.
        if HelixHubFailure.fullText(error).contains("-20970") {
            return HelixHubMessage(title: String(localized: "Apple refused how HelixHub signs in"),
                                   message: String(localized: "Apple changed which sign-in details it accepts (-20970). It isn't your password. Install the latest HelixHub download, then sign in again."),
                                   fix: .none)
        }
        for candidate in HelixHubFailure.chain(of: error) {
            if let message = describeOne(candidate) { return message }
        }

        switch HelixHubFailure.classify(error) {
        case .signInBlocked:
            if HelixHubClientInfo.appleSignInUnavailable {
                return HelixHubMessage(title: String(localized: "Apple's sign-in is down"),
                                       message: String(localized: "Apple's sign-in servers aren't answering anyone right now. Try again in a little while."),
                                       fix: .tryAgain)
            }
            return HelixHubMessage(title: String(localized: "Apple turned the sign-in away"),
                                   message: String(localized: "HelixHub tried every route it knows. Wait a few minutes, then try again."),
                                   fix: .tryAgain)
        case .identityRefused:
            if HelixHubAnisette.identityIsTrusted {
                return HelixHubMessage(title: String(localized: "Apple is turning sign-ins away"),
                                       message: String(localized: "Apple refused a sign-in that has worked on this device before. HelixHub is keeping it rather than starting a new one, and your password wasn't the problem. Try again in a few minutes."),
                                       fix: .tryAgain)
            }
            if let wait = HelixHubAnisette.freshIdentityWait {
                let minutes = max(1, Int((wait / 60).rounded(.up)))
                return HelixHubMessage(title: String(localized: "Give Apple a break"),
                                       message: String(localized: "Apple turned away several new sign-ins, and more in a row only makes it stricter. Your password wasn't the problem. Try again in about \(minutes) min."),
                                       fix: .none)
            }
            return HelixHubMessage(title: String(localized: "Apple is turning sign-ins away"),
                                   message: String(localized: "Apple refused \(HelixHubSignInRecovery.maxFreshIdentities) new sign-ins. This is happening to every sideloading tool right now, and your password wasn't the problem. Try again in a few minutes."),
                                   fix: .tryAgain)
        case .appleBusy:
            let minutes = max(1, Int(((HelixHubAnisette.appleBusyWait ?? HelixHubAnisette.appleBusyPause) / 60).rounded(.up)))
            return HelixHubMessage(title: String(localized: "Apple is busy"),
                                   message: String(localized: "Apple's sign-in service said it's busy. Nothing on this device needs changing, and HelixHub has stopped asking so it doesn't make things worse. Try again in about \(minutes) min."),
                                   fix: .tryAgain)
        case .provisioning, .anisetteServer:
            return HelixHubMessage(title: String(localized: "Couldn't reach Apple's sign-in"),
                                   message: String(localized: "HelixHub tried several sign-in helpers and none worked just now. Try again in a few minutes."),
                                   fix: .tryAgain)
        case .network:
            return HelixHubMessage(title: String(localized: "No internet"),
                                   message: String(localized: "Check your Wi-Fi or mobile data, then try again."),
                                   fix: .tryAgain)
        case .sessionExpired:
            return HelixHubMessage(title: String(localized: "Sign in again on this device"),
                                   message: String(localized: "Apple says this device's sign-in has expired, usually because you signed in on another device. Sign in once more here; your password is already saved."),
                                   fix: .signIn)
        case .account:
            return HelixHubMessage(title: String(localized: "Check your Apple Account"),
                                   message: String(localized: "Apple didn't accept the email or password. Sign in again."),
                                   fix: .signIn)
        case .userAction:
            return HelixHubMessage(title: String(localized: "Sign-in stopped"), message: String(localized: "Nothing was changed."), fix: .none)
        case .other:
            return HelixHubMessage(title: String(localized: "Something went wrong"),
                                   message: HelixHubAnisette.short(error),
                                   fix: .tryAgain)
        }
    }

    /// iOS refused an app's new provisioning profile, in iOS's own terms where HelixHub knows the code.
    private static func profileRefusal(_ error: Error) -> HelixHubMessage? {
        guard HelixHubFailure.isProfileRefused(error) else { return nil }
        let code = HelixHubFailure.profileRefusalCode(error)
        let hex = code.map { String(format: "0x%08X", $0) } ?? String(localized: "no code")
        let title = String(localized: "iOS refused the app's new profile")
        switch code {
        case 0xE8008024:
            return HelixHubMessage(title: String(localized: "Apple has stopped this Apple ID's profiles"),
                                   message: String(localized: "iOS says the profile is banned (\(hex)). Other sideloading tools and Xcode report the same when Apple stops an Apple ID from signing apps. Nothing on this device causes it, and a different Apple ID can sign apps."),
                                   fix: .none)
        case 0xE8008018:
            return HelixHubMessage(title: title,
                                   message: String(localized: "iOS says the signing identity is no longer valid (\(hex)): the certificate was replaced or revoked, or Apple has stopped this Apple ID from signing apps. Tap Copy details and send them before changing anything."),
                                   fix: .none)
        case 0xE8008021:
            return HelixHubMessage(title: String(localized: "Too many apps from a free Apple ID"),
                                   message: String(localized: "iOS allows 3 apps from a free Apple ID at a time, Helix included (\(hex)). Offload or remove one, then refresh."),
                                   fix: .none)
        case 0xE8008012:
            return HelixHubMessage(title: title,
                                   message: String(localized: "iOS says the profile isn't for this device (\(hex)). Sign in again in HelixHub on this device so it's registered with Apple, then refresh."),
                                   fix: .signIn)
        case 0xE8008011:
            return HelixHubMessage(title: title,
                                   message: String(localized: "iOS says the profile has already expired (\(hex)). Check the date and time in Settings, then refresh."),
                                   fix: .tryAgain)
        default:
            return HelixHubMessage(title: title,
                                   message: String(localized: "iOS didn't say why in words (\(hex)). Tap Copy details and send them, so the fix is for the real cause."),
                                   fix: .none)
        }
    }

    private static func describeOne(_ error: Error) -> HelixHubMessage? {
        if let portal = error as? DeveloperPortalError {
            switch portal {
            case .incorrectCredentials:
                return HelixHubMessage(title: String(localized: "Wrong email or password"),
                                       message: String(localized: "Use the email and password of your Apple Account."),
                                       fix: .signIn)
            case .appSpecificPasswordRequired:
                return HelixHubMessage(title: String(localized: "Use your normal password"),
                                       message: String(localized: "Apple asked for an app-specific password. Turn on two-factor authentication for your Apple Account, then sign in with your normal password."),
                                       fix: .signIn)
            case .incorrectVerificationCode:
                return HelixHubMessage(title: String(localized: "Wrong code"),
                                       message: String(localized: "That verification code didn't match. Sign in again to get a new one."),
                                       fix: .signIn)
            case .accountRepairRequired:
                return HelixHubMessage(title: String(localized: "Apple needs you to check your account"),
                                       message: String(localized: "Sign in at account.apple.com once, accept anything Apple asks, then try again."),
                                       fix: .signIn)
            case .maximumAppIDLimitReached:
                return HelixHubMessage(title: String(localized: "Apple's weekly limit"),
                                       message: String(localized: "Free Apple Accounts can register 10 new apps a week. Try again in a few days."),
                                       fix: .none)
            case .tooManyAttempts:
                return HelixHubMessage(title: String(localized: "Too many tries"),
                                       message: String(localized: "Apple paused sign-ins for this account for a while. Try again later."),
                                       fix: .none)
            case .userCancelled:
                return HelixHubMessage(title: String(localized: "Sign-in stopped"), message: String(localized: "Nothing was changed."), fix: .none)
            default:
                return nil
            }
        }
        if error is CancellationError {
            return HelixHubMessage(title: String(localized: "Stopped"), message: String(localized: "Nothing was changed."), fix: .none)
        }
        if let operation = error as? OperationError {
            switch operation {
            case .noVPN, .invalidVPN, .notReachable, .noConnection:
                return HelixHubMessage(title: String(localized: "Turn on LocalDevVPN"),
                                       message: String(localized: "HelixHub talks to your iPhone through LocalDevVPN. Open LocalDevVPN, connect, then come back and try again."),
                                       fix: .turnOnVPN)
            case .invalidPairingFile, .pairingNotComplete, .noDevice, .unknownUDID:
                return HelixHubMessage(title: String(localized: "Pairing file needed"),
                                       message: String(localized: "Choose the pairing file iloader made for this iPhone."),
                                       fix: .choosePairingFile)
            case .minimuxerNotStarted:
                return HelixPairing.hasPairingFile
                    ? HelixHubMessage(title: String(localized: "Turn on LocalDevVPN"),
                                      message: String(localized: "HelixHub talks to your iPhone through LocalDevVPN. Open LocalDevVPN, connect, then try again."),
                                      fix: .turnOnVPN)
                    : HelixHubMessage(title: String(localized: "Pairing file needed"),
                                      message: String(localized: "Choose the pairing file iloader made for this iPhone."),
                                      fix: .choosePairingFile)
            case .notAuthenticated:
                return HelixHubMessage(title: String(localized: "Sign in first"),
                                       message: String(localized: "Sign in with your Apple Account so HelixHub can refresh your apps."),
                                       fix: .signIn)
            case .timedOut:
                return HelixHubMessage(title: String(localized: "That took too long"),
                                       message: String(localized: "Make sure LocalDevVPN is connected, then try again."),
                                       fix: .turnOnVPN)
            default:
                return nil
            }
        }
        return nil
    }

    /// Everything useful for a bug report, without the Apple ID, password, tokens or anisette values.
    static func details(for error: Error?) -> String {
        let info = Bundle.main.infoDictionary ?? [:]
        let helixInfo = HelixHubHost.helixBundle?.infoDictionary ?? [:]
        var lines = [
            "HelixHub \(info["CFBundleShortVersionString"] as? String ?? "?") (\(info["CFBundleVersion"] as? String ?? "?"))",
            "Helix \(helixInfo["CFBundleShortVersionString"] as? String ?? "?") (\(helixInfo["CFBundleVersion"] as? String ?? "?"))",
            "iOS \(ProcessInfo.processInfo.operatingSystemVersionString)",
            "Sign-in helper: \(HelixHubAnisette.currentSourceName), client info \"\(HelixHubClientInfo.osLabel);\", serial number \(HelixHubAnisette.identityHasSerialNumber ? "yes" : "no")",
            "Pairing file: \(HelixPairing.hasPairingFile ? "yes" : "no")",
        ]
        if let error {
            lines.append("Error: \(HelixHubFailure.describe(error))")
            let words = HelixHubAnisette.short(error)
            if !words.isEmpty, !HelixHubFailure.describe(error).contains(words) { lines.append("Says: \(words)") }
        }
        return lines.joined(separator: "\n")
    }
}

private typealias HelixPairing = HelixHubPairing
