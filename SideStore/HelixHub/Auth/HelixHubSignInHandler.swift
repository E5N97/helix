//
//  HelixHubSignInHandler.swift
//  HelixHub
//
//  SideStore's sign-in flow with HelixHub's own sign-in screen. Everything else (two-factor codes, certificates,
//  device registration) is SideStore's own logic; its prompts are standard iOS alerts, shown over HelixHub.
//

import SwiftUI
import SideSign

@MainActor
final class HelixHubSignInForm: ObservableObject {
    @Published var appleID = ""
    @Published var password = ""
    @Published var isWorking = false
    @Published var status: String?
    @Published var errorText: String?

    var submit: () -> Void = {}
    var cancel: () -> Void = {}

    var canSubmit: Bool {
        !isWorking && appleID.contains("@") && !password.isEmpty
    }
}

final class HelixHubSignInHandler: SignInFlowHandler {
    private weak var presenter: UIViewController?
    @MainActor private var sheet: UIViewController?
    @MainActor private lazy var form = HelixHubSignInForm()
    @MainActor private var pending: CheckedContinuation<(String, String), Error>?
    private var statusObserver: NSObjectProtocol?
    /// Set before an automatic sign-in (Apple ended this device's session): the first time the flow asks for the
    /// Apple ID and password, the saved ones are used without waiting for a tap. A wrong password or a code still
    /// shows on the sheet as usual.
    @MainActor static var useSavedPasswordOnce = false

    override init(presentingViewController: UIViewController?) {
        self.presenter = presentingViewController
        super.init(presentingViewController: presentingViewController)
    }

    @MainActor
    override func credentials() async throws -> (String, String) {
        guard let presenter else { throw OperationError.notAuthenticated }

        if sheet == nil {
            form.appleID = form.appleID.isEmpty ? (AuthManager.shared.currentAppleID ?? "") : form.appleID
            form.submit = { [weak self] in
                guard let self, let pending = self.pending, self.form.canSubmit else { return }
                self.pending = nil
                self.form.isWorking = true
                self.form.errorText = nil
                self.form.status = String(localized: "Signing in…")
                pending.resume(returning: (self.form.appleID.trimmingCharacters(in: .whitespacesAndNewlines), self.form.password))
            }
            form.cancel = { [weak self] in
                guard let self else { return }
                let pending = self.pending
                self.pending = nil
                self.dismissSheet()
                pending?.resume(throwing: OperationError.cancelled)
            }
            let host = HelixHubHostingController(rootView: HelixHubSignInView(form: form))
            host.isModalInPresentation = true
            host.view.backgroundColor = .clear
            host.modalPresentationStyle = .formSheet
            sheet = host
            presenter.present(host, animated: true)
            // HelixHub's automatic retries say what they're doing on the sheet.
            statusObserver = NotificationCenter.default.addObserver(forName: HelixHubSignInRecovery.statusNotification, object: nil, queue: .main) { [weak self] note in
                guard let text = note.object as? String else { return }
                MainActor.assumeIsolated { if self?.form.isWorking == true { self?.form.status = text } }
            }
        }

        if Self.useSavedPasswordOnce {
            Self.useSavedPasswordOnce = false
            if let appleID = AuthManager.shared.currentAppleID, appleID.contains("@"),
               let password = AuthManager.shared.password, !password.isEmpty {
                form.appleID = appleID
                form.password = password
                form.isWorking = true
                form.errorText = nil
                form.status = String(localized: "Signing in again on this device…")
                HelixHubLog.note("Signing in again with the saved Apple Account")
                return (appleID, password)
            }
        }
        form.isWorking = false
        form.status = nil
        return try await withCheckedThrowingContinuation { pending = $0 }
    }

    @MainActor
    override func handleSignInResult(_ result: Result<(ALTAccount, ALTAppleAPISession), Error>) async {
        switch result {
        case .success:
            form.errorText = nil
            form.status = String(localized: "Setting up your account…")
        case .failure(let error):
            form.isWorking = false
            form.status = nil
            // Only a wrong password needs typing again; for anything else, keep it so "Sign in" is one tap.
            if HelixHubFailure.classify(error) == .account { form.password = "" }
            form.errorText = HelixHubMessages.describe(error).message
        }
    }

    /// SideStore shows a "how to" screen after signing in. HelixHub's home already says what to do next.
    @MainActor
    override func resolvePostAuth() async {}

    @MainActor private var connectionRetries = 0

    /// Registering this iPhone needs the VPN. Instead of SideStore's alert, HelixHub fixes what it can (starts
    /// em_proxy for WireGuard, restarts the connection) and retries by itself; if the VPN is simply off, it shows
    /// "Connect the VPN" and carries on once it connects.
    @MainActor
    override func resolveDeviceRegistrationErrors(_ error: Error) async -> ProvisioningErrorDecision {
        guard HelixHubLoopback.isConnectionError(error), connectionRetries < 3 else {
            return await super.resolveDeviceRegistrationErrors(error)
        }
        connectionRetries += 1
        form.status = String(localized: "Connecting to this iPhone…")
        HelixHubLog.note("Device registration couldn't reach the device (\(HelixHubAnisette.short(error))); fixing")
        if await HelixHubDoctor.shared.run([.vpn, .device], visible: false) == nil { return .retry }
        guard await HelixHubModel.shared.presentVPNSetup() else { return .cancel }
        form.status = String(localized: "Connecting to this iPhone…")
        _ = await HelixHubDoctor.shared.run([.device], visible: false)
        return .retry
    }

    @MainActor
    override func resolveTeam(_ teams: [ALTTeam]) async throws -> ALTTeam {
        if teams.count == 1, let only = teams.first { return only }
        guard let anchor = sheet ?? presenter else { throw OperationError.notAuthenticated }
        return try await withCheckedThrowingContinuation { continuation in
            let alert = UIAlertController(title: String(localized: "Which team?"),
                                          message: String(localized: "Your Apple Account is in more than one developer team. Pick the one to sign apps with."),
                                          preferredStyle: .alert)
            for team in teams {
                alert.addAction(UIAlertAction(title: team.name, style: .default) { _ in continuation.resume(returning: team) })
            }
            alert.addAction(UIAlertAction(title: String(localized: "Cancel"), style: .cancel) { _ in
                continuation.resume(throwing: OperationError.cancelled)
            })
            anchor.present(alert, animated: true)
        }
    }

    @MainActor
    override func complete() async {
        await super.complete()
        dismissSheet()
    }

    @MainActor
    private func dismissSheet() {
        if let statusObserver { NotificationCenter.default.removeObserver(statusObserver); self.statusObserver = nil }
        guard let sheet else { return }
        self.sheet = nil
        sheet.presentingViewController?.dismiss(animated: true)
    }
}
