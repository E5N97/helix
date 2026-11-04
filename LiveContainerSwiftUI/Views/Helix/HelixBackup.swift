//
//  HelixBackup.swift
//  Helix
//
//  Per-app data backup and restore: a container folder to a zip (shared through
//  the share sheet) and back.
//

import UIKit

enum HelixBackup {
    enum Failure: LocalizedError {
        case noContainer, zipFailed, emptyArchive
        var errorDescription: String? {
            switch self {
            case .noContainer: "This app has no data folder yet. Open it once first."
            case .zipFailed: "Couldn't create the backup."
            case .emptyArchive: "That file doesn't contain app data."
            }
        }
    }

    static func folder(for container: LCContainer) -> URL {
        LCPath.dataPath.appendingPathComponent(container.folderName)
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

    /// Replaces the container's contents with the backup's.
    static func restore(zip: URL, into container: LCContainer) throws {
        let fm = FileManager.default
        let temp = fm.temporaryDirectory.appendingPathComponent("helix-restore-\(UUID().uuidString)")
        try fm.createDirectory(at: temp, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: temp) }

        let scoped = zip.startAccessingSecurityScopedResource()
        defer { if scoped { zip.stopAccessingSecurityScopedResource() } }
        let status = extract(zip.path, temp.path, Progress())
        guard status == 0 else { throw Failure.emptyArchive }

        // A backup holds the container folder itself; accept a bare folder's contents too.
        var items = try fm.contentsOfDirectory(at: temp, includingPropertiesForKeys: nil)
            .filter { $0.lastPathComponent != "__MACOSX" }
        if items.count == 1, (try? items[0].resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true {
            items = try fm.contentsOfDirectory(at: items[0], includingPropertiesForKeys: nil)
        }
        guard !items.isEmpty else { throw Failure.emptyArchive }

        let dest = folder(for: container)
        try fm.createDirectory(at: dest, withIntermediateDirectories: true)
        for old in try fm.contentsOfDirectory(at: dest, includingPropertiesForKeys: nil) {
            // keep the container's own bookkeeping file
            if old.lastPathComponent == "LCContainerInfo.plist" { continue }
            try fm.removeItem(at: old)
        }
        for item in items where item.lastPathComponent != "LCContainerInfo.plist" {
            try fm.moveItem(at: item, to: dest.appendingPathComponent(item.lastPathComponent))
        }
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

    /// Zips every data folder of the app that is about to be replaced. Failures don't block the update.
    static func autoBackup(app: LCAppModel) {
        guard autoBackupEnabled else { return }
        let fm = FileManager.default
        let name = app.helixName
        let dest = backupsFolder(for: name)
        do { try fm.createDirectory(at: dest, withIntermediateDirectories: true) } catch { return }
        for container in app.uiContainers {
            guard let zip = try? backup(container: container, appName: name) else { continue }
            let target = dest.appendingPathComponent("\(container.name.isEmpty ? name : container.name) \(zip.lastPathComponent)")
            try? fm.removeItem(at: target)
            try? fm.moveItem(at: zip, to: target)
        }
        // keep the newest three
        let files = ((try? fm.contentsOfDirectory(at: dest, includingPropertiesForKeys: [.creationDateKey])) ?? [])
            .sorted { ((try? $0.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? .distantPast) >
                      ((try? $1.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? .distantPast) }
        for old in files.dropFirst(3) { try? fm.removeItem(at: old) }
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
