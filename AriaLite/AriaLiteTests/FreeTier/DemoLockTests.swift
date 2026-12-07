//
//  DemoLockTests.swift
//  AriaLiteTests
//
//  Created by Giovanni Michele on 25/11/26.
//
//  La schermata di blocco della demo gratuita (contratto "The Free plan on the phone apps", §4): le parole per
//  l'Owner e per gli altri (con e senza nome), il cambio azienda, l'uscita e la rilettura di GET /v1/me ogni 30 s.
//

import Foundation
import Testing
@testable import AriaLite

@Suite("Demo lock copy")
struct DemoLockCopyTests {
    @Test func theOwnerSeesTheChoosePlanCopy() {
        let copy = AriaDemoLockCopy.make(canChoosePlan: true, ownerName: "Ada Rossi")
        #expect(copy.title == "Your free demo has ended.")
        #expect(copy.body == "Liked what you saw? Choose a plan to keep using AriA. Your data is kept.")
    }

    @Test func everyoneElseSeesTheOwnersName() {
        let copy = AriaDemoLockCopy.make(canChoosePlan: false, ownerName: "Ada Rossi")
        #expect(copy.title == "Your company's free demo has ended.")
        #expect(copy.body == "Ada Rossi (owner) can choose a plan to keep using AriA.")
    }

    @Test(arguments: [nil, "", "   "] as [String?])
    func withoutAnOwnerNameTheCopyDoesNotInventOne(name: String?) {
        let copy = AriaDemoLockCopy.make(canChoosePlan: false, ownerName: name)
        #expect(copy.body == "Its owner can choose a plan to keep using AriA.")
    }

    @Test func theOwnerNameDoesNotChangeTheOwnerCopy() {
        #expect(AriaDemoLockCopy.make(canChoosePlan: true, ownerName: nil)
                == AriaDemoLockCopy.make(canChoosePlan: true, ownerName: "Ada Rossi"))
    }
}

extension BackendTests {
    @Suite("Demo lock")
    @MainActor
    struct DemoLock {
        private let server = StubServer.shared

        init() { TestEnv.reset() }

        private static func me(_ freeTier: String) -> Reply {
            .json(#"{"id":"u1","membership":{"role":"member","restricted":false},"freeTier":\#(freeTier)}"#)
        }

        private static let lockedNotOwner = #"{"phase":"ended","locked":true,"isOwner":false,"canChoosePlan":false,"ownerName":"Ada Rossi"}"#
        private static let lockedOwner = #"{"phase":"ended","locked":true,"isOwner":true,"canChoosePlan":true,"ownerName":"Ada Rossi"}"#

        private func lockedBackend(_ freeTier: String) async throws -> AriaBackend {
            let (backend, _) = try await TestEnv.signedInStore()
            server.route("GET /v1/me", Self.me(freeTier))
            await backend.refreshMembership()
            return backend
        }

        @Test func theCopyFollowsCanChoosePlan() async throws {
            let owner = AriaDemoLockViewModel(backend: try await lockedBackend(Self.lockedOwner), signOut: {})
            #expect(owner.canChoosePlan)
            #expect(owner.copy.title == "Your free demo has ended.")

            let other = AriaDemoLockViewModel(backend: try await lockedBackend(Self.lockedNotOwner), signOut: {})
            #expect(!other.canChoosePlan)
            #expect(other.copy.body == "Ada Rossi (owner) can choose a plan to keep using AriA.")
        }

        @Test func aMissingOwnerNameUsesTheNoNameCopy() async throws {
            let json = #"{"phase":"ended","locked":true,"canChoosePlan":false,"ownerName":null}"#
            let model = AriaDemoLockViewModel(backend: try await lockedBackend(json), signOut: {})
            #expect(model.copy.body == "Its owner can choose a plan to keep using AriA.")
        }

        @Test func onlyWhoCanChooseOpensThePicker() async throws {
            let other = AriaDemoLockViewModel(backend: try await lockedBackend(Self.lockedNotOwner), signOut: {})
            other.choosePlan()
            #expect(!other.showsPlanPicker)

            let owner = AriaDemoLockViewModel(backend: try await lockedBackend(Self.lockedOwner), signOut: {})
            owner.choosePlan()
            #expect(owner.showsPlanPicker)
        }

        @Test func signOutCallsTheClosure() async throws {
            var signedOut = 0
            let model = AriaDemoLockViewModel(backend: try await lockedBackend(Self.lockedNotOwner),
                                              signOut: { signedOut += 1 })
            model.logout()
            #expect(signedOut == 1)
        }

        @Test func oneCompanyHasNoSwitchMenu() async throws {
            let model = AriaDemoLockViewModel(backend: try await lockedBackend(Self.lockedOwner), signOut: {})
            #expect(!model.showsCompanySwitch)
        }

        @Test func withTwoCompaniesThePersonSwitchesWithoutSigningOut() async throws {
            TestEnv.stubSignIn(companies: #"[{"id":"c1","name":"Acme","myRole":"owner"},{"id":"c2","name":"Beta","myRole":"member"}]"#)
            let backend = AriaBackend()
            try await TestEnv.requestLink(backend)
            try await backend.completeSignIn(with: AriaSignInLink(token: "t"))
            server.route("GET /v1/me", Self.me(Self.lockedNotOwner))
            await backend.refreshMembership()

            var signedOut = 0
            let model = AriaDemoLockViewModel(backend: backend, signOut: { signedOut += 1 })
            #expect(model.showsCompanySwitch)
            #expect(model.switchableCompanies.count == 2)

            let other = try #require(model.switchableCompanies.first { $0.id != model.activeCompanyId })
            await model.switchCompany(other.id)
            #expect(backend.activeCompanyId == other.id)
            #expect(signedOut == 0)
            #expect(backend.isSignedIn)
        }

        @Test func aCompanyWithoutAppAccessIsNotOffered() async throws {
            TestEnv.stubSignIn(companies: #"[{"id":"c1","name":"Acme","myRole":"owner"},{"id":"c2","name":"Beta","myRole":"member","appAccess":false}]"#)
            let backend = AriaBackend()
            try await TestEnv.requestLink(backend)
            try await backend.completeSignIn(with: AriaSignInLink(token: "t"))
            let model = AriaDemoLockViewModel(backend: backend, signOut: {})
            #expect(!model.showsCompanySwitch)
        }

        @Test func watchReadsMeNowAndEveryInterval() async throws {
            let backend = try await lockedBackend(Self.lockedNotOwner)
            let model = AriaDemoLockViewModel(backend: backend, signOut: {}, pollInterval: .milliseconds(20))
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
            #expect(backend.isDemoLocked)
            let model = AriaDemoLockViewModel(backend: backend, signOut: {}, pollInterval: .milliseconds(20))
            server.route("GET /v1/me", Self.me("null"))

            let task = Task { await model.watch() }
            #expect(await TestEnv.waitUntilAsync { !backend.isDemoLocked })
            task.cancel()
            await task.value
        }
    }
}
