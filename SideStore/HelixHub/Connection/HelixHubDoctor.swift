//
//  HelixHubDoctor.swift
//  HelixHub
//
//  The sign-in helper's checks, run in order the way someone who knows SideStore would: is there internet, will
//  Apple's sign-in talk to us, does the sign-in helper (anisette) answer, is there a pairing file, is the VPN
//  connecting, does the iPhone answer, is there an account. Each check fixes what it can by itself (a new client
//  info spelling, another anisette source, em_proxy for WireGuard, a pairing file Helix already has, restarting
//  the connection) and only stops for what needs the user: choosing a file, switching the VPN on, signing in.
//
//  HelixHub runs it before signing in and refreshing, and again by itself when one of those fails, then retries.
//

import Foundation
import Minimuxer

@MainActor
final class HelixHubDoctor: ObservableObject {
    static let shared = HelixHubDoctor()

    enum Check: Int, CaseIterable, Identifiable {
        case internet, appleSignIn, signInHelper, pairingFile, vpn, device, account
        var id: Int { rawValue }

        var title: String {
            switch self {
            case .internet: String(localized: "Internet")
            case .appleSignIn: String(localized: "Apple's sign-in")
            case .signInHelper: String(localized: "Sign-in helper")
            case .pairingFile: String(localized: "Pairing file")
            case .vpn: String(localized: "VPN")
            case .device: String(localized: "Talking to this iPhone")
            case .account: String(localized: "Apple Account")
            }
        }

        var icon: String {
            switch self {
            case .internet: "globe"
            case .appleSignIn: "apple.logo"
            case .signInHelper: "key.horizontal.fill"
            case .pairingFile: "doc.badge.gearshape"
            case .vpn: "network.badge.shield.half.filled"
            case .device: "iphone.radiowaves.left.and.right"
            case .account: "person.crop.circle"
            }
        }
    }

    /// What only the user can do.
    enum NeedsYou: Equatable {
        case chooseFile, connectVPN, signIn, tryLater(String)
    }

    enum State: Equatable {
        case waiting, checking, ok(String?), fixed(String), needsYou(NeedsYou, String), failed(String)

        var isDone: Bool {
            switch self {
            case .waiting, .checking: false
            default: true
            }
        }
    }

    struct Step: Identifiable, Equatable {
        let check: Check
        var state: State
        var id: Int { check.rawValue }
    }

    @Published private(set) var steps: [Step] = []
    @Published private(set) var isRunning = false
    /// Show the checklist on screen (the run was started by the user, or is fixing a failure).
    @Published private(set) var isVisible = false

    /// What signing in needs before it starts (the device is registered during sign-in).
    static let beforeSignIn: [Check] = [.internet, .pairingFile, .vpn, .device]
    /// What refreshing needs before it starts.
    static let beforeRefresh: [Check] = [.pairingFile, .vpn, .device, .account]

    /// Runs `checks` in order, fixing what it can, and stops at the first thing that needs the user (returned).
    /// `visible` shows the checklist while it works.
    func run(_ checks: [Check] = Check.allCases, visible: Bool) async -> NeedsYou? {
        guard !isRunning else { return nil }
        isRunning = true
        isVisible = visible
        steps = checks.map { Step(check: $0, state: .waiting) }
        defer { isRunning = false }

        for index in steps.indices {
            steps[index].state = .checking
            let state = await perform(steps[index].check)
            steps[index].state = state
            switch state {
            case .needsYou(let need, _):
                HelixHubLog.note("Helper: \(steps[index].check.title) needs the user")
                finishSoon()
                return need
            case .failed(let reason):
                HelixHubLog.note("Helper: \(steps[index].check.title) failed: \(reason)")
                finishSoon()
                return .tryLater(reason)
            case .fixed(let what):
                HelixHubLog.note("Helper fixed \(steps[index].check.title): \(what)")
            default:
                break
            }
        }
        finishSoon()
        return nil
    }

    /// The checks worth running after `error`, so a failed sign-in or refresh can be fixed and retried.
    static func checks(after error: Error) -> [Check]? {
        // iOS refused a profile, or Apple wants a new sign-in: nothing to check (HelixHubModel signs in again itself).
        if HelixHubFailure.isProfileRefused(error) { return nil }
        if HelixHubFailure.classify(error) == .sessionExpired { return nil }
        if HelixHubLoopback.isConnectionError(error) { return [.pairingFile, .vpn, .device] }
        switch HelixHubFailure.classify(error) {
        case .signInBlocked, .provisioning, .anisetteServer, .identityRefused, .appleBusy: return [.internet, .appleSignIn, .signInHelper]
        case .network: return [.internet]
        default: break
        }
        if let operation = HelixHubFailure.chain(of: error).lazy.compactMap({ $0 as? OperationError }).first {
            switch operation {
            case .invalidPairingFile, .minimuxerNotStarted, .pairingNotComplete: return [.pairingFile, .device]
            case .notAuthenticated: return [.account]
            default: break
            }
        }
        return nil
    }

    func hide() { isVisible = false }

    private func finishSoon() {
        guard isVisible else { return }
        let allGood = steps.allSatisfy { if case .ok = $0.state { true } else if case .fixed = $0.state { true } else { false } }
        guard allGood else { return }
        Task {
            try? await Task.sleep(nanoseconds: 1_600_000_000)
            if !isRunning { isVisible = false }
        }
    }

    // MARK: - Checks

    private func perform(_ check: Check) async -> State {
        switch check {
        case .internet: return await checkInternet()
        case .appleSignIn: return await checkAppleSignIn()
        case .signInHelper: return await checkSignInHelper()
        case .pairingFile: return checkPairingFile()
        case .vpn: return await checkVPN()
        case .device: return await checkDevice()
        case .account: return AuthManager.shared.isAuthenticated ? .ok(nil) : .needsYou(.signIn, String(localized: "Sign in to carry on."))
        }
    }

    private func checkInternet() async -> State {
        var request = URLRequest(url: URL(string: "https://gsa.apple.com/grandslam/GsService2")!)
        request.httpMethod = "HEAD"
        request.timeoutInterval = 8
        do {
            _ = try await URLSession.shared.data(for: request)
            return .ok(nil)
        } catch {
            return .needsYou(.tryLater(String(localized: "No internet")), String(localized: "Check Wi-Fi or mobile data."))
        }
    }

    private func checkAppleSignIn() async -> State {
        let before = HelixHubClientInfo.osLabel
        await HelixHubClientInfo.refreshIfNeeded(force: true)
        if HelixHubClientInfo.appleSignInUnavailable {
            return .failed(String(localized: "Apple's sign-in isn't answering anyone right now. Try again in a little while."))
        }
        if HelixHubClientInfo.osLabel != before {
            return .fixed(String(localized: "Switched to what Apple accepts today"))
        }
        return .ok(nil)
    }

    private func checkSignInHelper() async -> State {
        do {
            _ = try await HelixHubAnisette.fetch(handler: nil)
            return .ok(HelixHubAnisette.currentSourceName)
        } catch {
            if HelixHubFailure.classify(error) == .appleBusy { return appleBusyState }
            do {
                _ = try await HelixHubAnisette.fetchFromAnotherSource(after: error)
                return .fixed(String(localized: "Moved to \(HelixHubAnisette.currentSourceName)"))
            } catch {
                if HelixHubFailure.classify(error) == .appleBusy { return appleBusyState }
                return .failed(String(localized: "None of the sign-in helpers answered. Try again in a few minutes."))
            }
        }
    }

    private var appleBusyState: State {
        let minutes = max(1, Int(((HelixHubAnisette.appleBusyWait ?? HelixHubAnisette.appleBusyPause) / 60).rounded(.up)))
        return .failed(String(localized: "Apple's sign-in service is busy. The helpers are fine. Try again in about \(minutes) min."))
    }

    private func checkPairingFile() -> State {
        if HelixHubPairing.hasPairingFile { return .ok(nil) }
        if HelixHubPairing.takeNewPairingFileIfAny(), HelixHubPairing.hasPairingFile {
            return .fixed(String(localized: "Found one Helix already had"))
        }
        return .needsYou(.chooseFile, String(localized: "Choose the pairing file for this iPhone."))
    }

    private func checkVPN() async -> State {
        if await HelixHubLoopback.check() { return .ok(HelixHubLoopback.activeTunnel?.name) }
        if HelixHubLoopback.activeTunnel != nil {
            return .needsYou(.connectVPN, String(localized: "The VPN is on but this iPhone isn't answering through it yet."))
        }
        return .needsYou(.connectVPN, String(localized: "Switch on WireGuard's Helix tunnel or LocalDevVPN."))
    }

    private func checkDevice() async -> State {
#if targetEnvironment(simulator)
        return .ok(nil)
#else
        if case .success = await isMinimuxerReady() { return .ok(nil) }
        // Not started, or started before the VPN was on: start the connection again with the pairing file.
        guard let pairing = PairingFileManager.shared.fetchPairingFile() else {
            return .needsYou(.chooseFile, String(localized: "Choose the pairing file for this iPhone."))
        }
        // Minimuxer reports any error while it starts as "invalid pairing", so the pairing file is only blamed when
        // it is refused again after a clean restart of the connection.
        for attempt in 0..<2 {
            if attempt > 0 {
                try? await minimuxerStop()
                try? await Task.sleep(nanoseconds: 1_500_000_000)
            }
            var refusal: String?
            do {
                try await AppBootManager.shared.startMinimuxer(pairingFile: pairing)
            } catch let error as MinimuxerError {
                if case .invalidPairing(_, let reason) = error { refusal = reason }
            } catch {}
            switch await isMinimuxerReady() {
            case .success:
                return .fixed(attempt == 0 ? String(localized: "Connected again") : String(localized: "Connected again after a fresh start"))
            case .failure(let error):
                switch error {
                case .invalidPairing(_, let reason):
                    refusal = refusal ?? reason
                case .noVPN, .invalidVPN, .noDevice, .notReachable, .noConnection:
                    return .needsYou(.connectVPN, String(localized: "This iPhone isn't answering through the VPN. Switch it off and on again."))
                default:
                    if attempt > 0 { return .failed(error.localizedDescription) }
                    HelixHubLog.note("Helper: connecting failed (\(error.localizedDescription)), starting the connection afresh")
                    continue
                }
            }
            HelixHubLog.note("Helper: pairing file not accepted (\(refusal ?? "no reason given"))\(attempt == 0 ? ", starting the connection afresh to be sure" : "")")
        }
        return .needsYou(.chooseFile, String(localized: "This iPhone didn't accept the pairing file, even after a fresh start. Close Helix fully (swipe it away), open it again with the VPN on and try once more. If it still says this, make a new pairing file with iloader or idevicepair."))
#endif
    }
}
