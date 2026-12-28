//
//  HelixHubPairing.swift
//  HelixHub
//
//  One pairing file for both Helix and HelixHub. Helix's built-in JIT keeps one, iloader may have put one where
//  SideStore looks, and either can be used by the other, so the user never imports it twice.
//

import Foundation

enum HelixHubPairing {
    /// Helix's built-in JIT pairing file, in Helix's own container.
    static var helixPairingFile: URL? {
        HelixHubHost.helixHome?.appendingPathComponent("Library/Helix/JIT/pairingFile.plist")
    }

    /// Helix's Documents folder, where a pairing file dropped from a computer (idevicepair, Finder) lands.
    static var helixDocuments: URL? {
        HelixHubHost.helixHome?.appendingPathComponent("Documents", isDirectory: true)
    }

    /// Picks up a pairing file before SideStore's boot reads it: Helix's built-in JIT one, or one dropped at the
    /// top of Helix's Documents folder. Taken when HelixHub has none, or when the found one is newer than
    /// HelixHub's (the iPhone was paired again). It goes in under SideStore's legacy file name, which SideStore's
    /// own migration sorts into the right place.
    static func adoptFromHelixIfNeeded() {
        let fm = FileManager.default
        let manager = PairingFileManager.shared
        let documents = fm.documentsDirectory
        let legacy = documents.appendingPathComponent(AppConstants.Pairing.legacyPairingFileName)
        guard !fm.fileExists(atPath: legacy.path) else { return }

        let current = [manager.pairingFileURL(for: .lockdown), manager.pairingFileURL(for: .rppairing)]
            .filter { fm.fileExists(atPath: $0.path) }
        let currentDate = current.compactMap(modified).max()
        let currentContents = Set(current.compactMap { try? Data(contentsOf: $0) })

        guard let (source, data) = candidates()
            .compactMap({ url -> (URL, Data, Date)? in
                guard let data = try? Data(contentsOf: url), isPairingFile(data), let date = modified(url) else { return nil }
                return (url, data, date)
            })
            .filter({ currentDate == nil || $0.2 > currentDate! })
            .max(by: { $0.2 < $1.2 })
            .map({ ($0.0, $0.1) }),
              !currentContents.contains(data) else { return }
        do {
            try fm.createDirectory(at: documents, withIntermediateDirectories: true)
            try data.write(to: legacy, options: .atomic)
            UserDefaults.standard.isPairingReset = false
            HelixHubLog.note("Using the pairing file from \(source.lastPathComponent)")
        } catch {
            HelixHubLog.note("Couldn't copy the pairing file: \(error.localizedDescription)")
        }
    }

    /// Where a pairing file might be: Helix's JIT one, then anything that looks like one at the top of Helix's
    /// Documents folder.
    private static func candidates() -> [URL] {
        var urls: [URL] = []
        if let jit = helixPairingFile { urls.append(jit) }
        if let docs = helixDocuments,
           let items = try? FileManager.default.contentsOfDirectory(at: docs, includingPropertiesForKeys: [.contentModificationDateKey]) {
            urls += items.filter {
                let ext = $0.pathExtension.lowercased()
                return ext == "mobiledevicepairing" || ext == "mobiledevicepair"
                    || (ext == "plist" && $0.lastPathComponent.localizedCaseInsensitiveContains("pair"))
            }
        }
        return urls
    }

    private static func modified(_ url: URL) -> Date? {
        (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
    }

    /// Gives Helix's built-in JIT the pairing file HelixHub has, when Helix has none.
    static func shareWithHelixIfNeeded() {
        guard let target = helixPairingFile, !FileManager.default.fileExists(atPath: target.path),
              let content = PairingFileManager.shared.fetchPairingFile(for: .lockdown),
              let data = content.data(using: .utf8), isPairingFile(data) else { return }
        do {
            try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: target, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            HelixHubLog.note("Shared the pairing file with Helix's built-in JIT")
        } catch {
            HelixHubLog.note("Couldn't share the pairing file with Helix: \(error.localizedDescription)")
        }
    }

    static var hasPairingFile: Bool { PairingFileManager.shared.hasPairingFile() }

    private static func isPairingFile(_ data: Data) -> Bool {
        let plist = (try? PropertyListSerialization.propertyList(from: data, format: nil)) as? [String: Any]
        return plist?["DeviceCertificate"] != nil || plist?["HostCertificate"] != nil
    }
}

extension HelixHubPairing {
    /// For when HelixHub is already running: picks up a newly dropped pairing file and moves it into place.
    /// Returns true when a new one was taken.
    @discardableResult
    static func takeNewPairingFileIfAny() -> Bool {
        let legacy = FileManager.default.documentsDirectory.appendingPathComponent(AppConstants.Pairing.legacyPairingFileName)
        adoptFromHelixIfNeeded()
        guard FileManager.default.fileExists(atPath: legacy.path) else { return false }
        PairingFileManager.shared.migratePairingFilesIfNeeded()
        return true
    }
}
