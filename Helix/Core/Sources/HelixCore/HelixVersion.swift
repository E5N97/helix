//
//  HelixVersion.swift
//  Helix Core
//
//  Comparing app versions the way people read them: "1.10" is newer than "1.9", and "1.2.0" is the
//  same as "1.2". Anything that isn't a digit separates the numbers ("1.2b3" reads as 1.2.3).
//

public enum HelixVersion {
    /// The numbers in a version, without trailing zeros.
    static func parts(_ s: String) -> [Int] {
        var p = s.split(whereSeparator: { !$0.isNumber }).map { Int($0) ?? 0 }
        while p.last == 0 { p.removeLast() }
        return p
    }

    /// True when `a` is a newer version than `b`.
    public static func isNewer(_ a: String, than b: String) -> Bool {
        let x = parts(a), y = parts(b)
        for i in 0..<max(x.count, y.count) {
            let l = i < x.count ? x[i] : 0, r = i < y.count ? y[i] : 0
            if l != r { return l > r }
        }
        return false
    }
}

/// From every source's listing, the newest version offered for each app (by bundle ID, ignoring case).
public enum HelixSourceIndex {
    /// `entries` is (bundle ID, version, anything the caller wants to keep with it).
    public static func newest<Payload>(_ entries: [(bundleId: String, version: String, payload: Payload)]) -> [String: (version: String, payload: Payload)] {
        var best: [String: (version: String, payload: Payload)] = [:]
        for e in entries {
            let id = e.bundleId.lowercased()
            if let current = best[id], !HelixVersion.isNewer(e.version, than: current.version) { continue }
            best[id] = (e.version, e.payload)
        }
        return best
    }

    /// The update to offer: the source's version, if it's newer than the one installed.
    public static func update(installed: String?, offered: String?) -> Bool {
        guard let installed, !installed.isEmpty, let offered else { return false }
        return HelixVersion.isNewer(offered, than: installed)
    }
}
