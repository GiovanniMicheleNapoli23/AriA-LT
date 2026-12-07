//
//  DemoDaysLeftSelectionTests.swift
//  AriaLiteTests
//
//  Created by Giovanni Michele on 25/11/26.
//
//  Le regole dell'avviso dei giorni rimasti (contratto §9): solo la riga più recente, solo se non è letta, solo con
//  `ends_on` uguale a quella di /v1/me, solo con la demo in corso e non bloccata; e il testo col plurale.
//

import Foundation
import Testing
@testable import AriaLite

@Suite("Demo days-left selection")
struct DemoDaysLeftSelectionTests {
    private func row(_ id: String, kind: String = AriaDemoDaysLeft.kind, read: Bool = false, at stamp: String?,
                     endsOn: String? = "2026-11-28") -> AriaInboxNotification {
        var params = ["days_left": "3"]
        if let endsOn { params["ends_on"] = endsOn }
        return AriaInboxNotification(id: id, kind: kind, read: read, createdAt: AriaDate.parse(stamp), params: params)
    }

    private let tier = AriaFreeTier(phase: "active", endsOn: "2026-11-28", daysLeft: 3, locked: false)

    @Test func theNewestRowWinsWhateverTheListOrder() {
        let old = row("old", at: "2026-11-24T08:00:00Z")
        let new = row("new", at: "2026-11-25T08:00:00Z")

        #expect(AriaDemoDaysLeft.candidate(in: [old, new], freeTier: tier)?.id == "new")
        #expect(AriaDemoDaysLeft.candidate(in: [new, old], freeTier: tier)?.id == "new")
    }

    @Test func aReadNewestRowShowsNothingEvenIfAnOlderOneIsUnread() {
        let old = row("old", at: "2026-11-24T08:00:00Z")
        let new = row("new", read: true, at: "2026-11-25T08:00:00Z")

        #expect(AriaDemoDaysLeft.candidate(in: [old, new], freeTier: tier) == nil)
    }

    @Test func otherKindsAreIgnored() {
        let other = row("x", kind: "demo_ended", at: "2026-11-26T08:00:00Z")
        let mine = row("mine", at: "2026-11-24T08:00:00Z")

        #expect(AriaDemoDaysLeft.candidate(in: [other, mine], freeTier: tier)?.id == "mine")
        #expect(AriaDemoDaysLeft.candidate(in: [other], freeTier: tier) == nil)
    }

    @Test func theEndsOnOfTheRowMustMatchTheDemo() {
        #expect(AriaDemoDaysLeft.candidate(in: [row("a", at: nil, endsOn: "2026-11-30")], freeTier: tier) == nil)
        #expect(AriaDemoDaysLeft.candidate(in: [row("a", at: nil, endsOn: nil)], freeTier: tier) == nil)
        let noEnd = AriaFreeTier(phase: "active", endsOn: nil, daysLeft: 3)
        #expect(AriaDemoDaysLeft.candidate(in: [row("a", at: nil, endsOn: nil)], freeTier: noEnd) == nil)
    }

    @Test func onlyWhileTheDemoIsActiveAndNotLocked() {
        let rows = [row("a", at: "2026-11-25T08:00:00Z")]
        let ended = AriaFreeTier(phase: "ended", endsOn: "2026-11-28", daysLeft: 0)
        let locked = AriaFreeTier(phase: "active", endsOn: "2026-11-28", daysLeft: 3, locked: true)

        #expect(AriaDemoDaysLeft.candidate(in: rows, freeTier: nil) == nil)
        #expect(AriaDemoDaysLeft.candidate(in: rows, freeTier: ended) == nil)
        #expect(AriaDemoDaysLeft.candidate(in: rows, freeTier: locked) == nil)
        #expect(AriaDemoDaysLeft.candidate(in: rows, freeTier: tier)?.id == "a")
    }

    @Test func aRowWithoutADateLosesToOneWithADate() {
        let undated = row("undated", at: nil)
        let dated = row("dated", at: "2026-11-20T08:00:00Z")

        #expect(AriaDemoDaysLeft.candidate(in: [undated, dated], freeTier: tier)?.id == "dated")
    }

    @Test func theTextFollowsTheNumberOfDays() {
        #expect(AriaDemoDaysLeft.text(daysLeft: 0) == String(localized: "Today is the last day of your free demo."))
        #expect(AriaDemoDaysLeft.text(daysLeft: 3) == "3 days left in your free demo.")
        // Il plurale "one" sta nel catalogo (en: "%lld day left in your free demo.").
        #expect(AriaDemoDaysLeft.text(daysLeft: 1) == "1 day left in your free demo.")
        #expect(AriaDemoDaysLeft.text(daysLeft: nil) == nil)
        #expect(AriaDemoDaysLeft.text(daysLeft: -1) == nil)
    }
}
