import Foundation
import Testing

@testable import meetcap

private let t0 = Date(timeIntervalSince1970: 1_000_000)
private func at(_ minutes: Double) -> Date { t0.addingTimeInterval(minutes * 60) }

private func rules(callEnded: Double = 0, quiet: Double = 0, long: Double = 0) -> ReminderRules {
    var config = Config()
    config.callEndedReminderMinutes = callEnded
    config.quietReminderMinutes = quiet
    config.longMeetingReminderHours = long
    return ReminderRules(config: config, start: t0)
}

@Test func callEndIsAskedOncePerCall() {
    var rules = rules(callEnded: 2)
    for minute in [0.0, 1, 10] { #expect(rules.check(callAppHasMic: true, at: at(minute)) == nil) }
    #expect(rules.check(callAppHasMic: false, at: at(11)) == nil)
    #expect(rules.check(callAppHasMic: false, at: at(12)) == .callEnded)
    #expect(rules.check(callAppHasMic: false, at: at(30)) == nil)
    for minute in [31.0, 32] { #expect(rules.check(callAppHasMic: true, at: at(minute)) == nil) }
    #expect(rules.check(callAppHasMic: false, at: at(34)) == .callEnded)
}

@Test func mutedCallWithPeopleTalkingHasNotEnded() {
    var rules = rules(callEnded: 2)
    for minute in [0.0, 1] { _ = rules.check(callAppHasMic: true, at: at(minute)) }
    rules.line(isCall: true, at: at(4))
    #expect(rules.check(callAppHasMic: false, at: at(5)) == nil)
    rules.line(isCall: false, at: at(5.5))  // the room, not the call
    #expect(rules.check(callAppHasMic: false, at: at(6)) == .callEnded)
}

@Test func inPersonMeetingHasNoCallToEnd() {
    var rules = rules(callEnded: 2)
    #expect(rules.check(callAppHasMic: false, at: at(0)) == nil)
    #expect(rules.check(callAppHasMic: true, at: at(1)) == nil)  // a few seconds of audio settings
    #expect(rules.check(callAppHasMic: false, at: at(1.2)) == nil)
    #expect(rules.check(callAppHasMic: false, at: at(60)) == nil)
}

@Test func quietIsAskedOncePerSpell() {
    var rules = rules(quiet: 15)
    rules.line(isCall: false, at: at(5))
    #expect(rules.check(callAppHasMic: false, at: at(19)) == nil)
    #expect(rules.check(callAppHasMic: false, at: at(20)) == .quiet(minutes: 15))
    #expect(rules.check(callAppHasMic: false, at: at(50)) == nil)
    rules.line(isCall: false, at: at(60))
    #expect(rules.check(callAppHasMic: false, at: at(75)) == .quiet(minutes: 15))
}

@Test func longMeetingIsAskedAgainEveryHour() {
    var rules = rules(long: 3)
    #expect(rules.check(callAppHasMic: false, at: at(179)) == nil)
    #expect(rules.check(callAppHasMic: false, at: at(180)) == .long(hours: 3))
    #expect(rules.check(callAppHasMic: false, at: at(239)) == nil)
    #expect(rules.check(callAppHasMic: false, at: at(240)) == .long(hours: 4))
}

@Test func wakingFromSleepAsksOnce() {
    var rules = rules(callEnded: 2, quiet: 15, long: 3)
    for minute in [0.0, 1] { _ = rules.check(callAppHasMic: true, at: at(minute)) }
    #expect(rules.check(callAppHasMic: false, at: at(600)) == .callEnded)
    #expect(rules.check(callAppHasMic: false, at: at(601)) == nil)
}

@Test func zeroTurnsRemindersOff() {
    var rules = rules()
    for minute in [0.0, 1] { _ = rules.check(callAppHasMic: true, at: at(minute)) }
    #expect(rules.check(callAppHasMic: false, at: at(6000)) == nil)
}
