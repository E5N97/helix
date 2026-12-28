//
//  HelixHubOffload.swift
//  HelixHub
//
//  Offloading, like SideStore's "deactivate": the app comes off the iPhone with its data backed up, which frees
//  its app slot, and "Turn on" puts it back with its data. This is SideStore's own pipeline (AppManager.deactivate
//  and .activate): for the backup it briefly installs SideBackup under the app's name, which opens for a moment
//  and comes straight back. Helix itself can't be offloaded.
//

import SwiftUI
import CoreData

extension HelixHubModel {
    /// Controller / keyboard: X (or O) on an app opens what holding it does.
    func showOptions(_ row: AppRow) {
        guard !row.isHelix, let presenter = topPresenter() else { return }
        let sheet = UIAlertController(title: row.name, message: HelixHubTime.leftText(row.expiration), preferredStyle: .actionSheet)
        sheet.addAction(UIAlertAction(title: String(localized: "Refresh"), style: .default) { [weak self] _ in self?.refresh(appID: row.id) })
        sheet.addAction(UIAlertAction(title: String(localized: "Offload (keeps its data)"), style: .default) { [weak self] _ in self?.confirmOffload(row) })
        sheet.addAction(UIAlertAction(title: String(localized: "Remove from iPhone"), style: .destructive) { [weak self] _ in self?.confirmRemoveFromIPhone(row) })
        sheet.addAction(UIAlertAction(title: String(localized: "Cancel"), style: .cancel))
        present(sheet, from: presenter)
    }

    func showOffloadedOptions(_ row: AppRow) {
        guard let presenter = topPresenter() else { return }
        let sheet = UIAlertController(title: row.name, message: String(localized: "Offloaded · its data is kept"), preferredStyle: .actionSheet)
        sheet.addAction(UIAlertAction(title: String(localized: "Turn on"), style: .default) { [weak self] _ in self?.turnOn(row) })
        sheet.addAction(UIAlertAction(title: String(localized: "Remove for good"), style: .destructive) { [weak self] _ in self?.confirmForget(row) })
        sheet.addAction(UIAlertAction(title: String(localized: "Cancel"), style: .cancel))
        present(sheet, from: presenter)
    }

    func confirmOffload(_ row: AppRow) {
        guard !row.isHelix, let presenter = topPresenter() else { return }
        let alert = UIAlertController(
            title: String(localized: "Offload \(row.name)?"),
            message: String(localized: "It comes off your Home Screen and frees its app slot. Its data is backed up first: a helper called SideBackup opens for a moment, then you're back here. Turn it on again any time."),
            preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: String(localized: "Cancel"), style: .cancel))
        let offload = UIAlertAction(title: String(localized: "Offload"), style: .default) { [weak self] _ in self?.offload(row) }
        alert.addAction(offload)
        alert.preferredAction = offload
        presenter.present(alert, animated: true)
    }

    private func offload(_ row: AppRow) {
        guard !isWorking, let app = record(row.id), let presenter = topPresenter() else { return }
        phase = .working(String(localized: "Offloading \(row.name)…"))
        let bundleID = app.bundleIdentifier
        Task {
            guard await readyForDevice() else { return }
            AppManager.shared.deactivate(app, presentingViewController: presenter) { [weak self] result in
                Task { @MainActor in
                    guard let self else { return }
                    self.reload()
                    switch result {
                    case .success:
                        self.phase = .done(String(localized: "\(row.name) offloaded · 1 app slot free"))
                        UINotificationFeedbackGenerator().notificationOccurred(.success)
                    case .failure(let error):
                        // Offloading swaps the app for SideBackup first. If it stopped part way, the app is still
                        // HelixHub's (not offloaded) but SideBackup sits in its place: put the real app back. Its data
                        // stayed on the iPhone, since SideBackup uses the same app ID.
                        if self.record(row.id)?.isActive == true, !(error is CancellationError) {
                            HelixHubLog.note("Offloading \(row.name) failed (\(HelixHubAnisette.short(error))); putting the app back")
                            self.phase = .idle
                            self.refresh(appID: bundleID)
                        } else {
                            self.fail(error, title: String(localized: "Couldn't offload \(row.name)"))
                        }
                    }
                }
            }
        }
    }

    /// Puts an offloaded app back, with its data. Needs a free app slot.
    func turnOn(_ row: AppRow) {
        guard !isWorking, let app = record(row.id), let presenter = topPresenter() else { return }
        if let slots = appSlots, slots.free == 0 {
            phase = .failed(HelixHubMessage(title: String(localized: "All \(slots.limit) app slots are in use"),
                                            message: String(localized: "Helix uses one. Offload or remove another app first (hold it under Also kept running)."),
                                            fix: .none))
            return
        }
        phase = .working(String(localized: "Turning on \(row.name)…"))
        Task {
            guard await readyForDevice() else { return }
            AppManager.shared.activate(app, presentingViewController: presenter) { [weak self] result in
                Task { @MainActor in
                    guard let self else { return }
                    self.reload()
                    self.refreshAppIDUsage()
                    switch result {
                    case .success:
                        self.phase = .done(String(localized: "\(row.name) is back on your Home Screen"))
                        UINotificationFeedbackGenerator().notificationOccurred(.success)
                    case .failure(let error):
                        self.fail(error, title: String(localized: "Couldn't turn on \(row.name)"))
                    }
                }
            }
        }
    }

    func confirmForget(_ row: AppRow) {
        guard let presenter = topPresenter() else { return }
        let alert = UIAlertController(title: String(localized: "Remove \(row.name) for good?"),
                                      message: String(localized: "Its backed-up data is deleted too."),
                                      preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: String(localized: "Cancel"), style: .cancel))
        alert.addAction(UIAlertAction(title: String(localized: "Remove"), style: .destructive) { [weak self] _ in
            guard let self, let app = self.record(row.id) else { return }
            AppManager.shared.removeDeactivatedApp(app) { result in
                Task { @MainActor in
                    if case .failure(let error) = result, let objectID = self.record(row.id)?.objectID {
                        HelixHubLog.note("SideStore couldn't remove \(row.name) (\(error.localizedDescription)); forgetting it")
                        await self.forgetRecord(objectID)
                    }
                    self.reload()
                    self.phase = .done(String(localized: "\(row.name) removed"))
                }
            }
        })
        presenter.present(alert, animated: true)
    }

    /// Deletes an app's record from HelixHub's database.
    func forgetRecord(_ objectID: NSManagedObjectID) async {
        let background = DatabaseManager.shared.persistentContainer.newBackgroundContext()
        await background.perform {
            if let app = try? background.existingObject(with: objectID) { background.delete(app) }
            try? background.save()
        }
    }

    // MARK: Helpers

    private func record(_ bundleID: String) -> InstalledApp? {
        InstalledApp.first(satisfying: NSPredicate(format: "%K == %@", #keyPath(InstalledApp.bundleIdentifier), bundleID),
                           in: DatabaseManager.shared.viewContext)
    }

    /// The VPN and the connection to the iPhone, which offloading and turning on both need.
    private func readyForDevice() async -> Bool {
        if let need = await HelixHubDoctor.shared.run([.vpn, .device], visible: false) {
            if need == .connectVPN, await presentVPNSetup() { return true }
            show(need)
            return false
        }
        return true
    }

    private func present(_ sheet: UIAlertController, from presenter: UIViewController) {
        if let popover = sheet.popoverPresentationController {
            popover.sourceView = presenter.view
            popover.sourceRect = CGRect(x: presenter.view.bounds.midX, y: presenter.view.bounds.midY, width: 1, height: 1)
            popover.permittedArrowDirections = []
        }
        presenter.present(sheet, animated: true)
    }
}
