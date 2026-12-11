//
//  HelixBackup.swift
//  Helix
//
//  Per-app data backup and restore: a container folder to a zip (shared through
//  the share sheet) and back.
//

import UIKit
import HelixCore

enum HelixBackup {
    enum Failure: LocalizedError {
        case noContainer, zipFailed, emptyArchive, unreadable, unsafe
        var errorDescription: String? {
            switch self {
            case .noContainer: String(localized: "This app has no data folder yet. Open it once first.")
            case .zipFailed: String(localized: "Couldn't create the backup.")
            case .emptyArchive: String(localized: "That file doesn't contain app data.")
            case .unreadable: String(localized: "That backup couldn't be read completely, so nothing was restored. It may be damaged or still downloading.")
            case .unsafe: String(localized: "That file tries to put data outside the app's folder, so Helix didn't restore it.")
            }
        }
    }

    /// The app's data folder, wherever LiveContainer keeps it (its own data, or the shared App Group folder).
    static func folder(for container: LCContainer) -> URL {
        container.containerURL
    }

    /// Zips the container into a temporary file named after the app and date.
    static func backup(container: LCContainer, appName: String) throws -> URL {
        let src = folder(for: container)
        guard FileManager.default.fileExists(atPath: src.path) else { throw Failure.noContainer }
        var result: URL?
        var coordError: NSError?
        NSFileCoordinator().coordinate(readingItemAt: src, options: .forUploading, error: &coordError) { zipped in
            let stamp = ISO8601DateFormatter().string(from: Date()).prefix(10)
            let dest = FileManager.default.temporaryDirectory
                .appendingPathComponent("\(appName) data \(stamp).zip")
            try? FileManager.default.removeItem(at: dest)
            if (try? FileManager.default.copyItem(at: zipped, to: dest)) != nil { result = dest }
        }
        if let coordError { throw coordError }
        guard let result else { throw Failure.zipFailed }
        return result
    }

    /// Replaces the container's contents with the backup's: all of it or none of it, after a safety copy.
    static func restore(zip: URL, into container: LCContainer) throws {
        let fm = FileManager.default
        let temp = fm.temporaryDirectory.appendingPathComponent("helix-restore-\(UUID().uuidString)")
        try fm.createDirectory(at: temp, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: temp) }

        let scoped = zip.startAccessingSecurityScopedResource()
        defer { if scoped { zip.stopAccessingSecurityScopedResource() } }
        switch helix_extract(zip.path, temp.path, Progress()) {
        case 0: break
        case 2: throw Failure.unsafe
        default: throw Failure.unreadable
        }

        // A backup holds the container folder itself; accept a bare folder's contents too.
        var items = try fm.contentsOfDirectory(at: temp, includingPropertiesForKeys: nil)
            .filter { $0.lastPathComponent != "__MACOSX" }
        if items.count == 1, (try? items[0].resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true {
            items = try fm.contentsOfDirectory(at: items[0], includingPropertiesForKeys: nil)
        }
        guard !items.isEmpty else { throw Failure.emptyArchive }

        try HelixSnapshots.takeSafetyCopy(container)
        try HelixDataSwap.replaceContents(of: folder(for: container), with: items, move: true)
    }

    /// Setting: back up an app's data before an update replaces it (on by default).
    static var autoBackupEnabled: Bool {
        get { UserDefaults.standard.object(forKey: "helix.autoBackup") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "helix.autoBackup") }
    }

    /// Where automatic backups go: Documents/Backups/<app>/, newest three kept.
    static func backupsFolder(for appName: String) -> URL {
        let safe = appName.replacingOccurrences(of: "/", with: "-")
        return LCPath.docPath.appendingPathComponent("Backups").appendingPathComponent(safe)
    }

    /// Copies every data folder of the app that is about to be replaced (an instant snapshot, see Save history).
    static func autoBackup(app: HelixGame) {
        guard autoBackupEnabled else { return }
        for container in app.containers { HelixSnapshots.take(container, kind: .update) }
    }

    static func share(_ url: URL) {
        guard let scene = UIApplication.shared.connectedScenes.first as? UIWindowScene,
              var top = scene.windows.first(where: \.isKeyWindow)?.rootViewController else { return }
        while let presented = top.presentedViewController { top = presented }
        let vc = UIActivityViewController(activityItems: [url], applicationActivities: nil)
        vc.popoverPresentationController?.sourceView = top.view
        vc.popoverPresentationController?.sourceRect = CGRect(x: top.view.bounds.midX, y: top.view.bounds.midY, width: 0, height: 0)
        top.present(vc, animated: true)
    }
}
