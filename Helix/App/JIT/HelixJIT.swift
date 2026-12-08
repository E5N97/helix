//
//  HelixJIT.swift
//  Helix
//
//  JIT is acquired through StikDebug only. StikDebug is opened with a plain
//  URL; the script it runs is chosen per app (universal by default).
//  Protocol: https://github.com/StikDebug/StikJIT/blob/main/INTEGRATION.md
//

import Foundation
import SwiftUI

/// Who turns on JIT for one app: Helix itself (default) or StikDebug.
enum HelixJITMethod: String, CaseIterable, Identifiable {
    case builtIn, stikDebug
    var id: String { rawValue }
    var title: String { self == .builtIn ? String(localized: "Built-in") : "StikDebug" }

    private static func key(_ app: String) -> String { "helix.jit.method.\(app)" }
    static func stored(for app: String) -> HelixJITMethod {
        UserDefaults.standard.string(forKey: key(app)).flatMap(HelixJITMethod.init(rawValue:)) ?? .builtIn
    }
    static func store(_ value: HelixJITMethod, for app: String) {
        UserDefaults.standard.set(value.rawValue, forKey: key(app))
    }
}

enum HelixJITScript: String, CaseIterable, Identifiable {
    /// StikDebug's bundled universal.js (works for most apps on iOS 26+).
    case universal
    /// StikDebug's bundled legacy.js, for apps that still use the old protocol.
    case legacy
    /// The script the app itself sent when it asked for JIT (captured by Helix).
    case app
    /// The JavaScript file you imported for this app.
    case custom
    /// No script: attach only (for devices without TXM/SPTM).
    case none

    var id: String { rawValue }

    var title: String {
        switch self {
        case .universal: String(localized: "Universal")
        case .legacy: String(localized: "Legacy")
        case .app: String(localized: "App's own")
        case .custom: String(localized: "Imported file")
        case .none: String(localized: "No script")
        }
    }

    var detail: String {
        switch self {
        case .universal: String(localized: "Recommended. Works for most apps.")
        case .legacy: String(localized: "For apps built for the older script.")
        case .app: String(localized: "The script this app sent when it asked for JIT.")
        case .custom: String(localized: "Sends the JavaScript file you imported.")
        case .none: String(localized: "Attach only. No script is sent.")
        }
    }

    private static func key(_ app: String) -> String { "helix.jit.script.\(app)" }

    /// The saved choice; with no choice yet, an imported script wins, else Universal.
    static func stored(for app: String, hasCustom: Bool = false) -> HelixJITScript {
        UserDefaults.standard.string(forKey: key(app)).flatMap(HelixJITScript.init(rawValue:)) ?? (hasCustom ? .custom : .universal)
    }

    static func store(_ value: HelixJITScript, for app: String) {
        UserDefaults.standard.set(value.rawValue, forKey: key(app))
    }

    /// The value handed to LCUtils.askForJIT / jitLaunch: base64 script data for a
    /// custom file, "name:<file>" for a StikDebug built-in, or nil for no script.
    func param(custom base64: String?) -> String? {
        switch self {
        case .universal: return "name:universal.js"
        case .legacy: return "name:legacy.js"
        case .app: return "name:universal.js"   // resolved by LCAppModel.jitScriptParam
        case .custom:
            if let base64, !base64.isEmpty { return base64 }
            return "name:universal.js"   // nothing imported: fall back rather than send nothing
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


/// One JIT launch, start to finish: open StikDebug, wait until you're back in Helix,
/// then hand over so the app starts for StikDebug to attach to. Shows as a small card.
@MainActor
final class HelixJITSession: ObservableObject {
    static let shared = HelixJITSession()

    enum Phase: Equatable { case opening, waiting, launching, failed(String) }

    @Published private(set) var appName: String?
    @Published private(set) var phase: Phase = .opening

    private enum Outcome { case returned, now, cancelled }
    private var continuation: CheckedContinuation<Outcome, Never>?
    private var observers: [NSObjectProtocol] = []

    var isVisible: Bool { appName != nil }

    /// Returns true when it's time to launch the app.
    func run(script: String?, appName: String) async -> Bool {
        // TrollStore installs get JIT another way; nothing to wait for.
        if access("\(Bundle.main.bundlePath)/../_TrollStore", 0) == 0 { return true }

        self.appName = appName
        phase = .opening
        DataManager.shared.model.isJITModalOpen = true
        defer {
            self.appName = nil
            DataManager.shared.model.isJITModalOpen = false
            removeObservers()
        }

        guard let url = HelixJIT.stikDebugURL(bundleID: Bundle.main.bundleIdentifier ?? "", script: script) else {
            return await fail(String(localized: "Couldn't build the StikDebug link."))
        }

        var left = false
        let nc = NotificationCenter.default
        observers = [
            nc.addObserver(forName: UIApplication.willResignActiveNotification, object: nil, queue: .main) { _ in left = true },
            nc.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
                if left { Task { @MainActor in self?.finish(.returned) } }
            }
        ]

        guard await UIApplication.shared.open(url) else {
            return await fail(String(localized: "StikDebug isn't installed. Install it, then try again."))
        }
        phase = .waiting

        let outcome = await withCheckedContinuation { (c: CheckedContinuation<Outcome, Never>) in
            continuation = c
        }
        switch outcome {
        case .cancelled: return false
        case .returned:
            // Give StikDebug a moment to be ready for the app to start.
            phase = .launching
            try? await Task.sleep(for: .milliseconds(1200))
            return phase == .launching
        case .now:
            phase = .launching
            return true
        }
    }

    func launchNow() { finish(.now) }
    func cancel() { finish(.cancelled); if case .failed = phase { appName = nil } }

    private func finish(_ outcome: Outcome) {
        guard let c = continuation else { return }
        continuation = nil
        c.resume(returning: outcome)
    }

    private func fail(_ message: String) async -> Bool {
        phase = .failed(message)
        _ = await withCheckedContinuation { (c: CheckedContinuation<Outcome, Never>) in continuation = c }
        return false
    }

    private func removeObservers() {
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
    }
}

/// The status card shown while JIT is being set up.
struct HelixJITCard: View {
    @ObservedObject var session = HelixJITSession.shared

    var body: some View {
        if let name = session.appName {
            ZStack {
                Color.black.opacity(0.6).ignoresSafeArea()
                VStack(spacing: 16) {
                    if case .failed = session.phase {
                        Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 28)).foregroundStyle(.orange)
                    } else {
                        ProgressView().tint(Helix.cream).scaleEffect(1.2)
                    }
                    Text(title(name)).font(.system(size: 18, weight: .bold)).foregroundStyle(.white).multilineTextAlignment(.center)
                    Text(detail).font(.footnote).foregroundStyle(.white.opacity(0.65)).multilineTextAlignment(.center)
                    HStack(spacing: 10) {
                        if session.phase == .waiting {
                            Button("Launch now") { session.launchNow() }
                                .buttonStyle(HelixPlainStyle())
                                .font(.system(size: 15, weight: .semibold)).foregroundStyle(Helix.ink)
                                .padding(.horizontal, 18).frame(height: 40)
                                .background(Helix.cream, in: Capsule())
                        }
                        Button(isFailure ? "OK" : String(localized: "Cancel")) { session.cancel() }
                            .buttonStyle(HelixPlainStyle())
                            .font(.system(size: 15, weight: .semibold)).foregroundStyle(.white)
                            .padding(.horizontal, 18).frame(height: 40)
                            .background(.white.opacity(0.12), in: Capsule())
                    }
                }
                .padding(24)
                .frame(maxWidth: 320)
                .background(Color(red: 0.085, green: 0.08, blue: 0.075), in: RoundedRectangle(cornerRadius: 24, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).strokeBorder(.white.opacity(0.1)))
            }
            .transition(.opacity)
        }
    }

    private var isFailure: Bool { if case .failed = session.phase { true } else { false } }

    private func title(_ name: String) -> String {
        switch session.phase {
        case .opening: String(localized: "Opening StikDebug…")
        case .waiting: String(localized: "Enabling JIT for \(name)")
        case .launching: String(localized: "Starting \(name)…")
        case .failed: String(localized: "Couldn't enable JIT")
        }
    }

    private var detail: String {
        switch session.phase {
        case .opening: String(localized: "One moment.")
        case .waiting: String(localized: "StikDebug will take it from here. Come back to Helix and \(name0) starts by itself.")
        case .launching: String(localized: "Almost there.")
        case .failed(let m): m
        }
    }

    private var name0: String { session.appName ?? "the app" }
}


/// What build this is, read from the app itself (the build script fills these in from git).
enum HelixBuild {
    static var version: String { Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?" }
    static var build: String { Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "?" }
    /// e.g. "Release (main/52ce51e)"
    static var source: String? { Bundle.main.infoDictionary?["LCVersionInfo"] as? String }
    static var display: String { String(localized: "Version \(version) (\(build))") }
}
