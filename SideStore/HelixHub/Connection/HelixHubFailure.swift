//
//  HelixHubFailure.swift
//  HelixHub
//
//  Sorts a sign-in or refresh error into what HelixHub can do about it. SideStore wraps errors in several layers,
//  so this looks at the error, its underlying errors and, as a last resort, its text.
//

import Foundation
import SideSign

enum HelixHubFailure: Equatable {
    /// gsa.apple.com answered 503 before reading the request: usually a client info spelling it has blocked.
    case signInBlocked
    /// Apple rejected the anisette provisioning (-22410, -45063, -45061, -29003, -22441, PTM/TK 401).
    case provisioning
    /// Apple refused this sign-in identity at the first step, before reading the password: -29004 "possible
    /// environment mismatch". Since about 22 December 2026 Apple refuses a share of generated identities this way;
    /// a refused one stays refused, and a fresh one often gets through.
    case identityRefused
    /// Apple's own provisioning service (gsa.apple.com lookup, start or finish provisioning) answered 5xx. The
    /// device asks Apple itself whichever helper is used, so moving to another helper doesn't help: wait instead.
    case appleBusy
    /// The anisette server couldn't be reached or gave nothing usable.
    case anisetteServer
    /// No internet, or Apple didn't answer in time.
    case network
    /// Apple's developer services said "Your session has expired" (result code 1100): the sign-in token doesn't work
    /// with this device's identity any more, typically because another device on the iCloud account signed in and
    /// its token replaced this one (before HelixHub kept tokens on each device). Signing in again fixes it.
    case sessionExpired
    /// Wrong Apple ID or password, an app-specific password is needed, or the account needs fixing at Apple.
    case account
    /// The user cancelled, or a two-factor code was wrong.
    case userAction
    /// Nothing HelixHub can fix automatically.
    case other

    /// Apple's GrandSlam error codes that mean the provisioning data was refused.
    static let provisioningCodes: Set<Int> = [-22410, -22441, -45061, -45063, -29003]
    static let identityRefusedCode = -29004
    /// Apple developer services' "Your session has expired. Please log in."
    static let sessionExpiredCode = 1100

    static func classify(_ error: Error) -> HelixHubFailure {
        if isAppleBusy(error) { return .appleBusy }
        if isSessionExpired(error) { return .sessionExpired }
        for candidate in chain(of: error) {
            if let kind = classifyOne(candidate) { return kind }
        }
        return classifyText(describe(error))
    }

    private static func classifyOne(_ error: Error) -> HelixHubFailure? {
        if let portal = error as? DeveloperPortalError {
            switch portal {
            case .incorrectCredentials, .appSpecificPasswordRequired, .accountRepairRequired, .noTeams:
                return .account
            case .userCancelled, .incorrectVerificationCode, .invalid2FAResponse:
                return .userAction
            case .invalidAnisetteData:
                return .anisetteServer
            case .tooManyAttempts:
                return .other
            default:
                return nil
            }
        }
        if let server = error as? ServerError {
            switch server {
            case .invalidResponseFormat(let raw):
                return looksLike503(raw) ? .signInBlocked : nil
            case .badServerResponse(let reason, let payload):
                if looksLike503(reason) || looksLike503(payload) { return .signInBlocked }
                if reason.contains("401") || payload.contains("PTM") { return .provisioning }
                return nil
            case .underlyingError(let code, _):
                if code == identityRefusedCode { return .identityRefused }
                if code == sessionExpiredCode { return .sessionExpired }
                return provisioningCodes.contains(code) ? .provisioning : nil
            case .missingKey:
                return nil
            }
        }
        if let anisette = error as? SideSign.AnisetteError {
            switch anisette {
            case .badServerResponse, .noServersConfigured, .allServersFailed, .outdatedV1Server,
                 .invalidAnisetteData, .serverListFetchFailed, .invalidURL:
                return .anisetteServer
            case .providerNotReady, .downloadFailed, .missingRequiredLibs, .missingODAEntry, .sha256Mismatch,
                 .decompressionFailed, .invalidBase64Payload:
                // On-device anisette couldn't get ready: treat like a server problem so HelixHub moves on.
                return .anisetteServer
            default:
                return nil
            }
        }
        if let url = error as? URLError {
            switch url.code {
            case .notConnectedToInternet, .networkConnectionLost, .timedOut, .cannotConnectToHost,
                 .cannotFindHost, .dnsLookupFailed, .secureConnectionFailed:
                return .network
            default:
                return nil
            }
        }
        let ns = error as NSError
        if ns.code == identityRefusedCode { return .identityRefused }
        if provisioningCodes.contains(ns.code) { return .provisioning }
        return nil
    }

    private static func classifyText(_ text: String) -> HelixHubFailure {
        if looksLike503(text) { return .signInBlocked }
        if text.contains(String(identityRefusedCode)) || text.localizedCaseInsensitiveContains("environment mismatch") {
            return .identityRefused
        }
        if provisioningCodes.contains(where: { text.contains(String($0)) }) || text.contains("PTM/TK") {
            return .provisioning
        }
        if text.localizedCaseInsensitiveContains("anisette") { return .anisetteServer }
        return .other
    }

    /// AnisetteKit's "HTTP error (503): Apple SPIM endpoint returned HTTP 503", or HelixHub's own AppleBusy.
    private static func isAppleBusy(_ error: Error) -> Bool {
        let errors = chain(of: error)
        if errors.contains(where: { ($0 as NSError).domain == HelixHubAnisette.AppleBusy.errorDomain }) { return true }
        let text = errors.map { "\($0) \($0.localizedDescription)" }.joined(separator: " | ")
        return text.range(of: #"Apple (lookup|SPIM|PTM/TK) endpoint returned HTTP 5[0-9]{2}"#, options: .regularExpression) != nil
    }

    /// SideStore re-wraps Apple's error (losing the code), but its text stays: "Your session has expired".
    private static func isSessionExpired(_ error: Error) -> Bool {
        let errors = chain(of: error)
        for candidate in errors {
            if case .underlyingError(let code, _)? = candidate as? ServerError, code == sessionExpiredCode { return true }
        }
        let text = fullText(error)
        return text.localizedCaseInsensitiveContains("session has expired")
            || text.localizedCaseInsensitiveContains("session expired")
    }

    /// iOS refused a provisioning profile HelixHub asked it to install (misagent). iOS 27.2 answers with a negative
    /// status that idevice used to report only as "not an unsigned integer"; HelixHub's idevice build keeps it, as
    /// "…: -402620380 (0xE8008024)".
    static func isProfileRefused(_ error: Error) -> Bool {
        let text = fullText(error)
        return text.contains("Failed to install profile") || text.contains("Status is not an unsigned integer")
    }

    /// iOS's code for a refused profile (0xE80080xx), when the error carries it.
    static func profileRefusalCode(_ error: Error) -> UInt32? {
        let text = fullText(error)
        guard let range = text.range(of: #"\(0x[0-9A-Fa-f]{8}\)"#, options: .regularExpression) else { return nil }
        return UInt32(text[range].dropFirst(3).dropLast(), radix: 16)
    }

    private static func looksLike503(_ text: String) -> Bool {
        text.contains("503") || text.localizedCaseInsensitiveContains("Service Temporarily Unavailable")
            || text.localizedCaseInsensitiveContains("Service Unavailable")
    }

    /// The error and every error it wraps, outermost first.
    static func chain(of error: Error) -> [Error] {
        var result: [Error] = [error]
        var current = error as NSError
        var seen = 0
        while seen < 8, let next = current.userInfo[NSUnderlyingErrorKey] as? Error {
            result.append(next)
            current = next as NSError
            seen += 1
        }
        if #available(iOS 14.5, *) {
            for nested in (error as NSError).underlyingErrors where !result.contains(where: { ($0 as NSError) === (nested as NSError) }) {
                result.append(nested)
            }
        }
        return result
    }

    /// Every error in the chain with its description. SideStore re-wraps errors as plain NSErrors, which print as
    /// "Code=39 (null)"; their localized description still has the words.
    static func fullText(_ error: Error) -> String {
        chain(of: error).map { "\($0) \($0.localizedDescription)" }.joined(separator: " | ")
    }

    static func describe(_ error: Error) -> String {
        chain(of: error).map { "\($0)" }.joined(separator: " | ")
    }
}
