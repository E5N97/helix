//
//  HelixFocusGeometry.swift
//  Helix Core
//
//  Where the controller and keyboard focus goes next, and how far a list scrolls to show it.
//  Pure geometry, so the rules can be tested without a screen.
//

import CoreGraphics

public enum HelixMove: Sendable { case up, down, left, right }

public enum HelixFocusGeometry {
    /// The control to move to from `from`, among `candidates` (id and frame, in one coordinate space).
    /// Up and down prefer the nearest row, then the closest horizontally; left and right stay in the
    /// same row. Nil when nothing lies that way.
    public static func next(from: CGRect, candidates: [(id: String, frame: CGRect)], move: HelixMove) -> String? {
        var best: (String, CGFloat)?
        for (id, f) in candidates {
            let score: CGFloat
            switch move {
            case .down:
                guard f.midY > from.maxY - 2 || f.minY >= from.midY else { continue }
                score = max(0, f.minY - from.maxY) + abs(f.midX - from.midX) * 0.6
            case .up:
                guard f.midY < from.minY + 2 || f.maxY <= from.midY else { continue }
                score = max(0, from.minY - f.maxY) + abs(f.midX - from.midX) * 0.6
            case .right:
                guard f.minX >= from.midX, f.maxY > from.minY, f.minY < from.maxY else { continue }
                score = max(0, f.minX - from.maxX) + abs(f.midY - from.midY) * 2
            case .left:
                guard f.maxX <= from.midX, f.maxY > from.minY, f.minY < from.maxY else { continue }
                score = max(0, from.minX - f.maxX) + abs(f.midY - from.midY) * 2
            }
            if best == nil || score < best!.1 { best = (id, score) }
        }
        return best?.0
    }

    /// The scroll offset that shows `item` (in the list's content coordinates) between `top` and
    /// `bottom` (the visible band, also in content coordinates at the current `offset`), kept within
    /// `minOffset...maxOffset`. Nil when it's already in view. An item taller than the band is shown
    /// from its top.
    public static func revealOffset(item: CGRect, offset: CGFloat, top: CGFloat, bottom: CGFloat,
                                    minOffset: CGFloat, maxOffset: CGFloat) -> CGFloat? {
        var y = offset
        if item.height > bottom - top || item.minY < top { y -= top - item.minY }
        else if item.maxY > bottom { y += item.maxY - bottom }
        y = min(max(y, minOffset), max(minOffset, maxOffset))
        return abs(y - offset) > 0.5 ? y : nil
    }
}
