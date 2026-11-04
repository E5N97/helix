//
//  HelixJIT.swift
//  Helix
//
//  JIT is acquired through StikDebug only. StikDebug is opened with a plain
//  URL; the script it runs is chosen per app (universal by default).
//  Protocol: https://github.com/StikDebug/StikJIT/blob/main/INTEGRATION.md
//

import Foundation

enum HelixJITScript: String, CaseIterable, Identifiable {
    /// StikDebug's bundled universal.js (works for most apps on iOS 26+).
    case universal
    /// StikDebug's bundled legacy.js, for apps that still use the old protocol.
    case legacy
    /// No script: attach only (for devices without TXM/SPTM).
    case none

    var id: String { rawValue }

    var title: String {
        switch self {
        case .universal: "Universal"
        case .legacy: "Legacy"
        case .none: "No script"
        }
    }

    var detail: String {
        switch self {
        case .universal: "Recommended. Works for most apps."
        case .legacy: "For apps built for the older script."
        case .none: "Attach only. No script is sent."
        }
    }

    private static func key(_ app: String) -> String { "helix.jit.script.\(app)" }

    static func stored(for app: String) -> HelixJITScript {
        UserDefaults.standard.string(forKey: key(app)).flatMap(HelixJITScript.init(rawValue:)) ?? .universal
    }

    static func store(_ value: HelixJITScript, for app: String) {
        UserDefaults.standard.set(value.rawValue, forKey: key(app))
    }

    /// The value handed to LCUtils.askForJIT / jitLaunch: base64 script data for a
    /// custom file, "name:<file>" for a StikDebug built-in, or nil for no script.
    func param(custom base64: String?) -> String? {
        if let base64, !base64.isEmpty { return base64 }
        switch self {
        case .universal: return "name:universal.js"
        case .legacy: return "name:legacy.js"
        case .none: return nil
        }
    }
}

enum HelixJIT {
    /// Builds the StikDebug URL. `pid` is present when the guest process already exists.
    static func stikDebugURL(bundleID: String, pid: Int? = nil, script: String?) -> URL? {
        var comps = URLComponents()
        comps.scheme = "stikjit"
        comps.host = "enable-jit"
        var items = [URLQueryItem(name: "bundle-id", value: bundleID)]
        if let pid { items.append(URLQueryItem(name: "pid", value: String(pid))) }
        if let script, !script.isEmpty {
            if script.hasPrefix("name:") {
                items.append(URLQueryItem(name: "script-name", value: String(script.dropFirst(5))))
            } else {
                items.append(URLQueryItem(name: "script-data", value: script))
            }
        }
        comps.queryItems = items
        // "+" in base64 must be percent-encoded or it reads as a space.
        comps.percentEncodedQuery = comps.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        return comps.url
    }
}
