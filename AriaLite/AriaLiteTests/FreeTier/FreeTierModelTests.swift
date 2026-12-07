//
//  FreeTierModelTests.swift
//  AriaLiteTests
//
//  Created by Giovanni Michele on 25/11/26.
//
//  Il Free plan senza rete: `freeTier` di GET /v1/me letto in modo tollerante, i rifiuti riconosciuti solo da
//  `detail.code` con il loro status, e le parole della pausa (oggi, domani, una data, l'ultimo giorno, senza fine).
//

import Foundation
import Testing
@testable import AriaLite

@Suite("Free tier model")
struct FreeTierModelTests {
    private static let rome = TimeZone(identifier: "Europe/Rome")!
    private static let english = Locale(identifier: "en_GB")

    private func date(_ iso: String) -> Date { AriaDate.parse(iso)! }

    // MARK: freeTier

    @Test func freeTierDecodesTheContractExample() throws {
        let json = #"""
        {"id":"u1","freeTier":{"phase":"active","startsOn":"2026-12-01","endsOn":"2026-12-14","daysLeft":9,
        "usedShare":0.62,"endedReason":null,"endedAt":null,"locked":false,"isOwner":true,"ownerName":"Ada Rossi",
        "canChoosePlan":true,"pausedToday":false,"resumesAt":null,"todayUsedShare":0.31}}
        """#
        let me = try JSONDecoder().decode(AriaMe.self, from: Data(json.utf8))
        let tier = try #require(me.freeTier)
        #expect(tier.isActive && !tier.locked && tier.canChoosePlan && tier.isOwner)
        #expect(tier.endsOn == "2026-12-14" && tier.daysLeft == 9 && tier.ownerName == "Ada Rossi")
        #expect(tier.usedShare == 0.62 && tier.todayUsedShare == 0.31)
        #expect(tier.windowEnd == date("2026-12-15T00:00:00Z"))
    }

    @Test func nullFreeTierAndMissingFieldsDrawNothing() throws {
        let me = try JSONDecoder().decode(AriaMe.self, from: Data(#"{"id":"u1","freeTier":null}"#.utf8))
        #expect(me.freeTier == nil)
        let old = try JSONDecoder().decode(AriaMe.self, from: Data(#"{"id":"u1"}"#.utf8))
        #expect(old.freeTier == nil)
    }

    @Test func aBadFieldDoesNotBreakTheRead() throws {
        let json = #"{"id":"u1","freeTier":{"phase":"ended","locked":true,"daysLeft":"many","ownerName":"  ","endedAt":"2026-12-09T14:03:22.418123Z"}}"#
        let tier = try #require(try JSONDecoder().decode(AriaMe.self, from: Data(json.utf8)).freeTier)
        #expect(tier.locked && tier.daysLeft == nil && tier.ownerName == nil)
        #expect(tier.endedAt != nil, "frazioni di secondo lette")
        #expect(!tier.canChoosePlan, "assente = falso, mai dedotto da isOwner")
    }

    // MARK: Rifiuti

    @Test func theThreeDemoRefusalsAreRecognisedByCodeAt402() throws {
        let body = #"{"detail":{"code":"demo_daily_limit","message":"…","resumes_at":"2026-12-03T09:12:00Z","is_owner":true}}"#
        let refusal = try #require(AriaFreeTierRefusal(data: Data(body.utf8)))
        #expect(refusal.code == .dailyLimit && refusal.isOwner == true)
        #expect(refusal.resumesAt == date("2026-12-03T09:12:00Z"))

        let ended = #"{"detail":{"code":"demo_ended","reason":"cap","ended_at":"2026-12-09T14:03:22.418123Z","is_owner":false,"owner_name":"Ada Rossi"}}"#
        let lock = try #require(AriaFreeTierRefusal(data: Data(ended.utf8)))
        #expect(lock.code == .demoEnded && lock.reason == "cap" && lock.ownerName == "Ada Rossi" && lock.endedAt != nil)
    }

    @Test func onlyTheCodeDecidesAndAnother402IsNotTheFreePlan() {
        // Regola 2: il codice, mai lo status.
        #expect(AriaFreeTierRefusal(data: Data(#"{"detail":{"code":"demo_ended"}}"#.utf8))?.code == .demoEnded)
        #expect(AriaFreeTierRefusal(data: Data(#"{"error":{"type":"spend_cap_reached","code":402}}"#.utf8)) == nil)
        #expect(AriaFreeTierRefusal(data: Data(#"{"detail":"Payment required"}"#.utf8)) == nil)
        #expect(AriaFreeTierRefusal(data: Data(#"{"detail":{"code":"permission_denied"}}"#.utf8)) == nil)
    }

    @Test func httpCheckThrowsTheFreeTierErrorAndKeepsTheSpendCap() throws {
        let url = URL(string: "https://api.test/v1/responses")!
        func response(_ status: Int) -> HTTPURLResponse { HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil)! }

        #expect {
            try AriaHTTP.check(response(402), Data(#"{"detail":{"code":"demo_storage_full","is_owner":true}}"#.utf8))
        } throws: { error in
            if case .freeTier(let refusal)? = error as? AriaError { refusal.code == .storageFull } else { false }
        }
        #expect {
            try AriaHTTP.check(response(402), Data(#"{"error":{"type":"spend_cap_reached","code":402}}"#.utf8))
        } throws: { error in
            if case .spendCapReached? = error as? AriaError { true } else { false }
        }
        #expect {
            try AriaHTTP.check(response(409), Data(#"{"detail":{"code":"not_on_free_tier"}}"#.utf8))
        } throws: { error in
            if case .freeTier(let refusal)? = error as? AriaError { refusal.code == .notOnFreeTier } else { false }
        }
    }

    // MARK: Parole della pausa

    private func pause(resumes: String?, tier: AriaFreeTier?, now: String) -> AriaDemoPauseText {
        AriaDemoPauseText.make(resumesAt: resumes.map(date), freeTier: tier, now: date(now),
                               timeZone: Self.rome, locale: Self.english)
    }

    @Test func pauseSaysTodayTomorrowOrADateInThePersonsTimeZone() {
        let tier = AriaFreeTier(endsOn: "2026-12-14", pausedToday: true)
        #expect(pause(resumes: "2026-12-03T09:12:00Z", tier: tier, now: "2026-12-03T08:00:00Z").detail
                == "AI features come back at 10:12 today.")
        #expect(pause(resumes: "2026-12-04T09:12:00Z", tier: tier, now: "2026-12-03T20:00:00Z").detail
                == "AI features come back at 10:12 tomorrow.")
        #expect(pause(resumes: "2026-12-06T09:12:00Z", tier: tier, now: "2026-12-03T20:00:00Z").detail
                == "AI features come back on 6 December at 10:12.")
    }

    @Test func pausePastTheLastDaySaysWhenTheDemoEnds() {
        let tier = AriaFreeTier(endsOn: "2026-12-14", daysLeft: 0, pausedToday: true)
        // L'IA tornerebbe il 15 (UTC): la demo finisce prima, a mezzanotte UTC del 15 = 01:00 a Roma.
        let text = pause(resumes: "2026-12-15T02:00:00Z", tier: tier, now: "2026-12-14T20:00:00Z")
        #expect(text.detail == "Your free demo ends at 1:00 tomorrow.")
        // Stesso giorno UTC di endsOn: torna normalmente.
        #expect(pause(resumes: "2026-12-14T22:30:00Z", tier: tier, now: "2026-12-14T20:00:00Z").detail
                == "AI features come back at 23:30 today.")
    }

    @Test func pauseWithoutATime() {
        let noEnd = AriaFreeTier(pausedToday: true)
        #expect(pause(resumes: nil, tier: noEnd, now: "2026-12-03T08:00:00Z").detail
                == "AI features stay paused until a plan is chosen.")
        #expect(pause(resumes: nil, tier: nil, now: "2026-12-03T08:00:00Z").detail
                == "AI features come back when your credits refill.")
        #expect(pause(resumes: nil, tier: AriaFreeTier(pausedToday: false), now: "2026-12-03T08:00:00Z").detail
                == "AI features come back when your credits refill.")
    }

    @Test func refusalWithoutATimeUsesTheOneFromMe() {
        let tier = AriaFreeTier(endsOn: "2026-12-14", pausedToday: true, resumesAt: date("2026-12-03T09:12:00Z"))
        #expect(pause(resumes: nil, tier: tier, now: "2026-12-03T08:00:00Z").detail == "AI features come back at 10:12 today.")
    }

    @Test func storageFullNeverSaysDelete() {
        let owner = AriaFreeTierRefusal.storageFullSentence(canChoosePlan: true, ownerName: "Ada")
        let member = AriaFreeTierRefusal.storageFullSentence(canChoosePlan: false, ownerName: "Ada")
        let anonymous = AriaFreeTierRefusal.storageFullSentence(canChoosePlan: false, ownerName: nil)
        #expect(owner.contains("Choose a plan to add more documents."))
        #expect(member.contains("Ask Ada to choose a plan"))
        #expect(anonymous.contains("Ask an owner to choose a plan"))
        #expect(![owner, member, anonymous].contains { $0.localizedCaseInsensitiveContains("delete") })
    }
}
