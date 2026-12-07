//
//  PushEnrollmentTests.swift
//  AriaLiteTests
//
//  Created by Giovanni Michele on 07/12/26.
//
//  Le push sul backend (guida "enrolling a mobile device"): il telefono si registra e si toglie
//  (AriaPushEnrollment), la lingua delle notifiche, e il tocco che cambia azienda, sceglie la sezione e segna la
//  notifica letta (AriaPushTapRouter).
//

import Foundation
import Testing
@testable import AriaLite

extension BackendTests {
    @Suite("Push enrollment")
    struct PushEnrollment {
        private let server = StubServer.shared
        private let defaults: UserDefaults
        private let devices = "/v1/me/push-devices"
        private let deviceJSON = #"{"id":"d1","provider":"apns","platform":"ios","client":"mobile","label":"iPhone","apnsEnvironment":"sandbox","bundleId":"x","registeredAt":"2026-12-07T09:00:00.123000Z","lastSentAt":null,"current":true}"#

        init() {
            TestEnv.reset()
            let suite = "aria.tests.push"
            UserDefaults.standard.removePersistentDomain(forName: suite)
            defaults = UserDefaults(suiteName: suite)!
        }

        private func signedIn(companies: String = #"[{"id":"c1","name":"Acme","myRole":"member"}]"#) async throws -> AriaBackend {
            TestEnv.stubSignIn(companies: companies)
            let backend = AriaBackend()
            try await TestEnv.requestLink(backend)
            try await backend.completeSignIn(with: AriaSignInLink(token: "t"))
            return backend
        }

        private func enrollment(_ backend: AriaBackend, timeout: Duration = .seconds(3)) -> AriaPushEnrollment {
            AriaPushEnrollment(backend: backend, defaults: defaults, removalTimeout: timeout)
        }

        // MARK: Registrazione

        @Test func thePhoneRegistersWithTheApnsBodyAndNoCompany() async throws {
            let backend = try await signedIn()
            server.route("PUT \(devices)", .json(deviceJSON))
            let push = enrollment(backend)

            await push.register(token: "ab01")

            let call = try #require(server.calls("PUT \(devices)").first)
            let body = try #require(call.json)
            #expect(Set(body.keys) == ["token", "provider", "platform", "apnsEnvironment", "bundleId", "label"],
                    "una chiave in più è un 422")
            #expect(body["token"] as? String == "ab01")
            #expect(body["provider"] as? String == "apns" && body["platform"] as? String == "ios")
            #expect(body["apnsEnvironment"] as? String == "sandbox", "i test sono una build Debug")
            #expect(body["bundleId"] as? String == Bundle.main.bundleIdentifier)
            #expect((body["label"] as? String)?.isEmpty == false)
            #expect(call.header("Company-Id") == nil, "il dispositivo è della persona, non di un'azienda")
            #expect(push.deviceId == "d1")
        }

        @Test func theSameTokenIsSentOnceAndANewOneAgain() async throws {
            let backend = try await signedIn()
            server.route("PUT \(devices)", .json(deviceJSON))
            let push = enrollment(backend)

            await push.register(token: "ab01")
            await push.register(token: "ab01")
            await push.register(token: nil)
            #expect(server.calls("PUT \(devices)").count == 1)

            await push.register(token: "cd02")
            #expect(server.calls("PUT \(devices)").compactMap { $0.json?["token"] as? String } == ["ab01", "cd02"])
        }

        @Test func aFailedRegistrationStoresNothingAndIsTriedAgain() async throws {
            let backend = try await signedIn()
            server.route("PUT \(devices)", .json(#"{"detail":"boom"}"#, status: 500), .json(deviceJSON))
            let push = enrollment(backend)

            await push.register(token: "ab01")
            #expect(push.deviceId == nil)
            #expect(backend.isSignedIn, "una registrazione fallita non tocca l'accesso")

            await push.register(token: "ab01")
            #expect(push.deviceId == "d1")
        }

        @Test func aNewRunRegistersAgain() async throws {
            let backend = try await signedIn()
            server.route("PUT \(devices)", .json(deviceJSON))

            await enrollment(backend).register(token: "ab01")
            await enrollment(backend).register(token: "ab01")

            #expect(server.calls("PUT \(devices)").count == 2, "a ogni avvio: fa ripartire i 120 giorni")
        }

        // MARK: Uscita

        @Test func signOutDeletesTheStoredDevice() async throws {
            let backend = try await signedIn()
            server.route("PUT \(devices)", .json(deviceJSON))
            server.route("DELETE \(devices)/d1", .noContent)
            let push = enrollment(backend)
            await push.register(token: "ab01")

            await push.signOut()

            let call = try #require(server.calls("DELETE \(devices)/d1").first)
            #expect(call.header("Company-Id") == nil)
            #expect(push.deviceId == nil)
        }

        @Test func theDeviceIdSurvivesARestartUntilSignOut() async throws {
            let backend = try await signedIn()
            server.route("PUT \(devices)", .json(deviceJSON))
            server.route("DELETE \(devices)/d1", .noContent)
            await enrollment(backend).register(token: "ab01")

            await enrollment(backend).signOut()

            #expect(server.calls("DELETE \(devices)/d1").count == 1)
        }

        @Test func withoutARegisteredDeviceNothingIsDeleted() async throws {
            let backend = try await signedIn()

            await enrollment(backend).signOut()

            #expect(server.calls.allSatisfy { $0.method != "DELETE" })
        }

        @Test func signOutDoesNotWaitForASlowServer() async throws {
            let backend = try await signedIn()
            server.route("PUT \(devices)", .json(deviceJSON))
            server.route("DELETE \(devices)/d1", .json("{}", status: 204, delay: 5))
            let push = enrollment(backend, timeout: .milliseconds(100))
            await push.register(token: "ab01")

            let started = ContinuousClock.now
            await push.signOut()

            #expect(ContinuousClock.now - started < .seconds(2))
            #expect(push.deviceId == nil)
        }

        @Test func anEndedSessionForgetsTheDeviceWithoutCalling() async throws {
            let backend = try await signedIn()
            server.route("PUT \(devices)", .json(deviceJSON))
            let push = enrollment(backend)
            await push.register(token: "ab01")
            await backend.signOut()

            await push.signOut()

            #expect(server.calls("DELETE \(devices)/d1").isEmpty)
            #expect(push.deviceId == nil)
        }

        @Test func afterSignOutTheNextPersonRegistersTheSameToken() async throws {
            let backend = try await signedIn()
            server.route("PUT \(devices)", .json(deviceJSON))
            server.route("DELETE \(devices)/d1", .noContent)
            let push = enrollment(backend)
            await push.register(token: "ab01")
            await push.signOut()

            await push.register(token: "ab01")

            #expect(server.calls("PUT \(devices)").count == 2)
        }

        // MARK: Lingua

        @Test func theLanguageIsSentOnceWithOnlyPreferredLocale() async throws {
            let backend = try await signedIn()
            server.route("PATCH /v1/me", .json(#"{"id":"u1"}"#))
            let push = enrollment(backend)

            await push.syncLocale()
            await push.syncLocale()

            let calls = server.calls("PATCH /v1/me")
            #expect(calls.count == 1)
            let body = try #require(calls.first?.json)
            #expect(Set(body.keys) == ["preferredLocale"])
            #expect(body["preferredLocale"] as? String == AriaSignUpLocale.current)
        }

        @Test func theLanguageIsSentAgainAfterSignOut() async throws {
            let backend = try await signedIn()
            server.route("PATCH /v1/me", .json(#"{"id":"u1"}"#))
            let push = enrollment(backend)
            await push.syncLocale()
            await push.signOut()

            await push.syncLocale()

            #expect(server.calls("PATCH /v1/me").count == 2)
        }

        // MARK: Tocco

        /// Il router, con gli ordini che chiede di aprire.
        private final class Opened {
            var tasks: [String] = []
            var workOrders: [String] = []
        }

        private func router(_ backend: AriaBackend) -> (AriaPushTapRouter, Opened) {
            let opened = Opened()
            let router = AriaPushTapRouter(backend: backend, openTask: { opened.tasks.append($0) },
                                           openWorkOrder: { opened.workOrders.append($0) })
            return (router, opened)
        }

        private func readCalls(_ id: String = "n1") async -> [Call] {
            let key = "POST /v1/notifications/\(id)/read"
            _ = await TestEnv.waitUntil { !server.calls(key).isEmpty }
            return server.calls(key)
        }

        @Test func aTappedWorkOrderOpensInTasksAndIsMarkedRead() async throws {
            let backend = try await signedIn()
            server.route("POST /v1/notifications/n1/read", .json("{}"))
            let (router, opened) = router(backend)

            let target = await router.open(AriaPushPayload(notificationId: "n1", companyId: "c1", kind: "work_order_assigned",
                                                           category: "work_orders", subjectType: "work_order", subjectId: "o1"))

            #expect(target == .tasks)
            #expect(opened.tasks == ["o1"] && opened.workOrders.isEmpty)
            #expect(await readCalls().first?.header("Company-Id") == "c1")
            #expect(backend.activeCompanyId == "c1")
        }

        @Test func aPushFromAnotherCompanySwitchesToIt() async throws {
            let backend = try await signedIn(companies: #"[{"id":"c1","name":"Acme","myRole":"member"},{"id":"c2","name":"Beta","myRole":"member"}]"#)
            #expect(backend.activeCompanyId == "c1")
            server.route("POST /v1/notifications/n1/read", .json("{}"))
            let (router, opened) = router(backend)

            let target = await router.open(AriaPushPayload(notificationId: "n1", companyId: "c2",
                                                           subjectType: "work_order", subjectId: "o7"))

            #expect(backend.activeCompanyId == "c2")
            #expect(target == .tasks && opened.tasks == ["o7"])
            #expect(await readCalls().first?.header("Company-Id") == "c2")
        }

        @Test func aCompanyTheAppCannotOpenOnlyMarksItRead() async throws {
            let backend = try await signedIn()
            server.route("POST /v1/notifications/n1/read", .json("{}"))
            let (router, opened) = router(backend)

            let target = await router.open(AriaPushPayload(notificationId: "n1", companyId: "c9",
                                                           subjectType: "work_order", subjectId: "o1"))

            #expect(target == nil && opened.tasks.isEmpty)
            #expect(backend.activeCompanyId == "c1")
            #expect(await readCalls().first?.header("Company-Id") == "c9")
        }

        @Test func aSubjectWithoutAScreenOpensTheChatAndIsMarkedRead() async throws {
            let backend = try await signedIn()
            server.route("POST /v1/notifications/n1/read", .json("{}"))
            let (router, opened) = router(backend)

            let target = await router.open(AriaPushPayload(notificationId: "n1", companyId: "c1", kind: "brand_new",
                                                           subjectType: "something_new", subjectId: "x"))

            #expect(target == .chat)
            #expect(opened.tasks.isEmpty && opened.workOrders.isEmpty)
            #expect(await readCalls().count == 1)
        }

        @Test func aSectionTheRoleDoesNotGrantLeavesTheAppWhereItIs() async throws {
            let backend = try await signedIn()
            // Un ruolo senza lavori: i Task non sono offerti.
            await TestEnv.grant(TestEnv.accessJSON(sections: #"{"work_orders":{"granted":false,"actions":[]}}"#), to: backend)
            server.route("POST /v1/notifications/n1/read", .json("{}"))
            let (router, opened) = router(backend)

            let target = await router.open(AriaPushPayload(notificationId: "n1", companyId: "c1",
                                                           subjectType: "work_order", subjectId: "o1"))

            #expect(target == nil && opened.tasks.isEmpty)
            #expect(await readCalls().count == 1, "letta lo stesso")
        }

        @Test func aTapWaitsForTheCompaniesStillBeingRead() async throws {
            let two = #"[{"id":"c1","name":"Acme","myRole":"member"},{"id":"c2","name":"Beta","myRole":"member"}]"#
            let backend = try await signedIn(companies: two)
            server.route("GET /v1/companies", .json(two, delay: 0.3))
            server.route("POST /v1/notifications/n1/read", .json("{}"))
            let (router, opened) = router(backend)
            // La shell sta rileggendo le aziende (app appena aperta dal tocco).
            let reading = Task { await backend.bootstrap() }
            #expect(await TestEnv.waitUntil { backend.isLoading })

            let target = await router.open(AriaPushPayload(notificationId: "n1", companyId: "c2",
                                                           subjectType: "work_order", subjectId: "o7"))

            #expect(!backend.isLoading, "il tocco ha aspettato la lettura in corso")
            await reading.value
            #expect(backend.activeCompanyId == "c2")
            #expect(target == .tasks && opened.tasks == ["o7"])
        }

        // MARK: Collegamenti dell'app

        @Test func logoutDeletesTheDeviceBeforeSigningOut() async throws {
            TestEnv.stubSignIn()
            server.route("PUT \(devices)", .json(deviceJSON))
            server.route("DELETE \(devices)/d1", .noContent)
            server.route("POST /api/auth/sign-out", .json("{}"))
            let app = AppViewModel()
            try await TestEnv.requestLink(app.backend)
            try await app.backend.completeSignIn(with: AriaSignInLink(token: "t"))
            await app.pushEnrollment.register(token: "ab01")

            app.logout()

            #expect(await TestEnv.waitUntil { server.calls("POST /api/auth/sign-out").count == 1 })
            let order = server.calls.filter { $0.method == "DELETE" || $0.path == "/api/auth/sign-out" }.map(\.path)
            #expect(order == ["\(devices)/d1", "/api/auth/sign-out"])
            #expect(app.pushEnrollment.deviceId == nil)
        }

        @Test func aTokenFromApnsRegistersWhoIsSignedIn() async throws {
            TestEnv.stubSignIn()
            server.route("PUT \(devices)", .json(deviceJSON))
            let app = AppViewModel()
            try await TestEnv.requestLink(app.backend)
            try await app.backend.completeSignIn(with: AriaSignInLink(token: "t"))

            AriaPushNotifications.shared.didRegister(Data([0xAB, 0x01]))
            #expect(server.calls("PUT \(devices)").isEmpty, "nessuno è dentro: il token resta sul telefono")

            app.loggedInUser = User(id: UUID(), username: "mario@acme.test", name: "Mario Rossi")
            AriaPushNotifications.shared.didRegister(Data([0xAB, 0x01]))

            #expect(await TestEnv.waitUntil { server.calls("PUT \(devices)").count == 1 })
            #expect(server.calls("PUT \(devices)").first?.json?["token"] as? String == "ab01")
        }

        @Test func aFailedReadIsIgnored() async throws {
            let backend = try await signedIn()
            server.route("POST /v1/notifications/n1/read", .json(#"{"detail":"boom"}"#, status: 500))
            let (router, _) = router(backend)

            let target = await router.open(AriaPushPayload(notificationId: "n1", companyId: "c1",
                                                           subjectType: "work_order", subjectId: "o1"))

            #expect(target == .tasks)
            #expect(await readCalls().count == 1)
            #expect(backend.isSignedIn)
        }
    }
}
