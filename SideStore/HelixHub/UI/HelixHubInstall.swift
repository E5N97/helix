//
//  HelixHubInstall.swift
//  HelixHub
//
//  Installing an app as its own app on the Home Screen (an .ipa from Files, or an app from a source), the
//  Apple Account's app slots that uses, and the recommended sources. Installing goes through SideStore's own
//  pipeline (AppManager.install), so App IDs, extensions and the free-account app limit work as they do there.
//

import SwiftUI
import UniformTypeIdentifiers

extension HelixHubModel {
    // MARK: - App slots

    /// Free Apple Accounts can keep 3 apps signed at a time; Helix (with HelixHub inside) is one of them.
    struct AppSlots: Equatable {
        let used: Int
        let limit: Int
        var free: Int { max(0, limit - used) }
    }

    /// Helix always holds one; every other app HelixHub keeps signed with the free account holds its own. Nil for
    /// paid accounts, which have no limit. (The removed standalone SideStore never counts: see
    /// retireStandaloneSideStore.)
    var appSlots: AppSlots? {
        guard !UserDefaults.standard.isAppLimitDisabled, let limit = UserDefaults.standard.activeAppsLimit else { return nil }
        let others = InstalledApp.fetchActiveApps(in: DatabaseManager.shared.viewContext)
            .filter { $0.bundleIdentifier != StoreApp.altstoreAppID && HelixHubHost.looksAfter($0.bundleIdentifier) }
            .filter { ($0.team?.type ?? .unknown) == .free }
        return AppSlots(used: 1 + others.map(\.requiredActiveSlots).reduce(0, +), limit: limit)
    }

    /// HelixHub replaces the standalone SideStore app, so its record (in the database the two share) stops
    /// holding a slot: marked inactive, nothing on the iPhone touched. Without this SideStore would think only
    /// one slot is left and ask to "deactivate" it, which installs its SideBackup app.
    static func retireStandaloneSideStore() {
        let context = DatabaseManager.shared.persistentContainer.newBackgroundContext()
        context.perform {
            let predicate = NSPredicate(format: "%K == %@ AND %K == YES",
                                        #keyPath(InstalledApp.bundleIdentifier), HelixHubHost.standaloneSideStoreID,
                                        #keyPath(InstalledApp.isActive))
            let records = InstalledApp.all(satisfying: predicate, in: context).filter { $0.bundleIdentifier != StoreApp.altstoreAppID }
            guard !records.isEmpty else { return }
            records.forEach { $0.isActive = false }
            do {
                try context.save()
                HelixHubLog.note("Stopped counting the standalone SideStore app's slot")
            } catch {
                HelixHubLog.note("Couldn't update the standalone SideStore record: \(error.localizedDescription)")
            }
        }
    }

    /// Takes an app HelixHub installed off the iPhone (with its profiles) and stops keeping it signed, which
    /// frees its slot. Asks first. Not SideStore's "deactivate": that backs the app up by installing SideBackup.
    func confirmRemoveFromIPhone(_ row: AppRow) {
        guard !row.isHelix, let presenter = topPresenter() else { return }
        let alert = UIAlertController(title: String(localized: "Remove \(row.name) from this iPhone?"),
                                      message: String(localized: "It's deleted with its data, and its app slot is free again. You can install it again later."),
                                      preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: String(localized: "Cancel"), style: .cancel))
        alert.addAction(UIAlertAction(title: String(localized: "Remove"), style: .destructive) { [weak self] _ in
            self?.removeFromIPhone(row)
        })
        presenter.present(alert, animated: true)
    }

    private func removeFromIPhone(_ row: AppRow) {
        let context = DatabaseManager.shared.viewContext
        guard let app = InstalledApp.first(satisfying: NSPredicate(format: "%K == %@", #keyPath(InstalledApp.bundleIdentifier), row.id), in: context) else { return }
        let ids = [app.resignedBundleIdentifier] + app.appExtensions.map(\.resignedBundleIdentifier)
        let objectID = app.objectID
        phase = .working(String(localized: "Removing \(row.name)…"))
        Task {
            if let need = await HelixHubDoctor.shared.run([.vpn, .device], visible: false) {
                show(need)
                return
            }
            do {
                try await removeApp(ids[0])
                for id in ids { try? await removeProvisioningProfile(id) }
                // Gone from the iPhone, so gone from HelixHub too (not "offloaded": there's nothing to turn back on).
                await forgetRecord(objectID)
                reload()
                phase = .done(String(localized: "\(row.name) removed"))
            } catch {
                fail(error, title: String(localized: "Couldn't remove \(row.name)"))
            }
        }
    }

    // MARK: - Installing

    /// Picks an .ipa in Files. UIKit's picker, so it doesn't fight SwiftUI's picker for the pairing file.
    func chooseIPA() {
        guard let presenter = topPresenter() else { return }
        let types = UTType.types(tag: "ipa", tagClass: .filenameExtension, conformingTo: nil)
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: types.isEmpty ? [.data] : types, asCopy: true)
        HelixHubDocumentPicker.shared.onPick = { [weak self] url in
            let name = url.deletingPathExtension().lastPathComponent
            self?.chooseWhereToInstall(name: name,
                                       inHelix: { self?.sendToHelix(url) },
                                       ownApp: { self?.install(.url(url), name: name) })
        }
        picker.delegate = HelixHubDocumentPicker.shared
        presenter.present(picker, animated: true)
    }

    /// "Get" on an app from a source: asks where it goes.
    func get(_ row: StoreRow) {
        chooseWhereToInstall(name: row.name,
                             inHelix: row.downloadURL == nil ? nil : { [weak self] in self?.addToHelix(row) },
                             ownApp: { [weak self] in self?.installAsOwnApp(row) })
    }

    /// Every install asks: play it inside Helix (no app slot), or put it on the Home Screen as its own app (one of
    /// the free account's slots, if one is free).
    func chooseWhereToInstall(name: String, inHelix: (() -> Void)?, ownApp: @escaping () -> Void) {
        guard let presenter = topPresenter() else { return }
        let slots = appSlots
        var message = String(localized: "Inside Helix it plays from Helix's library and doesn't use an app slot.")
        if let slots {
            message += " " + (slots.free == 0
                ? String(localized: "All \(slots.limit) app slots are in use, so it can't go on your Home Screen right now.")
                : (slots.free == 1 ? String(localized: "As its own app it goes on your Home Screen and uses 1 of your \(slots.limit) app slots (1 free).")
                                   : String(localized: "As its own app it goes on your Home Screen and uses 1 of your \(slots.limit) app slots (\(slots.free) free).")))
        } else {
            message += " " + String(localized: "As its own app it goes on your Home Screen.")
        }
        let sheet = UIAlertController(title: String(localized: "Install \(name)"), message: message, preferredStyle: .actionSheet)
        if let inHelix {
            sheet.addAction(UIAlertAction(title: String(localized: "Play inside Helix"), style: .default) { _ in inHelix() })
        }
        let ownAppAction = UIAlertAction(title: String(localized: "Install as its own app"), style: .default) { _ in ownApp() }
        ownAppAction.isEnabled = (slots?.free ?? 1) > 0
        sheet.addAction(ownAppAction)
        sheet.addAction(UIAlertAction(title: String(localized: "Cancel"), style: .cancel))
        if let popover = sheet.popoverPresentationController {
            popover.sourceView = presenter.view
            popover.sourceRect = CGRect(x: presenter.view.bounds.midX, y: presenter.view.bounds.midY, width: 1, height: 1)
            popover.permittedArrowDirections = []
        }
        presenter.present(sheet, animated: true)
    }

    /// An .ipa from Files, for Helix's library: dropped into Helix's "To Install" folder, which Helix installs from
    /// as soon as it's back.
    func sendToHelix(_ file: URL) {
        guard let docs = HelixHubPairing.helixDocuments else { return }
        let fm = FileManager.default
        let inbox = docs.appendingPathComponent("To Install", isDirectory: true)
        do {
            try fm.createDirectory(at: inbox, withIntermediateDirectories: true)
            var target = inbox.appendingPathComponent(file.lastPathComponent)
            var n = 2
            while fm.fileExists(atPath: target.path) {
                target = inbox.appendingPathComponent("\(file.deletingPathExtension().lastPathComponent) \(n).\(file.pathExtension)")
                n += 1
            }
            try fm.copyItem(at: file, to: target)
            // Helix skips files changed in the last few seconds (still copying); this one is complete.
            try? fm.setAttributes([.modificationDate: Date().addingTimeInterval(-30)], ofItemAtPath: target.path)
            HelixHubHost.returnToHelix()
        } catch {
            fail(error, title: String(localized: "Couldn't hand that to Helix"))
        }
    }

    /// Installs an app from a source as its own app, not inside Helix.
    func installAsOwnApp(_ row: StoreRow) {
        let context = DatabaseManager.shared.viewContext
        guard let app = StoreApp.first(satisfying: NSPredicate(format: "%K == %@", #keyPath(StoreApp.bundleIdentifier), row.id), in: context) else { return }
        install(.app(app), name: row.name)
    }

    private func install(_ target: AppManager.InstallTarget, name: String) {
        guard !isWorking else { return }
        if let slots = appSlots, slots.free == 0 {
            phase = .failed(HelixHubMessage(title: String(localized: "All \(slots.limit) app slots are in use"),
                                            message: String(localized: "Helix uses one. Offload or remove another app first (hold it under Also kept running), or play this one inside Helix instead."),
                                            fix: .none))
            return
        }
        Task {
            // Signing an app needs the same things refreshing does: check (and fix) them first.
            phase = .working(String(localized: "Getting ready…"))
            if let need = await HelixHubDoctor.shared.run(HelixHubDoctor.beforeRefresh, visible: false) {
                if need == .connectVPN, await presentVPNSetup() {} else {
                    show(need)
                    return
                }
            }
            phase = .working(String(localized: "Installing \(name)…"))
            progress = 0
            let group = AppManager.shared.install(target, presentingViewController: topPresenter()) { [weak self] result in
                Task { @MainActor in
                    guard let self else { return }
                    self.progress = nil
                    switch result {
                    case .success(let installed):
                        self.reload()
                        self.refreshAppIDUsage()
                        let installedName = installed.managedObjectContext?.performAndWait { installed.name } ?? name
                        self.phase = .done(String(localized: "\(installedName) is on your Home Screen"))
                    case .failure(let error) where error is CancellationError:
                        self.phase = .idle
                    case .failure(let error):
                        if case OperationError.cancelled = error { self.phase = .idle; return }
                        self.fail(error, title: String(localized: "Couldn't install \(name)"))
                    }
                }
            }
            observeProgress(group.progress)
        }
    }

    // MARK: - Recommended sources

    struct RecommendedSource: Identifiable {
        let name: String
        let detail: String
        let icon: String
        let tint: Color
        let url: URL
        var id: String { url.absoluteString }
    }

    /// Checked to load (December 2026). Helix's own source isn't here on purpose: its Helix doesn't have HelixHub
    /// inside, so installing it from HelixHub would replace this one.
    static let recommendedSources: [RecommendedSource] = [
        RecommendedSource(name: "SideStore Team Picks", detail: String(localized: "PPSSPP, RetroArch, iSH and more, picked by SideStore."),
                          icon: "star.fill", tint: HelixHubStained.amber, url: URL(string: "https://community-apps.sidestore.io/sidecommunity.json")!),
        RecommendedSource(name: "Delta", detail: String(localized: "The Delta emulator (Nintendo consoles) and Clip, from AltStore."),
                          icon: "gamecontroller.fill", tint: HelixHubStained.rose, url: URL(string: "https://apps.altstore.io")!),
        RecommendedSource(name: "Provenance", detail: String(localized: "Multi-system emulator for classic consoles."),
                          icon: "arcade.stick", tint: HelixHubStained.emerald, url: URL(string: "https://provenance-emu.com/apps.json")!),
        RecommendedSource(name: "DolphiniOS", detail: String(localized: "GameCube and Wii emulator. Needs JIT."),
                          icon: "opticaldisc.fill", tint: HelixHubStained.sapphire, url: URL(string: "https://altstore.oatmealdome.me")!),
        RecommendedSource(name: "UTM", detail: String(localized: "Virtual machines: run other operating systems."),
                          icon: "desktopcomputer", tint: HelixHubStained.teal, url: URL(string: "https://alt.getutm.app")!),
        RecommendedSource(name: "Amethyst", detail: String(localized: "Minecraft: Java Edition launcher. Needs JIT."),
                          icon: "cube.fill", tint: HelixHubStained.amethyst, url: URL(string: "https://alt.crystall1ne.dev")!),
        RecommendedSource(name: "StikDebug", detail: String(localized: "Turns on JIT for apps outside Helix."),
                          icon: "bolt.fill", tint: HelixHubStained.amber, url: URL(string: "https://stikdebug.xyz/index.json")!),
        RecommendedSource(name: "Quantum Source", detail: String(localized: "A big community collection of emulators and tools."),
                          icon: "square.stack.3d.up.fill", tint: HelixHubStained.rose, url: URL(string: "https://quarksources.github.io/dist/quantumsource.min.json")!),
    ]

    /// Same link, whatever the spelling (http or https, a slash at the end).
    static func sourceKey(_ url: URL) -> String {
        var key = (url.host ?? "") + url.path
        while key.hasSuffix("/") { key.removeLast() }
        return key.lowercased()
    }

    func isAdded(_ source: RecommendedSource) -> Bool { sourceKeys.contains(Self.sourceKey(source.url)) }
}

/// Keeps the document picker's delegate alive while it's open.
final class HelixHubDocumentPicker: NSObject, UIDocumentPickerDelegate {
    static let shared = HelixHubDocumentPicker()
    var onPick: ((URL) -> Void)?

    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        guard let url = urls.first else { return }
        let pick = onPick
        onPick = nil
        Task { @MainActor in pick?(url) }
    }

    func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) { onPick = nil }
}
