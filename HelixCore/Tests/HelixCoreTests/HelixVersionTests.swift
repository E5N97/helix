import Testing
@testable import HelixCore

@Suite("Version comparison")
struct HelixVersionTests {
    @Test("Numbers compare as numbers, not text")
    func numeric() {
        #expect(HelixVersion.isNewer("1.10", than: "1.9"))
        #expect(!HelixVersion.isNewer("1.9", than: "1.10"))
        #expect(HelixVersion.isNewer("2.0", than: "1.9.9"))
        #expect(HelixVersion.isNewer("0.1.724", than: "0.1.72"))
    }

    @Test("Trailing zeros don't make a version newer", arguments: [("1.2.0", "1.2"), ("1.2", "1.2.0"), ("3", "3.0.0")])
    func trailingZeros(a: String, b: String) {
        #expect(!HelixVersion.isNewer(a, than: b))
        #expect(!HelixVersion.isNewer(b, than: a))
    }

    @Test("Equal versions are not newer")
    func equal() { #expect(!HelixVersion.isNewer("2.0.5", than: "2.0.5")) }

    @Test("Letters separate numbers")
    func letters() {
        #expect(HelixVersion.isNewer("1.2b4", than: "1.2b3"))
        #expect(HelixVersion.isNewer("v2.1", than: "2.0"))
    }

    @Test("Empty and text-only versions count as zero")
    func empty() {
        #expect(HelixVersion.isNewer("1", than: ""))
        #expect(!HelixVersion.isNewer("", than: "1"))
        #expect(!HelixVersion.isNewer("beta", than: "0"))
    }
}

@Suite("Sources")
struct HelixSourceIndexTests {
    @Test("Keeps the newest version of each app across sources")
    func newestPerApp() {
        let best = HelixSourceIndex.newest([
            (bundleId: "com.example.Game", version: "1.9", payload: "A"),
            (bundleId: "com.example.game", version: "1.10", payload: "B"),
            (bundleId: "com.example.Game", version: "1.2", payload: "C"),
            (bundleId: "org.other.emu", version: "0.5", payload: "D"),
        ])
        #expect(best.count == 2)
        #expect(best["com.example.game"]?.version == "1.10")
        #expect(best["com.example.game"]?.payload == "B")
        #expect(best["org.other.emu"]?.payload == "D")
    }

    @Test("A later source with the same version doesn't replace the first")
    func tieKeepsFirst() {
        let best = HelixSourceIndex.newest([
            (bundleId: "a", version: "2.0", payload: 1), (bundleId: "a", version: "2.0.0", payload: 2),
        ])
        #expect(best["a"]?.payload == 1)
    }

    @Test("Offers an update only when the source is newer than what's installed")
    func update() {
        #expect(HelixSourceIndex.update(installed: "1.0", offered: "1.1"))
        #expect(!HelixSourceIndex.update(installed: "1.1", offered: "1.1"))
        #expect(!HelixSourceIndex.update(installed: "1.2", offered: "1.1"))
        #expect(!HelixSourceIndex.update(installed: nil, offered: "9.9"))
        #expect(!HelixSourceIndex.update(installed: "", offered: "9.9"))
        #expect(!HelixSourceIndex.update(installed: "1.0", offered: nil))
    }
}
