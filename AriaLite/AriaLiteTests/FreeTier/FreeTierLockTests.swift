//
//  FreeTierLockTests.swift
//  AriaLiteTests
//
//  Created by Giovanni Michele on 25/11/26.
//
//  Il blocco della demo lato backend: un 402 `demo_ended` su qualunque chiamata blocca subito, senza uscire e
//  tenendo l'azienda; l'avvio su un'azienda bloccata finisce lo stesso; si sblocca solo una lettura di GET /v1/me
//  che lo dice; la pausa arriva dal rifiuto e se ne va con /v1/me; dopo la scelta del piano un 402 in ritardo non
//  riblocca.
//

import Foundation
import Testing
@testable import AriaLite

extension BackendTests {
    @Suite("Free tier lock")
    struct FreeTierLock {
        private let server = StubServer.shared

        init() { TestEnv.reset() }

        private static let ended = #"{"detail":{"code":"demo_ended","reason":"time","ended_at":"2026-12-15T00:00:00Z","is_owner":false,"owner_name":"Ada Rossi"}}"#
        private static let paused = #"{"detail":{"code":"demo_daily_limit","resumes_at":"2030-01-01T09:00:00Z","is_owner":true}}"#

        private static func me(_ freeTier: String) -> String {
            #"{"id":"u1","membership":{"role":"owner","restricted":false},"freeTier":\#(freeTier)}"#
        }

        private static let lockedTier = #"{"phase":"ended","endsOn":"2026-12-14","daysLeft":0,"locked":true,"isOwner":true,"ownerName":"Ada Rossi","canChoosePlan":true,"pausedToday":false}"#
        private static let activeTier = #"{"phase":"active","endsOn":"2026-12-14","daysLeft":5,"locked":false,"isOwner":true,"canChoosePlan":true,"pausedToday":false}"#

        @Test func a402DemoEndedLocksAtOnceWithoutSigningOut() async throws {
            let (backend, _) = try await TestEnv.signedInStore()
            server.route("GET /v1/me", .json(Self.me(Self.lockedTier)))
            server.route("GET /v1/assets", .json(Self.ended, status: 402))

            await #expect(throws: AriaError.self) { let _: AriaJSON = try await backend.api.get("v1/assets") }

            #expect(await TestEnv.waitUntil { backend.isDemoLocked })
            #expect(backend.isSignedIn && backend.activeCompanyId == "c1", "nessuna uscita, l'azienda resta")
            #expect(backend.lastError == nil, "nessun errore globale")
            #expect(await TestEnv.waitUntil { backend.freeTier?.locked == true }, "rilegge GET /v1/me")
            #expect(backend.canChoosePlan, "da /v1/me vale canChoosePlan, non is_owner del rifiuto")
        }

        @Test func bootstrapOnALockedCompanyFinishesAndReadsTheLock() async throws {
            TestEnv.stubSignIn(plants: .json(Self.ended, status: 402))
            server.route("GET /v1/me", .json(Self.me(Self.lockedTier)))
            let backend = AriaBackend()
            try await TestEnv.requestLink(backend)
            try await backend.completeSignIn(with: AriaSignInLink(token: "t"))

            #expect(backend.isSignedIn && backend.activeCompanyId == "c1")
            #expect(backend.lastError == nil)
            #expect(await TestEnv.waitUntil { backend.isDemoLocked })
        }

        @Test func onlyAMeReadUnlocks() async throws {
            let (backend, _) = try await TestEnv.signedInStore()
            server.route("GET /v1/me", .json(Self.me(Self.lockedTier)))
            await backend.refreshMembership()
            #expect(backend.isDemoLocked)

            // Una lettura fallita non sblocca.
            server.route("GET /v1/me", .json(#"{"detail":"boom"}"#, status: 500))
            await backend.refreshMembership()
            #expect(backend.isDemoLocked)

            server.route("GET /v1/me", .json(Self.me("null")))
            await backend.refreshMembership()
            #expect(!backend.isDemoLocked && backend.freeTier == nil)
        }

        @Test func thePauseComesFromTheRefusalAndLeavesWithMe() async throws {
            let (backend, _) = try await TestEnv.signedInStore()
            server.route("GET /v1/me", .json(Self.me(#"{"phase":"active","locked":false,"pausedToday":true,"canChoosePlan":true}"#)))
            server.route("POST /v1/usage/estimate", .json(Self.paused, status: 402))

            await #expect(throws: AriaError.self) {
                let _: AriaJSON = try await backend.api.call(.post("v1/usage/estimate"))
            }
            #expect(await TestEnv.waitUntil { backend.isDemoPaused })
            #expect(!backend.isDemoLocked, "la pausa non blocca")

            server.route("GET /v1/me", .json(Self.me(Self.activeTier)))
            await backend.refreshMembership()
            #expect(!backend.isDemoPaused && backend.dailyLimitRefusal == nil)
        }

        @Test func aMeReadAfterTheRefusalGivesTheResumeTime() async throws {
            let (backend, _) = try await TestEnv.signedInStore()
            // Il rifiuto dice un'ora; GET /v1/me, letto dopo, ne dice un'altra (la pausa si è spostata): vale /v1/me.
            server.route("GET /v1/me", .json(Self.me(#"{"phase":"active","endsOn":"2030-12-14","locked":false,"pausedToday":true,"resumesAt":"2030-01-02T09:00:00Z"}"#)))
            backend.noteFreeTier(AriaFreeTierRefusal(code: .dailyLimit, resumesAt: AriaDate.parse("2030-01-01T09:00:00Z")))
            #expect(backend.dailyLimitRefusal != nil, "subito, prima di /v1/me")

            #expect(await TestEnv.waitUntil { backend.dailyLimitRefusal == nil })
            #expect(backend.isDemoPaused)
            let model = AriaDemoPauseBannerViewModel(backend: backend)
            #expect(model.resumesAt == AriaDate.parse("2030-01-02T09:00:00Z"))
        }

        @Test func thePauseReReadRetriesWhileTheServerStillSaysPaused() async throws {
            let (backend, _) = try await TestEnv.signedInStore()
            // L'ora della ripresa è passata ma il server dice ancora "in pausa": si rilegge di nuovo, poi basta.
            server.route("GET /v1/me", .json(Self.me(#"{"phase":"active","locked":false,"pausedToday":true,"resumesAt":"2020-01-01T09:00:00Z"}"#)))
            await backend.refreshMembership()
            let model = AriaDemoPauseBannerViewModel(backend: backend)
            var sleeps = 0
            await model.refreshWhenResumed { _ in
                sleeps += 1
                if sleeps == 3 { server.route("GET /v1/me", .json(Self.me(Self.activeTier))) }
            }
            #expect(sleeps == 3, "due riletture ancora in pausa, la terza la chiude")
            #expect(!backend.isDemoPaused)
        }

        @Test func aLate402AfterChoosingAPlanDoesNotLockAgain() async throws {
            let (backend, _) = try await TestEnv.signedInStore()
            server.route("GET /v1/me", .json(Self.me(Self.lockedTier)))
            await backend.refreshMembership()
            #expect(backend.isDemoLocked)

            server.route("GET /v1/me", .json(Self.me("null")))
            await backend.planChosen()
            #expect(!backend.isDemoLocked)

            backend.noteFreeTier(AriaFreeTierRefusal(code: .demoEnded))
            #expect(!backend.isDemoLocked, "altri processi possono rispondere 402 per qualche secondo")
        }

        @Test func anotherCompanyForgetsTheDemo() async throws {
            let (backend, _) = try await TestEnv.signedInStore()
            server.route("GET /v1/me", .json(Self.me(Self.lockedTier)))
            await backend.refreshMembership()
            #expect(backend.isDemoLocked)

            server.route("GET /v1/me", .json(Self.me("null")))
            await backend.selectCompany("c2")
            #expect(!backend.isDemoLocked && backend.freeTier == nil)
        }
    }
}
