import Testing
@testable import HelixCore

@Suite("Storage")
struct HelixStorageMathTests {
    @Test("Folders no installed game uses are leftovers")
    func leftovers() {
        let found = HelixStorageMath.leftovers(folders: ["A", "B", "C", ".DS_Store"], inUse: ["A", "C"])
        #expect(found == ["B"])
    }

    @Test("With no known game folders, nothing is called a leftover")
    func neverGuess() {
        #expect(HelixStorageMath.leftovers(folders: ["A", "B"], inUse: []).isEmpty)
    }

    @Test("Hidden folders are never leftovers")
    func hidden() {
        #expect(HelixStorageMath.leftovers(folders: [".Trash", ".cache"], inUse: ["X"]).isEmpty)
    }

    @Test("Everything else is what's left after the known parts")
    func everythingElse() {
        #expect(HelixStorageMath.everythingElse(rest: 1_000, known: 400) == 600)
        #expect(HelixStorageMath.everythingElse(rest: 1_000, known: 400, freed: 100) == 500)
    }

    @Test("Totals never go negative")
    func neverNegative() {
        #expect(HelixStorageMath.everythingElse(rest: 100, known: 400) == 0)
        #expect(HelixStorageMath.helixOwn(total: 100, games: 80, gameData: 40) == 0)
    }

    @Test("Helix's own files leave out games and their data")
    func helixOwn() {
        #expect(HelixStorageMath.helixOwn(total: 10_000, games: 6_000, gameData: 3_000) == 1_000)
        #expect(HelixStorageMath.helixOwn(total: 10_000, games: 6_000, gameData: 3_000, freed: 250) == 750)
    }
}
