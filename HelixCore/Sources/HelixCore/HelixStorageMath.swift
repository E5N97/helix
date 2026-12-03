//
//  HelixStorageMath.swift
//  Helix Core
//
//  The sums behind Settings → Storage.
//

public enum HelixStorageMath {
    /// Data folders no installed game uses: saved data left behind when a game was uninstalled.
    /// When no installed game's folders are known yet, nothing is listed: Helix never guesses that a
    /// folder is unused.
    public static func leftovers(folders: [String], inUse: Set<String>) -> [String] {
        guard !inUse.isEmpty else { return [] }
        return folders.filter { !inUse.contains($0) && !$0.hasPrefix(".") }
    }

    /// "Everything else": what's left of Helix's own files once the known parts are taken away, less
    /// anything deleted since the sizes were measured. Never negative.
    public static func everythingElse(rest: Int64, known: Int64, freed: Int64 = 0) -> Int64 {
        max(0, rest - freed - known)
    }

    /// Helix's own files, not counting games and their data, less anything deleted since measuring.
    public static func helixOwn(total: Int64, games: Int64, gameData: Int64, freed: Int64 = 0) -> Int64 {
        max(0, total - games - gameData - freed)
    }
}
