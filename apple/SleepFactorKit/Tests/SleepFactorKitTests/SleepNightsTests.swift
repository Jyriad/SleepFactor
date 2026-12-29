import Foundation
import Testing
@testable import SleepFactorKit

@Suite struct SleepNightsTests {
    let utc = calendar("UTC")

    func sample(_ kind: SleepSample.Kind, _ start: String, _ end: String, _ source: String = "watch") -> SleepSample {
        SleepSample(kind: kind, start: at("2026-05-\(start):00Z"), end: at("2026-05-\(end):00Z"), source: source)
    }

    @Test func addsUpStagesAndFilesTheNightUnderTheMorning() throws {
        let nights = SleepNights.build(from: [
            sample(.stage(.light), "09T23:00", "10T01:00"),
            sample(.stage(.deep), "10T01:00", "10T02:00"),
            sample(.stage(.awake), "10T02:00", "10T02:10"),
            sample(.stage(.rem), "10T02:10", "10T03:00"),
        ], calendar: utc)
        #expect(nights.count == 1)
        let night = try #require(nights.first).night
        #expect(night.day.description == "2026-05-10")
        #expect(night.total == 230)
        #expect(night.light == 120)
        #expect(night.deep == 60)
        #expect(night.rem == 50)
        #expect(night.awake == 10)
        #expect(night.awakenings == 1)
        #expect(night.start == at("2026-05-09T23:00:00Z"))
        #expect(night.end == at("2026-05-10T03:00:00Z"))
    }

    @Test func doesNotCountTheSameNightTwice() throws {
        let nights = SleepNights.build(from: [
            sample(.stage(.light), "09T23:00", "10T05:00", "watch"),
            sample(.stage(.deep), "10T05:00", "10T06:00", "watch"),
            sample(.stage(.light), "09T22:45", "10T06:30", "phone"),
        ], calendar: utc)
        #expect(nights.map(\.night.total) == [420])
        #expect(nights.first?.night.deep == 60)
    }

    @Test func ignoresOverlapsWithinOneSource() {
        let nights = SleepNights.build(from: [
            sample(.stage(.light), "10T00:00", "10T04:00"),
            sample(.stage(.light), "10T03:00", "10T05:00"),
            sample(.stage(.deep), "10T03:30", "10T04:30"),
        ], calendar: utc)
        #expect(nights.map(\.night.total) == [300])
    }

    @Test func splitsSessionsAfterALongGapAndAddsThemToOneNight() {
        let nights = SleepNights.build(from: [
            sample(.stage(.light), "10T00:00", "10T03:00"),
            sample(.stage(.light), "10T04:31", "10T06:00"),
        ], calendar: utc)
        #expect(nights.count == 1)
        #expect(nights.first?.sessions.map(\.totalMinutes) == [180, 89])
        #expect(nights.first?.night.total == 269)
    }

    @Test func usesTimeInBedOnlyWhenNothingBetterCoversIt() {
        let nights = SleepNights.build(from: [
            sample(.inBed, "09T22:30", "10T06:30", "phone"),
            sample(.stage(.light), "10T23:00", "11T06:00", "watch"),
            sample(.inBed, "10T22:00", "11T07:00", "phone"),
        ], calendar: utc)
        #expect(nights.map(\.night.total) == [480, 420])
        #expect(nights.map(\.night.day.description) == ["2026-05-10", "2026-05-11"])
        // The watch's own start is the time of falling asleep. The phone's time in bed does not move it.
        #expect(nights.last?.night.start == at("2026-05-10T23:00:00Z"))
    }

    @Test func skipsEmptyAndAwakeOnlyStretches() {
        #expect(SleepNights.build(from: [
            sample(.stage(.light), "10T01:00", "10T01:00"),
            sample(.stage(.awake), "10T01:00", "10T02:00"),
        ], calendar: utc).isEmpty)
    }
}
