//
//  FreeTierCreditsTests.swift
//  AriaLiteTests
//
//  Created by Giovanni Michele on 25/11/26.
//
//  I crediti di un'azienda sul piano gratuito (contratto "The Free plan", §9): si riconosce dalla config, il nome è
//  "Free tier", mai la riga di mezzanotte UTC (ore mobili e "refills in N h"), `overage` è la pausa e nessuna parola dei
//  piani a pagamento. Anche la pagina Usage dell'admin. Senza rete.
//

import Foundation
import Testing
@testable import AriaLite

@Suite("Free tier credits")
struct FreeTierCreditsTests {
    private let en = UsageFixture.english
    private let now = UsageFixture.now
    private static let utc = TimeZone(identifier: "UTC")!

    private func summary(_ a: AriaAllowance, free: Bool = true,
                         pause: AriaDemoPauseText? = nil) throws -> AriaAllowanceSummary {
        try #require(AriaAllowanceSummary.make(a, now: now, locale: en, canManagePlan: true, isFreeTier: free, pause: pause))
    }

    private func pauseText() -> AriaDemoPauseText {
        AriaDemoPauseText.make(resumesAt: now.addingTimeInterval(3 * 3600), freeTier: nil, now: now,
                               timeZone: Self.utc, locale: en)
    }

    /// Tutto quello che il saldo scrive, in un solo elenco.
    private func allText(_ s: AriaAllowanceSummary) -> [String] {
        var texts = [s.headline, s.big.value, s.big.label]
        texts += [s.subline, s.big.note, s.alert?.title, s.alert?.body, s.trialLine].compactMap { $0 }
        if let window = s.window { texts += [window.title, window.value] + [window.note].compactMap { $0 } }
        if let cycle = s.cycle { texts += [cycle.title, cycle.value, cycle.usedText] + [cycle.resets].compactMap { $0 } }
        for meter in s.meters { texts += [meter.title, meter.value] + [meter.resets].compactMap { $0 } }
        return texts
    }

    private let paidWords = ["extra", "Extra", "lighter", "Lighter", "billed", "continues as usual", "00:00 UTC", "Resets",
                             "Today (UTC)", "per user", "user ×", "users ×", "€"]

    // MARK: Riconoscimento e nome

    @Test func theFreeTierIsReadFromThePlanTierOnly() throws {
        let free = try UsageFixture.config(#"{"plan":{"tier":"free","credits_per_day":120}}"#)
        let basic = try UsageFixture.config(#"{"plan":{"tier":"basic"}}"#)
        let demo = try UsageFixture.config(#"{"plan":{"tier":"free_demo"}}"#)
        let trialOnly = try UsageFixture.config(#"{"plan":null,"trial":{"days_left":3}}"#)
        let member = try UsageFixture.config()
        #expect(free.isFreeTier)
        #expect(!basic.isFreeTier && !demo.isFreeTier && !member.isFreeTier)
        #expect(!trialOnly.isFreeTier, "un trial non è il Free")
    }

    @Test func theTierKeyBecomesFreeTierEverywhere() {
        #expect(AriaUsageConfig.freeTierName == String(localized: "Free tier"))
        #expect(AriaTrialOffer.tierName("free") == AriaUsageConfig.freeTierName)
        #expect(AdminUsageWords.planName("free") == AriaUsageConfig.freeTierName)
        #expect(AriaTrialOffer.tierName("basic") == "Basic")
    }

    // MARK: Il rinnovo

    @Test func theRollingRefillRoundsUpAndNeverShowsZero() {
        func refill(after minutes: Double?) -> AriaAllowanceSummary.Refill {
            AriaAllowanceSummary.rollingRefill(minutes.map { now.addingTimeInterval($0 * 60) }, now: now)
        }
        #expect(refill(after: nil) == .unknown)
        #expect(refill(after: 1) == .hours(1))
        #expect(refill(after: 59) == .hours(1))
        #expect(refill(after: 60) == .hours(1))
        #expect(refill(after: 61) == .hours(2))
        #expect(refill(after: -5) == .hours(1), "un'ora già passata: minimo 1 h")
        #expect(refill(after: 600) == .hours(10))
    }

    @Test func aFreeCompanyShowsTheRollingLineAndHoursNeverMidnight() throws {
        let s = try summary(try UsageFixture.allowance(top: ["tier": "free"]))
        let hours = 10
        #expect(s.kind == .daily && s.tone == .normal)
        #expect(s.headline == String(localized: "\("27.6") credits available"))
        #expect(s.subline == String(localized: "refills in \(hours) h"))
        #expect(s.big.note == String(localized: "Credits refill over a rolling 24 hours."))
        #expect(s.window?.note == s.subline, "il rinnovo sotto la barra delle 24 ore")
        #expect(s.cycle == nil && s.meters.isEmpty && s.cycleResets == nil)
        for text in allText(s) { for word in paidWords { #expect(!text.contains(word), "\(text) contiene \(word)") } }
    }

    @Test func withoutANextRefillTheSecondLineIsTheRollingLine() throws {
        let s = try summary(try UsageFixture.allowance(top: ["tier": "free"], window: ["next_refill_at": NSNull()]))
        #expect(s.subline == String(localized: "Credits refill over a rolling 24 hours."))
        #expect(s.window?.note == nil)
    }

    @Test func dayModeAndATrialBlockDoNotBringBackTheMidnightLine() throws {
        let a = try UsageFixture.allowance(
            top: ["tier": "free", "trial": ["starts_on": "2026-11-10", "ends_on": "2026-11-24", "days_left": 6]],
            period: ["mode": "day", "today_included": "120", "today_consumed": "20"])
        let s = try summary(a)
        #expect(!s.isTrial && !s.isDayMode && s.cycle == nil)
        #expect(s.subline == String(localized: "refills in \(10) h"))
        #expect(s.window != nil)
        for text in allText(s) { for word in ["00:00 UTC", "Today (UTC)", "trial", "Trial"] { #expect(!text.contains(word)) } }
    }

    @Test func pacingIsNotAFreeState() throws {
        let s = try summary(try UsageFixture.allowance(top: ["tier": "free", "state": "pacing"]))
        #expect(s.state == .ok && s.tone == .normal && s.alert == nil)
    }

    @Test func aFreeCompanyHasNoPerUserNoteOrMoney() throws {
        let a = try UsageFixture.allowance(top: ["tier": "free", "amounts_visible": true],
                                           window: ["billed_users": 3, "per_user_credits": 40])
        let s = try summary(a)
        #expect(s.window?.note == s.subline)
        for text in allText(s) { #expect(!text.contains("×") && !text.contains("€")) }
    }

    @Test func aWindowOnlyAllowanceStillReads() throws {
        // Senza `period` (il Free conta solo la finestra) il saldo si legge dalla finestra.
        let a = try UsageFixture.allowance(top: ["tier": "free", "period": NSNull()])
        let s = try summary(a)
        #expect(s.kind == .daily)
        #expect(s.headline == String(localized: "\("27.6") credits available"))
        #expect(AriaAllowanceSummary.make(a, now: now, locale: en) == nil, "senza il Free un periodo mancante non si legge")
    }

    // MARK: La pausa

    @Test(arguments: ["overage", "capped"])
    func overageOrCappedOnAFreeCompanyIsThePause(state: String) throws {
        let a = try UsageFixture.allowance(
            top: ["tier": "free", "state": state, "trial": ["ends_on": "2026-11-24", "days_left": 6]],
            period: ["overage_credits": "5", "extra_credits_billable": false],
            window: ["available": "0", "consumed": "40"])
        let pause = pauseText()
        let s = try summary(a, pause: pause)

        #expect(s.headline == pause.headline)
        #expect(s.subline == pause.detail)
        #expect(s.alert?.title == pause.headline && s.alert?.body == pause.detail)
        #expect(s.tone == .capped && s.ringFraction == 1)
        #expect(s.big.value == "0" && s.big.label == String(localized: "credits available"))
        #expect(!s.isTrial)
        for text in allText(s) { for word in paidWords { #expect(!text.contains(word), "\(text) contiene \(word)") } }
    }

    @Test func theSameStateOnAPaidCompanyKeepsItsPaidWords() throws {
        let a = try UsageFixture.allowance(top: ["state": "overage"], period: ["overage_credits": "5"])
        let s = try summary(a, free: false, pause: pauseText())
        #expect(s.headline == String(localized: "Extra credits in use"))
        #expect(s.alert?.title != pauseText().headline)
    }

    @Test func aPauseWithoutTextStillHasNoPaidWording() throws {
        let a = try UsageFixture.allowance(top: ["tier": "free", "state": "overage"], window: ["available": "0"])
        let s = try summary(a)
        #expect(s.headline == String(localized: "You've used your free demo's AI credits for the last 24 hours."))
        for text in allText(s) { for word in paidWords { #expect(!text.contains(word)) } }
    }

    @Test func theEffortNoticeDropsTheLighterModelOnFree() {
        let effort = AriaTurnUsage.Effort(requested: .high, effective: .base, degraded: true, multiplier: nil, reason: "spend_cap")
        let paid = AriaEffortNotice.degradedSentence(effort)
        let free = AriaEffortNotice.degradedSentence(effort, isFreeTier: true)
        #expect(paid?.contains("lighter model") == true)
        #expect(free?.contains("lighter") == false && free?.contains("spending") == false)
    }
}

@Suite("Free tier admin usage")
struct FreeTierAdminUsageTests {
    private let now = UsageFixture.now

    private func facts(state: String? = nil, pause: AriaDemoPauseText? = nil, free: Bool = true,
                       member: Bool = false) throws -> AdminUsageFacts {
        var replacing: [String: Any?] = [:]
        if free { replacing["plan"] = ["tier": "free", "credits_per_day": 120] }
        let config = try member ? UsageFixture.memberAdminConfig(replacing: replacing)
                                : UsageFixture.adminConfig(replacing: replacing)
        var top: [String: Any?] = [:]
        if let state { top["state"] = state }
        let board = try UsageFixture.adminDashboard(top: top)
        let allowance = try UsageFixture.allowance(top: ["tier": free ? "free" : "professional"])
        return try #require(AdminUsageFacts(dashboard: board, config: config, allowance: allowance,
                                            locale: UsageFixture.english, pause: pause))
    }

    @Test func theHeadingNamesTheFreeTierAndNeverResetsAtMidnight() throws {
        let heading = AdminUsageHeadingBuilder.build(try facts())
        #expect(heading.plan == AriaUsageConfig.freeTierName)
        #expect(heading.facts.contains(AriaAllowanceSummary.Figures.rollingLine))
        for fact in heading.facts { #expect(!fact.contains("00:00 UTC") && !fact.contains("Resets")) }
        let paid = AdminUsageHeadingBuilder.build(try facts(free: false))
        #expect(paid.plan != AriaUsageConfig.freeTierName)
    }

    @Test func onlyThePauseIsAnAlertAndItHasNoPlanActions() throws {
        let ok = try facts(state: "ok")
        let notice = try facts(state: "notice")
        #expect(AdminUsageAlertBuilder.build(ok) == nil)
        #expect(AdminUsageAlertBuilder.build(notice) == nil)
        let pause = AriaDemoPauseText.make(resumesAt: now.addingTimeInterval(7200), freeTier: nil, now: now,
                                           timeZone: TimeZone(identifier: "UTC")!, locale: UsageFixture.english)
        for state in ["overage", "capped"] {
            let paused = try facts(state: state, pause: pause)
            let alert = try #require(AdminUsageAlertBuilder.build(paused))
            #expect(alert.title == pause.headline && alert.body == pause.detail && alert.actions.isEmpty)
        }
    }

    @Test func theFreeCardsAreOneWindowTileAndNoMoneyOrMeters() throws {
        let f = try facts(state: "ok")
        let tiles = AdminUsageKPIBuilder.build(f)
        #expect(tiles.map(\.id) == [.today])
        #expect(tiles.first?.label == String(localized: "Last \(24) hours"))
        #expect(!f.seesMoney && !f.showLimitCard && f.trial == nil && f.upgradeTier == nil)
        #expect(AdminUsageMetersBuilder.state(f, allowance: nil, phase: .loaded) == .hidden)
        let member = try facts(member: true)
        let paidMember = try facts(free: false, member: true)
        #expect(AdminUsageMemberLimitBuilder.footerNote(member) == nil)
        #expect(AdminUsageMemberLimitBuilder.footerNote(paidMember) != nil)
    }
}
