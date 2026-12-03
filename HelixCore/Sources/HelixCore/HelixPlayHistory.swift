//
//  HelixPlayHistory.swift
//  Helix Core
//
//  The widget's week and streak, from play sessions.
//

import Foundation

public enum HelixPlayHistory {
    /// Seconds played on each of the last 7 days, oldest first (the last is today), and the streak:
    /// days in a row with play, up to today, or up to yesterday if nothing yet today.
    /// Sessions shorter than a minute don't count.
    public static func week(_ sessions: [(start: Date, seconds: Double)], now: Date = Date(),
                            calendar: Calendar = .current) -> (days: [Double], streak: Int) {
        let today = calendar.startOfDay(for: now)
        var perDay: [Date: Double] = [:]
        for s in sessions where s.seconds >= 60 { perDay[calendar.startOfDay(for: s.start), default: 0] += s.seconds }
        let days = (0..<7).map { i in perDay[calendar.date(byAdding: .day, value: i - 6, to: today)!] ?? 0 }
        var streak = 0
        var day = perDay[today] == nil ? calendar.date(byAdding: .day, value: -1, to: today)! : today
        while perDay[day] != nil { streak += 1; day = calendar.date(byAdding: .day, value: -1, to: day)! }
        return (days, streak)
    }
}
