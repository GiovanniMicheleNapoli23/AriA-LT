//
//  TrialNoticeTests.swift
//  AriaLiteTests
//
//  Created by Giovanni Michele on 09/12/26.
//
//  Gli avvisi della prova nella chat (contratto "Trial settings on the phone apps", §7): quali righe della casella
//  si mostrano (`trial_days_left` della prova in corso, `trial_ended` senza blocco), con quali parole, e quando la
//  casella si legge: solo per chi può scegliere il piano, mai da bloccati, e senza rileggerla a ogni rientro.
//

import Foundation
import Testing
@testable import AriaLite

@Suite("Trial notices")
struct TrialNoticeTests {
    private let english = Locale(identifier: "en_US")
    private let trial = AriaUsageTrial(startsOn: "2026-12-01", endsOn: "2026-12-14", daysLeft: 3, locksAtEnd: true)

    private func row(_ id: String, _ kind: String, _ params: [String: String], read: Bool = false,
                     at created: String = "2026-12-11T08:00:00Z") -> AriaInboxNotification {
        AriaInboxNotification(id: id, kind: kind, read: read, createdAt: AriaDate.parse(created), params: params)
    }

    @Test func daysLeftUsesTheRowsNumberAndDate() {
        let notice = AriaTrialNotice.newest(in: [row("n1", "trial_days_left", ["days_left": "3", "ends_on": "2026-12-14"])],
                                            trial: trial, locale: english)

        #expect(notice == AriaTrialNotice(id: "n1", title: "3 days left in your trial", body: "Your trial ends on Dec 14."))
    }

    @Test func oneDayIsSingular() {
        #expect(AriaTrialNotice.daysLeftTitle("1") == "1 day left in your trial")
    }

    @Test(arguments: ["0", "-2", "soon", "2.5", ""])
    func withoutAPositiveWholeNumberItSaysEndingSoon(raw: String) {
        #expect(AriaTrialNotice.daysLeftTitle(raw) == "Your trial is ending soon")
    }

    @Test func aRowOfAnotherTrialEndIsNotShown() {
        // La fine è stata spostata, o la riga è di una prova passata: `ends_on` non è quello della prova in corso.
        let stale = row("n1", "trial_days_left", ["days_left": "3", "ends_on": "2026-11-30"])
        #expect(AriaTrialNotice.newest(in: [stale], trial: trial, locale: english) == nil)
        #expect(AriaTrialNotice.newest(in: [row("n2", "trial_days_left", ["days_left": "3", "ends_on": "2026-12-14"])],
                                       trial: nil, locale: english) == nil, "senza una prova in corso")
    }

    @Test func aTrialThatEndedWithoutLockingAsksToChooseAPlan() {
        let notice = AriaTrialNotice.newest(in: [row("n1", "trial_ended", ["ended_on": "2026-12-14", "locks": "false"])],
                                            trial: nil, locale: english)

        #expect(notice == AriaTrialNotice(id: "n1", title: "Your trial has ended",
                                          body: "Your free trial is over. Choose a plan to carry on."))
    }

    @Test func aLockingEndIsTheLockScreensFaceNotABanner() {
        let locking = row("n1", "trial_ended", ["ended_on": "2026-12-14", "locks": "true"])
        #expect(AriaTrialNotice.newest(in: [locking], trial: nil, locale: english) == nil)
    }

    @Test func onlyTheNewestUnreadRowIsShownAndUnknownKindsAreSkipped() {
        let rows = [
            row("old", "trial_days_left", ["days_left": "3", "ends_on": "2026-12-14"], at: "2026-12-11T08:00:00Z"),
            row("new", "trial_days_left", ["days_left": "1", "ends_on": "2026-12-14"], at: "2026-12-13T08:00:00Z"),
            row("read", "trial_days_left", ["days_left": "1", "ends_on": "2026-12-14"], read: true, at: "2026-12-13T09:00:00Z"),
            row("other", "kb_warning", [:], at: "2026-12-13T10:00:00Z"),
            row("future", "something_new", [:], at: "2026-12-13T11:00:00Z"),
        ]

        #expect(AriaTrialNotice.newest(in: rows, trial: trial, locale: english)?.id == "new")
    }

    @Test func theInboxToleratesUnknownKindsAndBadRows() throws {
        // `days_left` è una stringa, `locks` un booleano; una riga senza id si salta senza far fallire le altre.
        let inbox = try JSONDecoder().decode(AriaInbox.self, from: Data(#"""
        {"notifications":[
          {"id":"n1","kind":"trial_days_left","read":false,"created_at":"2026-12-11T08:00:00Z","title":"3 days left in your trial","params":{"days_left":"3","ends_on":"2026-12-14"},"link":"/settings/usage"},
          {"id":"n2","kind":"trial_ended","read":false,"params":{"ended_on":"2026-12-14","locks":true},"link":"/choose-plan"},
          {"kind":"broken"},
          {"id":"n3","kind":"a_kind_from_the_future","params":{"x":{"nested":1}}}
        ],"unread_count":3}
        """#.utf8))

        #expect(inbox.notifications.map(\.id) == ["n1", "n2", "n3"])
        #expect(inbox.notifications[0].params == ["days_left": "3", "ends_on": "2026-12-14"])
        #expect(inbox.notifications[1].params["locks"] == "true")
    }

    @Test func theConfigCarriesLocksAtEnd() throws {
        let config = try UsageFixture.decode(AriaUsageConfig.self,
            #"{"trial":{"starts_on":"2026-12-01","ends_on":"2026-12-14","days_left":9,"locks_at_end":true}}"#)
        #expect(config.trial == AriaUsageTrial(startsOn: "2026-12-01", endsOn: "2026-12-14", daysLeft: 9, locksAtEnd: true))
        let older = try UsageFixture.decode(AriaUsageConfig.self, #"{"trial":{"ends_on":"2026-12-14"}}"#)
        #expect(older.trial?.locksAtEnd == false, "assente (server precedente): non blocca")
    }
}

extension BackendTests {
    @Suite("Trial notice in the chat")
    @MainActor
    struct TrialNoticeChat {
        private let server = StubServer.shared
        private let inbox = "GET /v1/notifications"

        init() { TestEnv.reset() }

        private static let rows = #"{"notifications":[{"id":"n1","kind":"trial_days_left","read":false,"created_at":"2026-12-11T08:00:00Z","params":{"days_left":"3","ends_on":"2026-12-14"}},{"id":"n9","kind":"kb_warning","read":false}]}"#
        private static let trialConfig = #"{"trial":{"starts_on":"2026-12-01","ends_on":"2026-12-14","days_left":3,"locks_at_end":true}}"#

        private func backend(role: String, trialEnded: String = "null") async throws -> AriaBackend {
            server.route("GET /v1/me", .json(#"{"id":"u1","membership":{"role":"\#(role)","restricted":false},"trialEnded":\#(trialEnded)}"#))
            server.route("GET /v1/usage/config", .json(Self.trialConfig))
            server.route(inbox, .json(Self.rows))
            let (backend, _) = try await TestEnv.signedInStore()
            await backend.refreshMembership()
            await backend.usage.loadConfig(force: true)
            return backend
        }

        @Test func anOwnerSeesTheNoticeAndClosingItMarksOnlyThatRowRead() async throws {
            let model = AriaTrialNoticeViewModel(backend: try await backend(role: "owner"))
            server.route("POST /v1/notifications/n1/read", .json("{}"))

            await model.load()

            #expect(model.notice?.id == "n1")
            #expect(model.notice?.title.contains("3") == true)
            #expect(model.rows.map(\.id) == ["n1"], "le righe che l'app non mostra non si tengono")

            await model.close()
            #expect(model.notice == nil, "sparisce subito")
            #expect(server.calls("POST /v1/notifications/n1/read").count == 1)
            #expect(server.calls.allSatisfy { !$0.path.hasSuffix("read-all") }, "mai read-all")
        }

        @Test func whoCannotChooseAPlanNeverReadsTheInbox() async throws {
            let model = AriaTrialNoticeViewModel(backend: try await backend(role: "member"))

            await model.load()

            #expect(server.calls(inbox).isEmpty, "le righe vanno solo agli Owner: nessuna chiamata")
            #expect(model.notice == nil)
        }

        @Test func aCompanyOnItsOwnPlanNeverReadsTheInbox() async throws {
            // Né in prova né senza piano: non può esserci un avviso di prova, quindi nessuna chiamata.
            let backend = try await backend(role: "owner")
            server.route("GET /v1/usage/config", .json(#"{"tier_source":"assignment","plan":{"tier":"professional"}}"#))
            await backend.usage.loadConfig(force: true)
            let model = AriaTrialNoticeViewModel(backend: backend)

            await model.load()

            #expect(server.calls(inbox).isEmpty)
            #expect(model.notice == nil)
        }

        @Test func aTrialThatEndedWithoutAPlanStillShowsItsNotice() async throws {
            let backend = try await backend(role: "owner")
            server.route("GET /v1/usage/config", .json(#"{"tier_source":"unassigned_fallback","plan":{"tier":"basic"}}"#))
            server.route(inbox, .json(#"{"notifications":[{"id":"n5","kind":"trial_ended","read":false,"params":{"ended_on":"2026-12-14","locks":false}}]}"#))
            await backend.usage.loadConfig(force: true)
            let model = AriaTrialNoticeViewModel(backend: backend)

            await model.load()

            #expect(model.notice?.id == "n5")
            #expect(model.notice?.body == "Your free trial is over. Choose a plan to carry on.")
        }

        @Test func aLockedCompanyDoesNotReadTheInbox() async throws {
            let locked = #"{"endedOn":"2026-12-14","canChoosePlan":true,"ownerName":"Ada Rossi"}"#
            let model = AriaTrialNoticeViewModel(backend: try await backend(role: "owner", trialEnded: locked))

            await model.load()

            #expect(server.calls(inbox).isEmpty)
        }

        @Test func comingBackToTheChatDoesNotReadTheInboxAgain() async throws {
            let model = AriaTrialNoticeViewModel(backend: try await backend(role: "owner"))

            await model.load()
            await model.load()
            await model.load()

            #expect(server.calls(inbox).count == 1, "entro la freschezza di una sezione non si richiede")
        }

        @Test func choosePlanOpensTheAppsOwnPicker() async throws {
            let model = AriaTrialNoticeViewModel(backend: try await backend(role: "owner"))
            model.choosePlan()
            #expect(model.isChoosingPlan)
        }
    }
}
