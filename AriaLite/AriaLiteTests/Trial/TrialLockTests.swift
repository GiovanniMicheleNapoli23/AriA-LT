//
//  TrialLockTests.swift
//  AriaLiteTests
//
//  Created by Giovanni Michele on 07/12/26.
//
//  Il blocco di fine prova (contratto "Trial settings on the phone apps", §3): come si legge (`trialEnded` di
//  GET /v1/me, il `detail` di un 402 `trial_ended`, l'ultimo evento di uno stream) e cosa fa il backend. Un 402 su
//  qualunque chiamata blocca subito, senza uscire e tenendo l'azienda; l'avvio su un'azienda bloccata finisce lo
//  stesso; si sblocca solo una lettura di GET /v1/me che lo dice; dopo la scelta del piano un 402 in ritardo non
//  riblocca.
//

import Foundation
import Testing
@testable import AriaLite

@Suite("Trial lock model")
struct TrialLockModelTests {
    private static let refusal = #"{"error":{"type":"http_error","message":"This company's trial has ended. An Owner can choose a plan to continue.","code":402,"request_id":"r"},"detail":{"code":"trial_ended","message":"This company's trial has ended. An Owner can choose a plan to continue.","ended_on":"2026-12-14","can_choose_plan":false,"owner_name":"Ada Rossi"}}"#

    @Test func theRefusalIsReadFromDetail() throws {
        let lock = try #require(AriaTrialEnded(data: Data(Self.refusal.utf8)))

        #expect(lock == AriaTrialEnded(endedOn: "2026-12-14", canChoosePlan: false, ownerName: "Ada Rossi"))
    }

    @Test func meCarriesTheSameThingInCamelCase() throws {
        let me = try JSONDecoder().decode(AriaMe.self, from: Data(
            #"{"id":"u1","trialEnded":{"endedOn":"2026-12-14","canChoosePlan":true,"ownerName":"Ada Rossi"}}"#.utf8))

        #expect(me.trialEnded == AriaTrialEnded(endedOn: "2026-12-14", canChoosePlan: true, ownerName: "Ada Rossi"))
    }

    @Test func aNullOrMissingTrialEndedIsNoLock() throws {
        #expect(try JSONDecoder().decode(AriaMe.self, from: Data(#"{"id":"u1","trialEnded":null}"#.utf8)).trialEnded == nil)
        #expect(try JSONDecoder().decode(AriaMe.self, from: Data(#"{"id":"u1"}"#.utf8)).trialEnded == nil)
    }

    @Test func aBadFieldKeepsTheLockAndDoesNotBreakMe() throws {
        let me = try JSONDecoder().decode(AriaMe.self, from: Data(
            #"{"id":"u1","trialEnded":{"endedOn":20261214,"canChoosePlan":"yes","ownerName":"  "}}"#.utf8))

        #expect(me.trialEnded == AriaTrialEnded(), "bloccata lo stesso, senza giorno, senza scelta e senza nome")
    }

    @Test func onlyTheCodeDecides() {
        // Regola 2: i 402 sono tre, lo stato non basta.
        #expect(AriaTrialEnded(data: Data(#"{"detail":{"code":"storage_full"}}"#.utf8)) == nil)
        #expect(AriaTrialEnded(data: Data(#"{"error":{"type":"spend_cap_reached","code":402}}"#.utf8)) == nil)
        #expect(AriaTrialEnded(data: Data(#"{"detail":"Payment required"}"#.utf8)) == nil)
        #expect(AriaTrialEnded(data: Data(#"{"detail":{"code":"trial_ended"}}"#.utf8)) == AriaTrialEnded())
    }

    @Test func httpCheckThrowsTheLockAndKeepsTheSpendCap() {
        let url = URL(string: "https://api.test/v1/work-orders")!
        func response(_ status: Int) -> HTTPURLResponse { HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil)! }

        #expect {
            try AriaHTTP.check(response(402), Data(Self.refusal.utf8))
        } throws: { error in
            if case .trialEnded(let lock)? = error as? AriaError { lock.ownerName == "Ada Rossi" } else { false }
        }
        #expect {
            try AriaHTTP.check(response(402), Data(#"{"error":{"type":"spend_cap_reached","code":402}}"#.utf8))
        } throws: { error in
            if case .spendCapReached? = error as? AriaError { true } else { false }
        }
    }

    @Test func theLastEventOfARunStreamIsTheLockNotALostRight() throws {
        let line = try JSONDecoder().decode(AriaJSON.self, from: Data(
            #"{"type":"permission_denied","detail":{"code":"trial_ended","message":"…","ended_on":"2026-12-14","can_choose_plan":true,"owner_name":"Ada Rossi"}}"#.utf8))

        guard case .trialEnded(let lock)? = AdminAgentStudioAPI.accessError(in: line) else {
            Issue.record("atteso il blocco di fine prova")
            return
        }
        #expect(lock == AriaTrialEnded(endedOn: "2026-12-14", canChoosePlan: true, ownerName: "Ada Rossi"))
    }
}

extension BackendTests {
    @Suite("Trial lock")
    struct TrialLock {
        private let server = StubServer.shared

        init() { TestEnv.reset() }

        private static let refused = #"{"error":{"type":"http_error","message":"x","code":402,"request_id":"r"},"detail":{"code":"trial_ended","message":"x","ended_on":"2026-12-14","can_choose_plan":false,"owner_name":"Ada Rossi"}}"#

        private static func me(_ trialEnded: String) -> String {
            #"{"id":"u1","membership":{"role":"owner","restricted":false},"trialEnded":\#(trialEnded)}"#
        }

        private static let lockedOwner = #"{"endedOn":"2026-12-14","canChoosePlan":true,"ownerName":"Ada Rossi"}"#

        @Test func a402TrialEndedLocksAtOnceWithoutSigningOut() async throws {
            let (backend, _) = try await TestEnv.signedInStore()
            server.route("GET /v1/me", .json(Self.me(Self.lockedOwner)))
            server.route("GET /v1/assets", .json(Self.refused, status: 402))

            await #expect(throws: AriaError.self) { let _: AriaJSON = try await backend.api.get("v1/assets") }

            #expect(await TestEnv.waitUntil { backend.isTrialLocked })
            #expect(backend.isSignedIn && backend.activeCompanyId == "c1", "nessuna uscita, l'azienda resta")
            #expect(backend.lastError == nil, "nessun errore globale")
            #expect(await TestEnv.waitUntil { backend.trialEnded != nil }, "rilegge GET /v1/me")
            #expect(backend.canChoosePlan, "da /v1/me vale canChoosePlan, non quello del rifiuto")
            #expect(backend.trialLock?.endedOn == "2026-12-14")
        }

        @Test func theRefusalAloneSaysWhoCanChooseUntilMeAnswers() async throws {
            let (backend, _) = try await TestEnv.signedInStore()
            // GET /v1/me non risponde (599): resta il rifiuto, con il suo nome e il suo `can_choose_plan`.
            backend.noteTrialEnded(AriaTrialEnded(endedOn: "2026-12-14", canChoosePlan: false, ownerName: "Ada Rossi"))

            #expect(backend.isTrialLocked)
            #expect(!backend.canChoosePlan)
            #expect(backend.trialLock?.ownerName == "Ada Rossi")
        }

        @Test func manyRefusalsAreOneLock() async throws {
            let (backend, _) = try await TestEnv.signedInStore()
            server.route("GET /v1/me", .json(Self.me(Self.lockedOwner)))
            server.route("GET /v1/assets", .json(Self.refused, status: 402))
            server.route("GET /v1/work-orders", .json(Self.refused, status: 402))

            await #expect(throws: AriaError.self) { let _: AriaJSON = try await backend.api.get("v1/assets") }
            await #expect(throws: AriaError.self) { let _: AriaJSON = try await backend.api.get("v1/work-orders") }
            backend.handle(AriaError.trialEnded(AriaTrialEnded()))

            #expect(await TestEnv.waitUntil { backend.trialEnded != nil })
            #expect(backend.isTrialLocked && backend.lastError == nil)
        }

        @Test func bootstrapOnALockedCompanyFinishesAndReadsTheLock() async throws {
            TestEnv.stubSignIn(plants: .json(Self.refused, status: 402))
            server.route("GET /v1/me", .json(Self.me(Self.lockedOwner)))
            let backend = AriaBackend()
            try await TestEnv.requestLink(backend)
            try await backend.completeSignIn(with: AriaSignInLink(token: "t"))

            #expect(backend.isSignedIn && backend.activeCompanyId == "c1")
            #expect(backend.lastError == nil)
            #expect(await TestEnv.waitUntil { backend.isTrialLocked })
        }

        @Test func onlyAMeReadUnlocks() async throws {
            let (backend, _) = try await TestEnv.signedInStore()
            server.route("GET /v1/me", .json(Self.me(Self.lockedOwner)))
            await backend.refreshMembership()
            #expect(backend.isTrialLocked)

            // Una lettura fallita non sblocca.
            server.route("GET /v1/me", .json(#"{"detail":"boom"}"#, status: 500))
            await backend.refreshMembership()
            #expect(backend.isTrialLocked)

            server.route("GET /v1/me", .json(Self.me("null")))
            await backend.refreshMembership()
            #expect(!backend.isTrialLocked && backend.trialEnded == nil)
        }

        @Test func aLate402AfterChoosingAPlanDoesNotLockAgain() async throws {
            let (backend, _) = try await TestEnv.signedInStore()
            server.route("GET /v1/me", .json(Self.me(Self.lockedOwner)))
            await backend.refreshMembership()
            #expect(backend.isTrialLocked)

            server.route("GET /v1/me", .json(Self.me("null")))
            await backend.planChosen()
            #expect(!backend.isTrialLocked)

            backend.noteTrialEnded(AriaTrialEnded(endedOn: "2026-12-14"))
            #expect(!backend.isTrialLocked, "altri processi possono rispondere 402 per qualche secondo")
            #expect(AriaBackend.unlockGrace == .seconds(10), "come la web")
        }

        @Test func aBurstOfRefusalsCostsOneReadOfMeAndTheLockScreenAddsNone() async throws {
            let (backend, _) = try await TestEnv.signedInStore()
            server.route("GET /v1/me", .json(Self.me(Self.lockedOwner)))
            server.route("GET /v1/assets", .json(Self.refused, status: 402))
            // Fuori dalla finestra in cui GET /v1/me è "appena letto".
            try await Task.sleep(for: .milliseconds(2100))
            let before = server.calls("GET /v1/me").count

            // Otto schermate rifiutate insieme, più gli errori che arrivano a `handle`.
            await withTaskGroup(of: Void.self) { group in
                for _ in 0..<8 {
                    group.addTask { let _: AriaJSON? = try? await backend.api.get("v1/assets") }
                }
            }
            for _ in 0..<4 { backend.handle(AriaError.trialEnded(AriaTrialEnded())) }
            #expect(await TestEnv.waitUntil { backend.trialEnded != nil })

            // La schermata del blocco si apre: GET /v1/me è appena stato letto, non lo richiede.
            let model = AriaTrialLockViewModel(backend: backend, signOut: {}, pollInterval: .seconds(30))
            let watching = Task { await model.watch() }
            try await Task.sleep(for: .milliseconds(150))
            watching.cancel()
            await watching.value

            #expect(server.calls("GET /v1/me").count == before + 1, "una lettura sola, quanti che siano i rifiuti")
        }

        @Test func sitesRefusedByAStaleLockAnswerAreAskedAgainOnce() async throws {
            // App aperta da bloccata: gli stabilimenti non si sono mai letti.
            TestEnv.stubSignIn(plants: .json(Self.refused, status: 402))
            server.route("GET /v1/me", .json(Self.me(Self.lockedOwner)))
            let backend = AriaBackend()
            try await TestEnv.requestLink(backend)
            try await backend.completeSignIn(with: AriaSignInLink(token: "t"))
            #expect(await TestEnv.waitUntil { backend.trialEnded != nil })
            #expect(backend.plants.isEmpty)
            backend.unlockRetryDelay = .milliseconds(30)

            // Sbloccata, ma un altro processo del server risponde ancora 402 alla prima richiesta degli stabilimenti.
            server.route("GET /v1/me", .json(Self.me("null")))
            server.route("GET /v1/plants", .json(Self.refused, status: 402), .json(#"[{"id":"p1","name":"Plant 1","code":"P1"}]"#))
            await backend.planChosen()

            #expect(!backend.isTrialLocked)
            #expect(await TestEnv.waitUntil { backend.plants.map(\.id) == ["p1"] }, "richiesti di nuovo a tolleranza scaduta")
            #expect(!backend.isTrialLocked, "il 402 in ritardo non ha ribloccato")
        }

        @Test func anotherCompanyForgetsTheLock() async throws {
            let (backend, _) = try await TestEnv.signedInStore()
            server.route("GET /v1/me", .json(Self.me(Self.lockedOwner)))
            await backend.refreshMembership()
            #expect(backend.isTrialLocked)

            server.route("GET /v1/me", .json(Self.me("null")))
            await backend.selectCompany("c2")
            #expect(!backend.isTrialLocked && backend.trialEnded == nil)
        }

        // MARK: Stream e coda dell'operatore

        @Test func aTrialEndedLineEndsTheRunLocksAndDoesNotReconnect() async throws {
            let (backend, _) = try await TestEnv.signedInStore()
            server.route("GET /v1/me", .json(Self.me(Self.lockedOwner)))
            let events = "GET /v1/agent-studio/workflow-runs/r1/events"
            server.route(events, .json("""
            {"type":"permission_denied","detail":{"code":"trial_ended","message":"x","ended_on":"2026-12-14","can_choose_plan":true,"owner_name":"Ada Rossi"}}

            """))

            let viewModel = AdminAgentStudioRunViewModel(backend: backend, source: .attach(runId: "r1"), workflowId: nil,
                                                         onActivityChanged: {})
            await viewModel.run()

            #expect(server.calls(events).count == 1, "è il blocco: lo stream non si riapre")
            #expect(!viewModel.isActive)
            #expect(backend.isTrialLocked)
        }

        @Test func aLockedCompanyKeepsTheOperatorsQueuedWorkAndSendsItAfterTheUnlock() async throws {
            let (backend, store) = try await TestEnv.signedInStore()
            let step = "PUT /v1/work-orders/o1/steps/s1"
            server.route("GET /v1/work-orders/o1", .json(TestEnv.orderJSON(withProcedure: true)))
            guard case .found? = await store.detail(of: "o1") else {
                Issue.record("dettaglio non caricato")
                return
            }
            _ = await store.report(.done(note: nil), step: "s1", of: "o1")
            #expect(store.pendingCount == 1)

            // Il blocco arriva sul primo invio: la modifica resta in coda, senza avvisi di rifiuto.
            server.route("GET /v1/me", .json(Self.me(Self.lockedOwner)))
            server.route(step, .json(Self.refused, status: 402))
            await store.flush()
            #expect(backend.isTrialLocked)
            #expect(store.pendingCount == 1, "i dati restano")
            #expect(store.syncIssues.isEmpty)

            // Bloccata: la coda non parte più (ogni chiamata darebbe 402).
            let sent = server.calls(step).count
            await store.flush()
            #expect(server.calls(step).count == sent)

            // Sbloccata: parte.
            server.route("GET /v1/me", .json(Self.me("null")))
            server.route("GET /v1/plants", .json(#"[{"id":"p1","name":"Plant 1","code":"P1"}]"#))
            await backend.planChosen()
            #expect(!backend.isTrialLocked)
            // Subito dopo la scelta un altro processo del server può rispondere ancora 402: la coda resta e si riprova.
            await store.flush()
            #expect(store.pendingCount == 1 && !backend.isTrialLocked)

            server.route(step, .json(TestEnv.stepJSON()))
            await store.flush()
            #expect(store.pendingCount == 0)
        }

        @Test func theLockIsNotARejectedChange() {
            #expect(AriaWorkOrderStore.classify(AriaError.trialEnded(AriaTrialEnded())) == .companyLocked)
        }

        @Test func signOutForgetsTheLock() async throws {
            let (backend, _) = try await TestEnv.signedInStore()
            server.route("GET /v1/me", .json(Self.me(Self.lockedOwner)))
            await backend.refreshMembership()
            #expect(backend.isTrialLocked)

            await backend.signOut()
            #expect(!backend.isTrialLocked)
        }
    }
}
