import Foundation
import Testing
@testable import SleepFactorKit

func calendar(_ zone: String) -> Calendar {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: zone)!
    return calendar
}

func at(_ text: String) -> Date { KitCoding.parseTimestamp(text)! }

@Suite struct DayTests {
    @Test func countsDaysAcrossLeapYearsAndMonths() {
        #expect(Day("1970-01-01")?.ordinal == 0)
        #expect(Day("2024-02-28")?.next.description == "2024-02-29")
        #expect(Day("2024-02-29")?.next.description == "2024-03-01")
        #expect(Day("2026-12-31")?.next.description == "2027-01-01")
        for ordinal in stride(from: -200_000, through: 200_000, by: 37) {
            #expect(Day(Day(ordinal: ordinal).description)?.ordinal == ordinal)
        }
    }

    @Test func refusesDatesThatDoNotExist() {
        for text in ["2026-02-29", "2026-13-01", "2026-1-01", "yesterday", ""] {
            #expect(Day(text) == nil)
        }
    }

    @Test func usesTheLocalDate() {
        let lateEvening = at("2026-06-10T05:30:00Z")
        #expect(Day(lateEvening, calendar: calendar("America/Los_Angeles")).description == "2026-06-09")
        #expect(Day(lateEvening, calendar: calendar("Europe/London")).description == "2026-06-10")
    }

    @Test func staysGregorianOnAPhoneWithAnotherCalendar() {
        var buddhist = Calendar(identifier: .buddhist)
        buddhist.timeZone = TimeZone(identifier: "Asia/Bangkok")!
        #expect(Day(at("2026-06-10T05:30:00Z"), calendar: buddhist).description == "2026-06-10")
    }

    @Test func startsAtLocalMidnightWhenClocksChange() {
        let london = calendar("Europe/London")
        #expect(Day("2026-03-29")!.start(in: london) == at("2026-03-29T00:00:00Z"))
        #expect(Day("2026-03-30")!.start(in: london) == at("2026-03-29T23:00:00Z"))
    }

    @Test func readsEveryTimestampShapeTheDatabaseWrites() {
        let expected = at("2026-01-31T22:15:00Z")
        for text in ["2026-01-31T22:15:00.000Z", "2026-01-31T22:15:00+00:00", "2026-01-31 23:15:00+01", "2026-01-31T16:45:00-05:30"] {
            #expect(KitCoding.parseTimestamp(text) == expected, "\(text)")
        }
        let precise = KitCoding.parseTimestamp("2026-01-31T22:15:00.123456+00:00")!
        #expect(abs(precise.timeIntervalSince(expected) - 0.123456) < 1e-6)
        #expect(KitCoding.formatTimestamp(precise) == "2026-01-31T22:15:00.123Z")
        #expect(KitCoding.parseTimestamp("2026-01-31T22:15:00nonsense") == nil)
        #expect(KitCoding.parseTimestamp("2026-01-31") == nil)
    }
}
