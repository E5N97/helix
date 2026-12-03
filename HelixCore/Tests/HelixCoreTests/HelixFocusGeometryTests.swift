import Testing
import CoreGraphics
@testable import HelixCore

/// A settings-style layout: a list of rows, and one row holding three tiles side by side.
private let rows: [(id: String, frame: CGRect)] = [
    ("header", CGRect(x: 20, y: 0, width: 400, height: 80)),
    ("tileA", CGRect(x: 20, y: 100, width: 100, height: 120)),
    ("tileB", CGRect(x: 140, y: 100, width: 100, height: 120)),
    ("tileC", CGRect(x: 260, y: 100, width: 100, height: 120)),
    ("toggle", CGRect(x: 20, y: 240, width: 400, height: 44)),
    ("row", CGRect(x: 20, y: 300, width: 400, height: 44)),
]
private func frame(_ id: String) -> CGRect { rows.first { $0.id == id }!.frame }
private func others(_ id: String) -> [(id: String, frame: CGRect)] { rows.filter { $0.id != id } }

@Suite("Controller focus navigation")
struct HelixFocusGeometryTests {
    @Test("Down goes to the next row, not further")
    func downNextRow() {
        #expect(HelixFocusGeometry.next(from: frame("toggle"), candidates: others("toggle"), move: .down) == "row")
    }

    @Test("Down from a wide row picks the tile nearest its middle")
    func downPicksAligned() {
        #expect(HelixFocusGeometry.next(from: frame("header"), candidates: others("header"), move: .down) == "tileB")
    }

    @Test("Up from a tile returns to the row above")
    func up() {
        #expect(HelixFocusGeometry.next(from: frame("tileC"), candidates: others("tileC"), move: .up) == "header")
    }

    @Test("Left and right stay in the same row")
    func sideways() {
        #expect(HelixFocusGeometry.next(from: frame("tileA"), candidates: others("tileA"), move: .right) == "tileB")
        #expect(HelixFocusGeometry.next(from: frame("tileC"), candidates: others("tileC"), move: .left) == "tileB")
        #expect(HelixFocusGeometry.next(from: frame("toggle"), candidates: others("toggle"), move: .right) == nil)
    }

    @Test("Nothing further that way gives nil")
    func edges() {
        #expect(HelixFocusGeometry.next(from: frame("row"), candidates: others("row"), move: .down) == nil)
        #expect(HelixFocusGeometry.next(from: frame("header"), candidates: others("header"), move: .up) == nil)
        #expect(HelixFocusGeometry.next(from: frame("tileA"), candidates: others("tileA"), move: .left) == nil)
    }

    @Test("Down from the last tile still reaches the row below")
    func downFromRightTile() {
        #expect(HelixFocusGeometry.next(from: frame("tileC"), candidates: others("tileC"), move: .down) == "toggle")
    }
}

@Suite("Scrolling focus into view")
struct HelixRevealTests {
    // A list scrolled to 0, showing content between 140 (under the header) and 360 (above the hint bar).
    let top: CGFloat = 140, bottom: CGFloat = 360

    @Test("Already visible: no scroll")
    func visible() {
        #expect(HelixFocusGeometry.revealOffset(item: CGRect(x: 0, y: 200, width: 10, height: 44), offset: 0,
                                                top: top, bottom: bottom, minOffset: 0, maxOffset: 2000) == nil)
    }

    @Test("Below the band: scrolls just far enough to show its bottom")
    func below() {
        let y = HelixFocusGeometry.revealOffset(item: CGRect(x: 0, y: 400, width: 10, height: 44), offset: 0,
                                                top: top, bottom: bottom, minOffset: 0, maxOffset: 2000)
        #expect(y == 84)   // 444 - 360
    }

    @Test("Under the header: scrolls back so it sits just below")
    func underHeader() {
        let y = HelixFocusGeometry.revealOffset(item: CGRect(x: 0, y: 300, width: 10, height: 44), offset: 300,
                                                top: 440, bottom: 660, minOffset: 0, maxOffset: 2000)
        #expect(y == 160)   // 300 - (440 - 300)
    }

    @Test("Never scrolls past the ends of the list")
    func clamped() {
        #expect(HelixFocusGeometry.revealOffset(item: CGRect(x: 0, y: 10, width: 10, height: 44), offset: 50,
                                                top: 190, bottom: 410, minOffset: -20, maxOffset: 2000) == -20)
        #expect(HelixFocusGeometry.revealOffset(item: CGRect(x: 0, y: 900, width: 10, height: 44), offset: 0,
                                                top: top, bottom: bottom, minOffset: 0, maxOffset: 300) == 300)
    }

    @Test("Taller than the band: shows its top")
    func tall() {
        let y = HelixFocusGeometry.revealOffset(item: CGRect(x: 0, y: 500, width: 10, height: 400), offset: 0,
                                                top: top, bottom: bottom, minOffset: 0, maxOffset: 2000)
        #expect(y == 360)   // 500 - 140
    }
}
