//
//  TrialLockScreenTests.swift
//  AriaLiteTests
//
//  Created by Giovanni Michele on 07/12/26.
//
//  La schermata di blocco di fine prova (contratto "Trial settings on the phone apps", §3): le parole per l'Owner e
//  per gli altri (con e senza nome), il passaggio a un'altra azienda, l'uscita e la rilettura di GET /v1/me.
//

import Foundation
import Testing
@testable import AriaLite

@Suite("Trial lock copy")
struct TrialLockCopyTests {
    private static let english = Locale(identifier: "en_US")

    private func copy(_ lock: AriaTrialEnded, company: String? = "Acme") -> AriaTrialLockCopy {
        AriaTrialLockCopy.make(lock: lock, companyName: company, locale: Self.english)
    }

    @Test func theOwnerIsToldToChooseAPlan() {
        let copy = copy(AriaTrialEnded(endedOn: "2026-12-14", canChoosePlan: true, ownerName: "Ada Rossi"))

        #expect(copy.title == "Your trial has ended")
        #expect(copy.company == "Company: Acme")
        #expect(copy.endedOn == "The trial ended on December 14.")
        #expect(copy.body == "Choose a plan to keep using AriA.")
        #expect(copy.ask == nil, "l'Owner non chiede a nessuno")
    }

    @Test func everyoneElseIsToldWhomToAsk() {
        let copy = copy(AriaTrialEnded(endedOn: "2026-12-14", canChoosePlan: false, ownerName: "Ada Rossi"))

        #expect(copy.body == "AriA opens again as soon as a plan is chosen.")
        #expect(copy.ask == "Ask Ada Rossi to choose a plan")
    }

    @Test(arguments: [nil, "", "   "] as [String?])
    func withoutAnOwnerNameItSaysAnOwner(name: String?) {
        #expect(copy(AriaTrialEnded(canChoosePlan: false, ownerName: name)).ask == "Ask an Owner to choose a plan")
    }

    @Test func theLastDayIsAUTCDateWrittenAsItIs() {
        // Il 14 dicembre resta il 14 anche per chi è a ovest di Greenwich.
        #expect(copy(AriaTrialEnded(endedOn: "2026-12-01")).endedOn == "The trial ended on December 1.")
    }

    @Test func aMissingDayOrCompanyHidesItsLine() {
        let copy = copy(AriaTrialEnded(endedOn: nil), company: "  ")

        #expect(copy.endedOn == nil && copy.company == nil)
        #expect(self.copy(AriaTrialEnded(endedOn: "soon")).endedOn == nil)
    }
}

extension BackendTests {
    @Suite("Trial lock screen")
    @MainActor
    struct TrialLockScreen {
        private let server = StubServer.shared

        init() { TestEnv.reset() }

        private static func me(_ trialEnded: String) -> Reply {
            .json(#"{"id":"u1","membership":{"role":"member","restricted":false},"trialEnded":\#(trialEnded)}"#)
        }

        private static let lockedNotOwner = #"{"endedOn":"2026-12-14","canChoosePlan":false,"ownerName":"Ada Rossi"}"#
        private static let lockedOwner = #"{"endedOn":"2026-12-14","canChoosePlan":true,"ownerName":"Ada Rossi"}"#
        private static let twoCompanies = #"[{"id":"c1","name":"Acme","myRole":"owner"},{"id":"c2","name":"Beta","myRole":"member"}]"#

        private func lockedBackend(_ trialEnded: String, companies: String? = nil) async throws -> AriaBackend {
            if let companies { TestEnv.stubSignIn(companies: companies) } else { TestEnv.stubSignIn() }
            let backend = AriaBackend()
            try await TestEnv.requestLink(backend)
            try await backend.completeSignIn(with: AriaSignInLink(token: "t"))
            server.route("GET /v1/me", Self.me(trialEnded))
            await backend.refreshMembership()
            return backend
        }

        @Test func theCopyFollowsCanChoosePlanAndNamesTheCompany() async throws {
            let owner = AriaTrialLockViewModel(backend: try await lockedBackend(Self.lockedOwner), signOut: {})
            #expect(owner.canChoosePlan)
            #expect(owner.copy.company == "Company: Acme")
            #expect(owner.copy.ask == nil)

            let other = AriaTrialLockViewModel(backend: try await lockedBackend(Self.lockedNotOwner), signOut: {})
            #expect(!other.canChoosePlan)
            #expect(other.copy.ask == "Ask Ada Rossi to choose a plan")
        }

        @Test func onlyWhoCanChooseOpensThePicker() async throws {
            let other = AriaTrialLockViewModel(backend: try await lockedBackend(Self.lockedNotOwner), signOut: {})
            other.choosePlan()
            #expect(!other.showsPlanPicker)

            let owner = AriaTrialLockViewModel(backend: try await lockedBackend(Self.lockedOwner), signOut: {})
            owner.choosePlan()
            #expect(owner.showsPlanPicker)
        }

        @Test func signOutCallsTheClosure() async throws {
            var signedOut = 0
            let model = AriaTrialLockViewModel(backend: try await lockedBackend(Self.lockedNotOwner),
                                               signOut: { signedOut += 1 })
            model.logout()
            #expect(signedOut == 1)
        }

        @Test func oneCompanyHasNoSwitchMenu() async throws {
            let model = AriaTrialLockViewModel(backend: try await lockedBackend(Self.lockedOwner), signOut: {})
            #expect(!model.showsCompanySwitch)
        }

        @Test func withTwoCompaniesThePersonSwitchesWithoutSigningOut() async throws {
            let backend = try await lockedBackend(Self.lockedNotOwner, companies: Self.twoCompanies)
            var signedOut = 0
            let model = AriaTrialLockViewModel(backend: backend, signOut: { signedOut += 1 })
            #expect(model.otherCompanies.map(\.id) == ["c2"], "solo le altre: quella bloccata non è una via d'uscita")

            server.route("GET /v1/me", Self.me("null"))
            await model.switchCompany("c2")

            #expect(backend.activeCompanyId == "c2")
            #expect(!backend.isTrialLocked, "l'altra azienda non è bloccata")
            #expect(signedOut == 0 && backend.isSignedIn)
        }

        @Test func aCompanyWithoutAppAccessIsNotOffered() async throws {
            let companies = #"[{"id":"c1","name":"Acme","myRole":"owner"},{"id":"c2","name":"Beta","myRole":"member","appAccess":false}]"#
            let model = AriaTrialLockViewModel(backend: try await lockedBackend(Self.lockedOwner, companies: companies),
                                               signOut: {})
            #expect(!model.showsCompanySwitch)
        }

        @Test func watchReadsMeNowAndEveryInterval() async throws {
            let backend = try await lockedBackend(Self.lockedNotOwner)
            let model = AriaTrialLockViewModel(backend: backend, signOut: {}, pollInterval: .milliseconds(20))
            let before = server.calls("GET /v1/me").count

            let task = Task { await model.watch() }
            #expect(await TestEnv.waitUntilAsync { server.calls("GET /v1/me").count >= before + 3 },
                    "una lettura subito e poi una a ogni intervallo")
            task.cancel()
            await task.value

            let stopped = server.calls("GET /v1/me").count
            try await Task.sleep(for: .milliseconds(120))
            #expect(server.calls("GET /v1/me").count <= stopped + 1, "annullato: non rilegge più")
        }

        @Test func watchEndsTheLockWhenMeSaysUnlocked() async throws {
            let backend = try await lockedBackend(Self.lockedOwner)
            #expect(backend.isTrialLocked)
            let model = AriaTrialLockViewModel(backend: backend, signOut: {}, pollInterval: .milliseconds(20))
            server.route("GET /v1/me", Self.me("null"))

            let task = Task { await model.watch() }
            #expect(await TestEnv.waitUntilAsync { !backend.isTrialLocked })
            task.cancel()
            await task.value
        }
    }
}
