//
//  TrialUsageTests.swift
//  AriaLiteTests
//
//  Created by Giovanni Michele on 09/12/26.
//
//  La prova nelle pagine dei crediti e dell'uso (contratto "Trial settings on the phone apps", §4–§7): lo spazio di un
//  piano che ferma i caricamenti (`kb_uploads_at_cap: refuse`), lo stop giornaliero nella pagina dei crediti, e
//  [Choose a plan] che apre il selettore dell'app solo a chi può scegliere.
//

import Foundation
import Testing
@testable import AriaLite

private typealias Fx = UsageFixture

@Suite("Trial on the usage pages")
struct TrialUsageTests {
    // MARK: Spazio

    private func storageCard(_ changes: [String: Any], refuse: Bool) throws -> AdminUsageStorageCard {
        var storage: [String: Any] = ["used_bytes": 4_600_000_000, "included_bytes": 5_000_000_000, "addon_bytes": 0, "share": "0.92",
                                      "state": "warning", "mode": "bill_addon", "price_per_gb_month": "4.8",
                                      "tier_source": "assignment", "plan_kind": "std"]
        storage.merge(changes) { _, new in new }
        let allowance = try Fx.adminAllowance(top: ["storage": storage])
        let plan: [String: Any] = ["tier": "professional", "credits_per_day": 25, "kb_uploads_at_cap": refuse ? "refuse" : "allow"]
        let facts = try Fx.adminFacts(config: Fx.adminConfig(replacing: ["plan": plan]), allowance: allowance)
        let storageFacts = try #require(allowance.storage)
        return try #require(AdminUsageStorageBuilder.card(facts, storageFacts))
    }

    @Test func aPlanThatStopsUploadsNeverSaysTheyKeepWorking() throws {
        let stops = "Uploads stop when your plan's storage is full."
        let full = "Your plan's storage is full. Remove documents to make room."

        let paid = try storageCard([:], refuse: true)
        #expect(paid.notice?.body == "4.6 GB of 5 GB used. \(stops)")
        let trial = try storageCard(["plan_kind": "trial"], refuse: true)
        #expect(trial.notice?.body == "4.6 GB used of the 5 GB in your trial. \(stops) Choose a plan to get more room.")
        let contract = try storageCard(["mode": "allow_and_notify"], refuse: true)
        #expect(contract.notice?.body == "4.6 GB used of the 5 GB in your contract. \(stops) Contact sales to raise it.")

        let over: [String: Any] = ["used_bytes": 5_400_000_000, "state": "over_cap", "share": "1.08"]
        #expect(try storageCard(over, refuse: true).notice?.body == "0.4 GB over 5 GB. \(full)")
        #expect(try storageCard(over.merging(["plan_kind": "trial"]) { _, new in new }, refuse: true).notice?.body
            == "0.4 GB over the 5 GB in your trial. \(full) Or choose a plan for more storage.")

        for card in [paid, trial, contract] {
            #expect(card.notice?.body.localizedCaseInsensitiveContains("keep working") == false)
            #expect(card.notice?.body.localizedCaseInsensitiveContains("billed") == false)
        }
    }

    @Test func aPlanThatAllowsUploadsKeepsItsWording() throws {
        #expect(try storageCard([:], refuse: false).notice?.body.contains("uploads keep working") == true)
    }

    @Test func theStorageCardSaysUploadsStopWhileThereIsStillRoom() throws {
        let roomy: [String: Any] = ["used_bytes": 2_100_000_000, "state": "ok", "share": "0.42"]
        #expect(try storageCard(roomy, refuse: true).uploadsNote == "Uploads stop when your plan's storage is full.")
        #expect(try storageCard(roomy, refuse: false).uploadsNote == nil)
    }

    @Test func aTrialsStorageActionOpensTheAppsPickerOnlyForWhoCanChoose() throws {
        let trial = try storageCard(["plan_kind": "trial"], refuse: true)
        #expect(trial.action == AdminUsagePlanChoice.action)

        let allowance = try Fx.adminAllowance(top: ["storage": ["used_bytes": 4_600_000_000, "included_bytes": 5_000_000_000,
                                                               "state": "warning", "tier_source": "assignment", "plan_kind": "trial"]])
        let admin = try #require(AdminUsageFacts(dashboard: Fx.adminDashboard(), config: Fx.adminConfig(), allowance: allowance,
                                                 locale: Fx.english, canChoosePlan: false))
        let storage = try #require(allowance.storage)
        let card = try #require(AdminUsageStorageBuilder.card(admin, storage))
        #expect(card.action == nil)
    }

    // MARK: Pagina dei crediti

    @Test func aCappedTrialThatStopsSaysWhenTodaysCreditsStartAgain() throws {
        let allowance = try Fx.allowance(top: ["state": "capped", "trial": ["ends_on": "2026-12-14", "days_left": 9],
                                               "today": ["credits": "120", "resets_at": "2026-12-04T00:00:00Z"]])

        let stops = try #require(AriaAllowanceSummary.make(allowance, now: Fx.now, locale: Fx.english, canManagePlan: true,
                                                           stopsAtCap: true)?.alert)
        #expect(stops.title == "Today's credits are used up")
        #expect(stops.body == "Today's credits start again at 00:00 UTC on December 4.")

        // Un piano che al limite degrada tiene le parole di sempre.
        let degrades = try #require(AriaAllowanceSummary.make(allowance, now: Fx.now, locale: Fx.english, canManagePlan: true)?.alert)
        #expect(degrades.title == "Free trial credits used up")
    }

    @Test func aCompanyWithoutAPlanRunsOnThePlanTheServerNames() throws {
        #expect(AriaPlanName.noPlanAssignedNotBilled(runningOn: "team_2027")
            == "No plan is assigned yet; your company runs on team_2027. Extra credits are not billed, and work continues as usual.")
    }
}

extension BackendTests {
    @Suite("Choose a plan on the usage pages")
    @MainActor
    struct TrialUsagePlanChoice {
        private let server = StubServer.shared

        init() { TestEnv.reset() }

        private func backend(role: String, trial: Bool) async throws -> AriaBackend {
            server.route("GET /v1/me", .json(#"{"id":"u1","membership":{"role":"\#(role)","restricted":false}}"#))
            server.route("GET /v1/usage/config", .json(trial
                ? #"{"can_manage_plan":true,"trial":{"ends_on":"2026-12-14","days_left":9,"locks_at_end":true}}"#
                : #"{"can_manage_plan":true,"tier_source":"assignment"}"#))
            let (backend, _) = try await TestEnv.signedInStore()
            await backend.refreshMembership()
            await backend.usage.loadConfig(force: true)
            return backend
        }

        @Test func theCreditsPageOffersItToAnOwnerDuringTheTrialOnly() async throws {
            let owner = AriaCreditsViewModel(backend: try await backend(role: "owner", trial: true))
            #expect(owner.offersPlanChoice)
            owner.choosePlan()
            #expect(owner.showsPlanPicker)

            // Un admin è "titolare" per la config, ma la scelta è solo dell'Owner.
            let admin = AriaCreditsViewModel(backend: try await backend(role: "admin", trial: true))
            #expect(!admin.offersPlanChoice)
            admin.choosePlan()
            #expect(!admin.showsPlanPicker)

            #expect(!AriaCreditsViewModel(backend: try await backend(role: "owner", trial: false)).offersPlanChoice,
                    "fuori dalla prova non c'è il bottone")
        }

        @Test func theUsagePagesButtonOpensThePickerNotAMail() async throws {
            let model = AdminUsageViewModel(backend: try await backend(role: "owner", trial: true))
            var opened: [URL] = []
            let choice = AdminUsagePlanChoice.action

            model.perform(AdminUsageAlertAction(kind: .plan(choice.url), label: choice.label), scrollToLimit: {},
                          open: { opened.append($0) })

            #expect(model.showsPlanPicker)
            #expect(opened.isEmpty, "il link interno non va al sistema")

            // Ogni altro link (la mail alle vendite) continua ad aprirsi.
            let mail = try #require(URL(string: "mailto:sales@example.test?subject=x"))
            model.perform(AdminUsageAlertAction(kind: .plan(mail), label: "Upgrade"), scrollToLimit: {}, open: { opened.append($0) })
            #expect(opened == [mail])
        }
    }
}
