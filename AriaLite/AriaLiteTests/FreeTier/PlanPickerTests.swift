//
//  PlanPickerTests.swift
//  AriaLiteTests
//
//  Created by Giovanni Michele on 25/11/26.
//
//  Il selettore del piano (contratto §7): i prezzi di listino, e la macchina a stati su ogni risposta di
//  POST /v1/companies/{id}/plan-choice (200, 402 demo_ended, 403 plan_choice_owner_only, 409 not_on_free_tier, altro).
//

import Foundation
import Testing
@testable import AriaLite

@Suite("Plan options")
struct PlanOptionTests {
    private let us = Locale(identifier: "en_US")

    @Test func theThreePlansComeInOrderWithTheirListPrices() {
        let list = AriaPublicPriceList(published: true, currency: "EUR", tiers: [
            AriaPublicTier(key: "basic", price: 99), AriaPublicTier(key: "basic_plus", price: 199),
            AriaPublicTier(key: "professional", price: 349), AriaPublicTier(key: "enterprise"),
        ])
        let options = AriaPlanOption.make(list: list, locale: us)
        #expect(options.map(\.name) == ["Basic", "Basic Plus", "Professional"])
        #expect(options.map(\.price) == ["€99", "€199", "€349"])
        #expect(options.map(\.buttonTitle) == ["Choose Basic", "Choose Basic Plus", "Choose Professional"])
    }

    @Test func aMissingOrNonPositivePriceHidesThePrice() {
        let list = AriaPublicPriceList(published: true, currency: "EUR", tiers: [
            AriaPublicTier(key: "basic"), AriaPublicTier(key: "basic_plus", price: 0),
        ])
        #expect(AriaPlanOption.make(list: list, locale: us).map(\.price) == [nil, nil, nil])
        #expect(AriaPlanOption.make(list: nil, locale: us).map(\.price) == [nil, nil, nil])
    }
}

extension BackendTests {
    @Suite("Plan picker")
    @MainActor
    struct PlanPicker {
        private let server = StubServer.shared
        private let choice = "POST /v1/companies/c1/plan-choice"

        init() { TestEnv.reset() }

        private static func me(_ freeTier: String) -> Reply {
            .json(#"{"id":"u1","membership":{"role":"owner","restricted":false},"freeTier":\#(freeTier)}"#)
        }

        private static let locked = #"{"phase":"ended","locked":true,"isOwner":true,"canChoosePlan":true,"ownerName":"Ada Rossi"}"#

        private func lockedBackend() async throws -> AriaBackend {
            let (backend, _) = try await TestEnv.signedInStore()
            server.route("GET /v1/me", Self.me(Self.locked))
            await backend.refreshMembership()
            #expect(backend.isDemoLocked)
            return backend
        }

        private func refusal(_ code: String, status: Int, extra: String = "") -> Reply {
            .json(#"{"detail":{"code":"\#(code)"\#(extra)}}"#, status: status)
        }

        @Test func aChoiceUnlocksAndClosesThePicker() async throws {
            let backend = try await lockedBackend()
            server.route(choice, .json(#"{"plan_request":{"plan":"professional"},"free_tier":null}"#))
            server.route("GET /v1/me", Self.me("null"))
            let model = AriaPlanPickerViewModel(backend: backend, pollInterval: .milliseconds(20))

            await model.submit(.professional)

            #expect(model.isFinished)
            #expect(!backend.isDemoLocked)
            #expect(server.calls(choice).last?.json?["plan"] as? String == "professional")
            #expect(server.calls(choice).last?.header("company-id") == "c1")
        }

        @Test func aServerStillLockedKeepsOpeningUntilMeSaysUnlocked() async throws {
            let backend = try await lockedBackend()
            server.route(choice, .json(#"{"plan_request":{"plan":"basic"},"free_tier":null}"#))
            let model = AriaPlanPickerViewModel(backend: backend, pollInterval: .milliseconds(20))
            let before = server.calls("GET /v1/me").count

            let task = Task { await model.submit(.basic) }
            #expect(await TestEnv.waitUntil { model.isOpening && server.calls("GET /v1/me").count >= before + 3 })
            #expect(!model.isFinished, "GET /v1/me dice ancora bloccato: resta 'Opening AriA…'")
            #expect(!model.showsPlans)

            server.route("GET /v1/me", Self.me("null"))
            await task.value
            #expect(model.isFinished)
            #expect(!backend.isDemoLocked)
        }

        @Test func demoEndedMeansTheCallerIsNotTheOwner() async throws {
            let backend = try await lockedBackend()
            server.route(choice, refusal("demo_ended", status: 402, extra: #","is_owner":false,"owner_name":"Ada Rossi""#))
            let model = AriaPlanPickerViewModel(backend: backend)

            await model.submit(.basic)

            #expect(model.phase == .ownerOnly)
            #expect(!model.showsPlans)
            #expect(model.ownerOnlyMessage == "Only Ada Rossi can choose a plan")
            #expect(!model.isFinished)
            #expect(backend.isDemoLocked, "l'azienda resta bloccata: sotto il selettore c'è la schermata degli altri")
        }

        @Test func ownerOnlyHidesTheButtons() async throws {
            let backend = try await lockedBackend()
            server.route(choice, refusal("plan_choice_owner_only", status: 403, extra: #","owner_name":"Bianca Verdi""#))
            let model = AriaPlanPickerViewModel(backend: backend)

            await model.submit(.basic)

            #expect(model.phase == .ownerOnly && !model.showsPlans)
            #expect(model.ownerOnlyMessage == "Only Bianca Verdi can choose a plan")
        }

        @Test func ownerOnlyWithoutAnyNameSaysTheCompanysOwner() async throws {
            let (backend, _) = try await TestEnv.signedInStore()
            server.route(choice, refusal("plan_choice_owner_only", status: 403))
            let model = AriaPlanPickerViewModel(backend: backend)

            await model.submit(.basic)

            #expect(model.ownerOnlyMessage == "Only the company's owner can choose a plan")
        }

        @Test func notOnFreeTierRereadsMeAndCloses() async throws {
            let (backend, _) = try await TestEnv.signedInStore()
            server.route(choice, refusal("not_on_free_tier", status: 409))
            server.route("GET /v1/me", Self.me("null"))
            let model = AriaPlanPickerViewModel(backend: backend)
            let before = server.calls("GET /v1/me").count

            await model.submit(.basic)

            #expect(model.isFinished)
            #expect(server.calls("GET /v1/me").count > before)
        }

        @Test func anyOtherErrorKeepsTheButtonsAndAllowsATry() async throws {
            let backend = try await lockedBackend()
            server.route(choice, .json(#"{"detail":"boom"}"#, status: 500))
            let model = AriaPlanPickerViewModel(backend: backend)

            await model.submit(.basic)

            #expect(model.phase == .choosing)
            #expect(model.showsPlans)
            #expect(model.errorMessage == "We could not save your choice. Try again.")
            #expect(!model.isFinished)

            server.route(choice, .json(#"{"plan_request":{"plan":"basic"},"free_tier":null}"#))
            server.route("GET /v1/me", Self.me("null"))
            await model.submit(.basic)
            #expect(model.isFinished)
            #expect(model.errorMessage == nil, "il secondo tentativo toglie l'errore")
        }

        @Test func aNetworkFailureIsTheSameGenericError() async throws {
            let backend = try await lockedBackend()
            server.route(choice, .failing(.notConnectedToInternet))
            let model = AriaPlanPickerViewModel(backend: backend)

            await model.submit(.professional)

            #expect(model.errorMessage == "We could not save your choice. Try again.")
            #expect(model.showsPlans)
        }

        @Test func withoutAnActiveCompanyNothingIsSent() async throws {
            let backend = AriaBackend()
            let model = AriaPlanPickerViewModel(backend: backend)

            await model.submit(.basic)

            #expect(server.calls(choice).isEmpty)
            #expect(model.errorMessage == "We could not save your choice. Try again.")
        }

        @Test func pricesComeFromThePublicListAndAFailureLeavesThemOut() async throws {
            let (backend, _) = try await TestEnv.signedInStore()
            server.route("GET /v1/public/price-list", .json(#"{"published":true,"currency":"EUR","tiers":[{"key":"basic","price":"99"},{"key":"professional","price":"349"}]}"#))
            let model = AriaPlanPickerViewModel(backend: backend)
            #expect(model.options.allSatisfy { $0.price == nil })

            await model.loadPrices()

            #expect(model.options.first { $0.plan == .basic }?.price != nil)
            #expect(model.options.first { $0.plan == .basicPlus }?.price == nil)

            server.route("GET /v1/public/price-list", .json("{}", status: 500))
            let failing = AriaPlanPickerViewModel(backend: backend)
            await failing.loadPrices()
            #expect(failing.options.allSatisfy { $0.price == nil })
        }
    }
}
