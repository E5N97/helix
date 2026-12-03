import Testing
import Foundation
@testable import HelixCore

@Suite("Play history (widget)")
struct HelixPlayHistoryTests {
    let cal: Calendar = { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "Europe/London")!; return c }()
    var now: Date { cal.date(from: DateComponents(year: 2026, month: 12, day: 3, hour: 20))! }
    func day(_ back: Int, hour: Int = 18) -> Date {
        cal.date(byAdding: .day, value: -back, to: cal.date(from: DateComponents(year: 2026, month: 12, day: 3, hour: hour))!)!
    }

    @Test("Seven days, oldest first, today last")
    func sevenDays() {
        let w = HelixPlayHistory.week([(day(0), 600), (day(6), 1200), (day(7), 999)], now: now, calendar: cal)
        #expect(w.days.count == 7)
        #expect(w.days.last == 600)
        #expect(w.days.first == 1200)
    }

    @Test("Sessions on the same day add up")
    func addsUp() {
        let w = HelixPlayHistory.week([(day(1, hour: 9), 600), (day(1, hour: 21), 900)], now: now, calendar: cal)
        #expect(w.days[5] == 1500)
    }

    @Test("Under a minute doesn't count")
    func shortIgnored() {
        let w = HelixPlayHistory.week([(day(0), 59)], now: now, calendar: cal)
        #expect(w.days.last == 0)
        #expect(w.streak == 0)
    }

    @Test("Streak counts days in a row up to today")
    func streakToday() {
        let w = HelixPlayHistory.week([(day(0), 600), (day(1), 600), (day(2), 600), (day(4), 600)], now: now, calendar: cal)
        #expect(w.streak == 3)
    }

    @Test("Nothing yet today: the streak still counts up to yesterday")
    func streakYesterday() {
        let w = HelixPlayHistory.week([(day(1), 600), (day(2), 600)], now: now, calendar: cal)
        #expect(w.streak == 2)
    }

    @Test("A gap yesterday ends the streak")
    func streakBroken() {
        let w = HelixPlayHistory.week([(day(2), 600), (day(3), 600)], now: now, calendar: cal)
        #expect(w.streak == 0)
    }
}
