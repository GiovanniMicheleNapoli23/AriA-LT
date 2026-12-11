//
//  PlanPickerTests.swift
//  AriaLiteTests
//
//  Created by Giovanni Michele on 25/11/26.
//
//  Il selettore del piano (contratto "Trial settings on the phone apps", §4): i piani sono i `tiers` del listino
//  pubblico, nell'ordine del server, con una chiave che l'app non conosce mostrata com'è; e la macchina a stati su
//  ogni risposta di POST /v1/companies/{id}/plan-choice (200, 402 trial_ended, 403, 422 plan_not_on_sale, 503, altro).
//

import Foundation
import Testing
@testable import AriaLite

@Suite("Plan options")
struct PlanOptionTests {
    private let us = Locale(identifier: "en_US")

    @Test func everyTierOfTheListIsOfferedInTheServersOrder() {
        let list = AriaPublicPriceList(published: true, currency: "EUR", tiers: [
            AriaPublicTier(key: "free", price: 0, priceBasis: "per_month"),
            AriaPublicTier(key: "basic", price: 99, priceBasis: "per_user_month"),
            AriaPublicTier(key: "team_2027", price: 1200, priceBasis: "per_contract"),
            AriaPublicTier(key: "enterprise"),
        ])
        let options = AriaPlanOption.make(list: list, locale: us)

        #expect(options.map(\.key) == ["free", "basic", "team_2027", "enterprise"], "nessuno aggiunto, nessuno tolto")
        #expect(options.map(\.name) == ["free", "Basic", "team_2027", "Enterprise"], "una chiave sconosciuta si mostra com'è")
        #expect(options.map(\.price) == ["€0 per month", "€99 per user / month", "€1,200 per contract", "Price on request"])
        #expect(options.map(\.buttonTitle) == ["Choose free", "Choose Basic", "Choose team_2027", "Choose Enterprise"])
    }

    @Test func aPriceWithoutABasisOrACurrencyIsNotInvented() {
        let tier = AriaPublicTier(key: "basic", price: 99)
        #expect(AriaPlanOption.priceLine(tier, currency: "EUR", locale: us) == "€99", "base sconosciuta: solo l'importo")
        #expect(AriaPlanOption.priceLine(tier, currency: nil, locale: us) == "Price on request", "senza valuta l'app non ne suppone una")
    }

    @Test func aRepeatedKeyCountsOnce() {
        let list = AriaPublicPriceList(published: true, currency: "EUR",
                                       tiers: [AriaPublicTier(key: "basic", price: 99), AriaPublicTier(key: "basic", price: 1)])
        #expect(AriaPlanOption.make(list: list, locale: us).map(\.key) == ["basic"])
    }

    @Test func planNamesComeFromOneTableAndNoKeyIsSpecial() {
        #expect(AriaPlanName.of("basic_plus") == "Basic Plus")
        #expect(AriaPlanName.of("enterprise_ar_plus") == "Enterprise AR+")
        #expect(AriaPlanName.of("free") == "free")
        #expect(AdminUsageWords.planName("starter_2027") == "starter_2027")
        #expect(AdminUsersSeatsWording.planName("starter_2027") == "starter_2027")
        #expect(AriaTrialOffer.tierName("starter_2027") == "starter_2027")
        #expect(AriaPlanName.noPlanAssigned(runningOn: "basic_plus") == "No plan is assigned yet; your company runs on Basic Plus.")
        #expect(AriaPlanName.noPlanAssigned(runningOn: nil) == "No plan is assigned yet.")
    }
}

extension BackendTests {
    @Suite("Plan picker")
    @MainActor
    struct PlanPicker {
        private let server = StubServer.shared
        private let choice = "POST /v1/companies/c1/plan-choice"
        private let prices = "GET /v1/public/price-list"

        init() {
            TestEnv.reset()
            server.route(prices, .json(Self.list))
        }

        private static let list = #"{"published":true,"currency":"EUR","tiers":[{"key":"basic","price":"99","price_basis":"per_user_month"},{"key":"professional","price":"349","price_basis":"per_user_month"},{"key":"enterprise"}]}"#
        /// La risposta del contratto: `requested_at` finisce con `+00:00`.
        private static let chosen = #"{"plan_request":{"plan":"professional","requested_at":"2026-12-15T09:12:03.418123+00:00"}}"#

        private static func me(_ trialEnded: String, role: String = "owner") -> Reply {
            .json(#"{"id":"u1","membership":{"role":"\#(role)","restricted":false},"trialEnded":\#(trialEnded)}"#)
        }

        private static let locked = #"{"endedOn":"2026-12-14","canChoosePlan":true,"ownerName":"Ada Rossi"}"#

        private func lockedBackend() async throws -> AriaBackend {
            let (backend, _) = try await TestEnv.signedInStore()
            server.route("GET /v1/me", Self.me(Self.locked))
            await backend.refreshMembership()
            #expect(backend.isTrialLocked)
            return backend
        }

        private func refusal(_ code: String, status: Int, extra: String = "") -> Reply {
            .json(#"{"error":{"type":"http_error","code":\#(status)},"detail":{"code":"\#(code)"\#(extra)}}"#, status: status)
        }

        private func loaded(_ backend: AriaBackend) async -> AriaPlanPickerViewModel {
            let model = AriaPlanPickerViewModel(backend: backend)
            await model.loadPlans()
            return model
        }

        // MARK: Listino

        @Test func thePlansAreTheTiersOfThePriceList() async throws {
            let model = await loaded(try await TestEnv.signedInStore().backend)

            #expect(model.phase == .choosing && model.showsPlans)
            #expect(model.options.map(\.key) == ["basic", "professional", "enterprise"])
            #expect(model.subtitle == "Pick the plan your company continues on.")
        }

        @Test func aListThatCannotBeReadOffersARetry() async throws {
            let (backend, _) = try await TestEnv.signedInStore()
            server.route(prices, .json("{}", status: 500))
            let model = await loaded(backend)

            #expect(model.phase == .unavailable && model.canRetryLoading && !model.showsPlans)
            #expect(model.statusMessage == "The plans could not be loaded.")

            server.route(prices, .json(Self.list))
            await model.loadPlans()
            #expect(model.phase == .choosing && model.options.count == 3)
        }

        @Test func anUnpublishedOrEmptyListOffersNoPlan() async throws {
            let (backend, _) = try await TestEnv.signedInStore()
            server.route(prices, .json(#"{"published":false}"#))
            let unpublished = await loaded(backend)
            #expect(unpublished.phase == .notPublished && unpublished.options.isEmpty)
            #expect(unpublished.statusMessage == "The plans are not available yet. Try again later.")

            server.route(prices, .json(#"{"published":true,"currency":"EUR","tiers":[]}"#))
            let empty = await loaded(backend)
            #expect(empty.phase == .empty)
            #expect(empty.statusMessage == "No plan is on sale right now. Try again later.")
        }

        @Test func aPlanThatIsNotInTheListIsNeverSent() async throws {
            let model = await loaded(try await TestEnv.signedInStore().backend)

            await model.submit("basic_plus")

            #expect(server.calls(choice).isEmpty)
            #expect(model.phase == .choosing)
        }

        // MARK: Scelta

        @Test func aChoiceOnALockedCompanyRereadsMeAndClosesWhenUnlocked() async throws {
            let backend = try await lockedBackend()
            let model = await loaded(backend)
            server.route(choice, .json(Self.chosen))
            server.route("GET /v1/me", Self.me("null"))

            await model.submit("professional")

            #expect(model.isChosen && model.isFinished)
            #expect(!backend.isTrialLocked)
            #expect(model.statusMessage == "Plan chosen. Thank you.")
            #expect(server.calls(choice).last?.json?["plan"] as? String == "professional", "la chiave va com'è nel listino")
            #expect(server.calls(choice).last?.header("company-id") == "c1")
        }

        @Test func aServerStillLockedKeepsTheLockUntilMeSaysUnlocked() async throws {
            let backend = try await lockedBackend()
            let model = await loaded(backend)
            server.route(choice, .json(Self.chosen))

            await model.submit("professional")

            // GET /v1/me dice ancora bloccato (un altro processo del server): il blocco resta, senza lampeggiare.
            #expect(model.isChosen && model.isOpening && !model.isFinished)
            #expect(backend.isTrialLocked)

            // La rilettura della schermata del blocco lo toglie: il selettore non ne fa una sua.
            server.route("GET /v1/me", Self.me("null"))
            await backend.refreshMembership()
            #expect(model.isFinished && !backend.isTrialLocked)
        }

        @Test func aChoiceDuringTheTrialThanksAndStaysOpen() async throws {
            let (backend, _) = try await TestEnv.signedInStore()
            let model = await loaded(backend)
            server.route(choice, .json(Self.chosen))

            await model.submit("basic")

            #expect(model.isChosen && !model.isOpening)
            #expect(!model.isFinished, "non era bloccata: si chiude con Done, non da sola")
        }

        @Test func trialEndedMeansTheCallerIsNotAnOwner() async throws {
            let backend = try await lockedBackend()
            let model = await loaded(backend)
            server.route(choice, refusal("trial_ended", status: 402, extra: #","ended_on":"2026-12-14","can_choose_plan":false,"owner_name":"Ada Rossi""#))

            await model.submit("basic")

            #expect(model.phase == .notOwner && !model.showsPlans)
            #expect(model.statusMessage == "Ask Ada Rossi to choose a plan")
            #expect(backend.isTrialLocked, "l'azienda resta bloccata: sotto il selettore c'è la schermata degli altri")
        }

        @Test(arguments: [#"{"detail":"Insufficient role"}"#,
                          #"{"detail":{"code":"permission_denied","message":"x"}}"#,
                          #"{"detail":{"code":"operation_forbidden"}}"#])
        func a403HidesTheButtonsWhateverItsBody(body: String) async throws {
            let model = await loaded(try await TestEnv.signedInStore().backend)
            server.route(choice, .json(body, status: 403))

            await model.submit("basic")

            #expect(model.phase == .notOwner && !model.showsPlans)
            #expect(model.statusMessage == "Ask an Owner to choose a plan")
        }

        @Test func aPlanNoLongerOnSaleSaysSoAndReloadsTheList() async throws {
            let model = await loaded(try await TestEnv.signedInStore().backend)
            server.route(choice, refusal("plan_not_on_sale", status: 422))
            server.route(prices, .json(#"{"published":true,"currency":"EUR","tiers":[{"key":"professional","price":"349","price_basis":"per_user_month"}]}"#))
            let before = server.calls(prices).count

            await model.submit("basic")

            #expect(model.noticeMessage == "That plan is not on sale any more. Pick another one.")
            #expect(server.calls(prices).count == before + 1, "il listino si rilegge")
            #expect(model.phase == .choosing)
            #expect(model.options.map(\.key) == ["professional"], "il piano tolto dalla vendita non c'è più")
        }

        @Test func a503OrAnyOtherErrorKeepsTheButtonsForARetry() async throws {
            let backend = try await lockedBackend()
            let model = await loaded(backend)
            server.route(choice, .json(#"{"detail":"Prices are unavailable"}"#, status: 503))

            await model.submit("basic")

            #expect(model.phase == .choosing && model.showsPlans)
            #expect(model.noticeMessage == "The plan could not be chosen. Try again.")

            server.route(choice, .json(Self.chosen))
            server.route("GET /v1/me", Self.me("null"))
            await model.submit("basic")
            #expect(model.isFinished)
            #expect(model.noticeMessage == nil, "il secondo tentativo toglie l'errore")
        }

        @Test func aNetworkFailureIsTheSameGenericError() async throws {
            let model = await loaded(try await lockedBackend())
            server.route(choice, .failing(.notConnectedToInternet))

            await model.submit("professional")

            #expect(model.noticeMessage == "The plan could not be chosen. Try again.")
            #expect(model.showsPlans)
        }

        // MARK: Chi vede [Choose a plan]

        @Test func withoutALockTheRoleDecidesWhoCanChoose() async throws {
            let (backend, _) = try await TestEnv.signedInStore()
            server.route("GET /v1/me", Self.me("null", role: "owner"))
            await backend.refreshMembership()
            #expect(backend.canChoosePlan)

            server.route("GET /v1/me", Self.me("null", role: "admin"))
            await backend.refreshMembership()
            #expect(!backend.canChoosePlan)

            // Da bloccati decide `canChoosePlan` del blocco, anche contro il ruolo che l'app conosce.
            server.route("GET /v1/me", Self.me(#"{"endedOn":"2026-12-14","canChoosePlan":true}"#, role: "admin"))
            await backend.refreshMembership()
            #expect(backend.canChoosePlan)
        }
    }
}
