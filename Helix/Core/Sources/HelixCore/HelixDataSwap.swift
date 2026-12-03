//
//  HelixDataSwap.swift
//  Helix
//
//  Replacing an app's data folder in one step, for save restores.
//

import Foundation

public enum HelixDataSwap {
    /// The file LiveContainer keeps in every data folder: it always stays, whatever is restored.
    public static let keptFile = "LCContainerInfo.plist"
    private static let stagingPrefix = ".helix-staging-"
    private static let oldPrefix = ".helix-old-"

    public enum Failure: LocalizedError {
        case swapFailed(String)
        public var errorDescription: String? {
            switch self {
            case .swapFailed(let why): "Couldn't put the restored data in place (\(why)). Your current data wasn't changed."
            }
        }
    }

    /// Replaces `folder`'s contents with `items`. The new contents are built in a folder next to it and then swapped
    /// in, so a failure part-way leaves `folder` exactly as it was. `move` moves the items (they're temporary);
    /// otherwise they're cloned, so the source (a snapshot) stays intact.
    public static func replaceContents(of folder: URL, with items: [URL], move: Bool) throws {
        let fm = FileManager.default
        let parent = folder.deletingLastPathComponent()
        let name = folder.lastPathComponent
        let staging = parent.appendingPathComponent(stagingPrefix + name + "-" + UUID().uuidString)
        try fm.createDirectory(at: staging, withIntermediateDirectories: true)
        var placed = false
        defer { if !placed { try? fm.removeItem(at: staging) } }

        for item in items where item.lastPathComponent != keptFile {
            let target = staging.appendingPathComponent(item.lastPathComponent)
            if move { try fm.moveItem(at: item, to: target) } else { try cloneOrCopy(item, to: target) }
        }
        let info = folder.appendingPathComponent(keptFile)
        if fm.fileExists(atPath: info.path) { try cloneOrCopy(info, to: staging.appendingPathComponent(keptFile)) }

        guard fm.fileExists(atPath: folder.path) else {
            try fm.moveItem(at: staging, to: folder)
            placed = true
            return
        }
        // Two renames in the same folder: the old contents step aside, the new ones step in. If the second fails,
        // the old folder goes straight back.
        let old = parent.appendingPathComponent(oldPrefix + name + "-" + UUID().uuidString)
        do { try fm.moveItem(at: folder, to: old) } catch { throw Failure.swapFailed(error.localizedDescription) }
        do {
            try fm.moveItem(at: staging, to: folder)
        } catch {
            try? fm.moveItem(at: old, to: folder)
            throw Failure.swapFailed(error.localizedDescription)
        }
        placed = true
        try? fm.removeItem(at: old)
    }

    /// Clears what an interrupted swap (Helix killed mid-restore) left next to the data folders. A leftover
    /// "old" folder is only removed when its data folder is in place.
    public static func cleanUp(in parent: URL) {
        let fm = FileManager.default
        for item in (try? fm.contentsOfDirectory(at: parent, includingPropertiesForKeys: nil)) ?? [] {
            let n = item.lastPathComponent
            if n.hasPrefix(stagingPrefix) {
                try? fm.removeItem(at: item)
            } else if n.hasPrefix(oldPrefix) {
                let original = String(n.dropFirst(oldPrefix.count).dropLast(37)) // "-" + UUID
                let home = parent.appendingPathComponent(original)
                if fm.fileExists(atPath: home.path) { try? fm.removeItem(at: item) }
                else { try? fm.moveItem(at: item, to: home) }
            }
        }
    }

    public static func cloneOrCopy(_ source: URL, to target: URL) throws {
        if clonefile(source.path, target.path, 0) != 0 { try FileManager.default.copyItem(at: source, to: target) }
    }
}
