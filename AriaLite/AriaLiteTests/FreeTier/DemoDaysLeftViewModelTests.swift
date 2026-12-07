//
//  DemoDaysLeftViewModelTests.swift
//  AriaLiteTests
//
//  Created by Giovanni Michele on 25/11/26.
//
//  Il view model dell'avviso dei giorni rimasti con un backend vero (GET /v1/me finto): la casella si legge solo con la
//  demo in corso, il numero è quello di `freeTier.daysLeft`, e la X segna letta quella riga sola.
//

import Foundation
import Testing
@testable import AriaLite

/// Quello che il view model ha chiesto: quante letture della casella e quali righe segnate lette.
private final class Calls {
    var fetches = 0
    var marked: [String] = []
}

extension BackendTests {
    @Suite("Demo days-left banner")
    struct DemoDaysLeftBanner {
        private let server = StubServer.shared

        init() { TestEnv.reset() }

        private func backend(freeTier: String?) async throws -> AriaBackend {
            let backend = try await TestEnv.signedInStore().backend
            let block = freeTier.map { #","freeTier":\#($0)"# } ?? ""
            server.route("GET /v1/me", .json(#"{"id":"u1","membership":{"role":"owner","restricted":false}\#(block)}"#))
            await backend.refreshMembership()
            return backend
        }

        private func tier(phase: String = "active", days: Int = 3, locked: Bool = false) -> String {
            #"{"phase":"\#(phase)","endsOn":"2026-11-28","daysLeft":\#(days),"locked":\#(locked),"canChoosePlan":true}"#
        }

        private func row(_ id: String, read: Bool = false, at stamp: String, endsOn: String = "2026-11-28",
                         days: String = "3") -> AriaInboxNotification {
            AriaInboxNotification(id: id, kind: "demo_days_left", read: read, createdAt: AriaDate.parse(stamp),
                                  params: ["days_left": days, "ends_on": endsOn])
        }

        private func makeModel(_ backend: AriaBackend, rows: [AriaInboxNotification], calls: Calls,
                           failingMark: Bool = false) -> AriaDemoDaysLeftViewModel {
            AriaDemoDaysLeftViewModel(backend: backend, inbox: {
                calls.fetches += 1
                return rows
            }, markRead: { id in
                calls.marked.append(id)
                if failingMark { throw AriaError.serverOffline }
            })
        }

        @Test func showsTheNewestUnreadRowWithTheNumberFromFreeTier() async throws {
            let backend = try await backend(freeTier: tier(days: 3))
            #expect(backend.freeTier?.daysLeft == 3)
            let calls = Calls()
            // La riga dice "1": il numero del testo è quello di /v1/me.
            let model = makeModel(backend, rows: [row("new", at: "2026-11-25T08:00:00Z", days: "1"),
                                              row("old", at: "2026-11-24T08:00:00Z")], calls: calls)

            await model.load()

            #expect(model.banner == AriaDemoDaysLeftViewModel.Banner(id: "new", text: "3 days left in your free demo."))
            #expect(calls.fetches == 1)
        }

        @Test func theLastDayHasItsOwnText() async throws {
            let backend = try await backend(freeTier: tier(days: 0))
            let model = makeModel(backend, rows: [row("a", at: "2026-11-28T08:00:00Z")], calls: Calls())

            await model.load()

            #expect(model.banner?.text == String(localized: "Today is the last day of your free demo."))
        }

        /// Con questa demo la casella non si legge e non c'è nessun avviso.
        private func expectNoRead(freeTier: String?) async throws {
            let backend = try await backend(freeTier: freeTier)
            let calls = Calls()
            let model = makeModel(backend, rows: [row("a", at: "2026-11-25T08:00:00Z")], calls: calls)

            await model.load()

            #expect(calls.fetches == 0)
            #expect(model.banner == nil)
        }

        @Test func neverReadsTheInboxWithoutAFreeTier() async throws {
            try await expectNoRead(freeTier: nil)
        }

        @Test func neverReadsTheInboxOnceTheDemoHasEnded() async throws {
            try await expectNoRead(freeTier: tier(phase: "ended", days: 0))
        }

        @Test func neverReadsTheInboxWhileLocked() async throws {
            try await expectNoRead(freeTier: tier(locked: true))
        }

        @Test func aRowOfAnotherDemoShowsNothing() async throws {
            let backend = try await backend(freeTier: tier())
            let model = makeModel(backend, rows: [row("a", at: "2026-11-25T08:00:00Z", endsOn: "2026-12-05")], calls: Calls())

            await model.load()

            #expect(model.banner == nil)
        }

        @Test func closingMarksOnlyThatRowReadAndHidesTheBanner() async throws {
            let backend = try await backend(freeTier: tier())
            let calls = Calls()
            let model = makeModel(backend, rows: [row("new", at: "2026-11-25T08:00:00Z"),
                                              row("old", at: "2026-11-24T08:00:00Z")], calls: calls)
            await model.load()

            await model.close()

            #expect(calls.marked == ["new"])
            #expect(model.banner == nil, "la riga più vecchia non prende il suo posto")
        }

        @Test func aFailedMarkStillHidesTheBanner() async throws {
            let backend = try await backend(freeTier: tier())
            let calls = Calls()
            let model = makeModel(backend, rows: [row("a", at: "2026-11-25T08:00:00Z")], calls: calls, failingMark: true)
            await model.load()

            await model.close()

            #expect(calls.marked == ["a"])
            #expect(model.banner == nil)
        }

        @Test func theChoosePlanLinkFollowsCanChoosePlan() async throws {
            let owner = try await backend(freeTier: tier())
            #expect(makeModel(owner, rows: [], calls: Calls()).canChoosePlan)

            let member = try await backend(freeTier: #"{"phase":"active","endsOn":"2026-11-28","daysLeft":3,"canChoosePlan":false}"#)
            #expect(!makeModel(member, rows: [], calls: Calls()).canChoosePlan)
        }
    }
}
