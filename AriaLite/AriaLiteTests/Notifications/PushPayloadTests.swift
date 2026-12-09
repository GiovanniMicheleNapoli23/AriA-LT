//
//  PushPayloadTests.swift
//  AriaLiteTests
//
//  Created by Giovanni Michele on 17/10/26.
//
//  AriaPushPayload, AriaPushRoute e il token APNs: cosa l'app legge da una push, quale sezione apre il tocco e
//  come scrive il token che manda al server.
//

import Foundation
import Testing
@testable import AriaLite

struct PushPayloadTests {
    private let assigned: [AnyHashable: Any] = [
        "aps": ["alert": ["title": "New task assigned", "body": "Pump P-101 inspection"], "thread-id": "work_orders"],
        "notificationId": "n1",
        "companyId": "c1",
        "kind": "work_order_assigned",
        "category": "work_orders",
        "subjectType": "work_order",
        "subjectId": "6710a2f4c9e77b0012ab34cd",
        "path": "/work-orders/6710a2f4c9e77b0012ab34cd",
    ]

    // MARK: Payload

    @Test func theSixDataKeysAreRead() {
        let payload = AriaPushPayload(userInfo: assigned)

        #expect(payload == AriaPushPayload(notificationId: "n1", companyId: "c1", kind: "work_order_assigned",
                                           category: "work_orders", subjectType: "work_order",
                                           subjectId: "6710a2f4c9e77b0012ab34cd"))
        #expect(payload?.isWorkOrder == true)
    }

    @Test func keysUnderDataAreReadToo() {
        let payload = AriaPushPayload(userInfo: ["aps": ["alert": "x"],
                                                 "data": ["notificationId": "n2", "subjectType": "member", "subjectId": "u9"]])

        #expect(payload?.notificationId == "n2")
        #expect(payload?.subjectType == "member")
    }

    @Test func aNotificationWithoutASubjectIsStillANotification() {
        let payload = AriaPushPayload(userInfo: ["notificationId": "n3", "companyId": "c1", "kind": "usage_threshold",
                                                 "category": "usage", "subjectType": "", "subjectId": ""])

        #expect(payload?.subjectType == "")
        #expect(payload?.isWorkOrder == false)
    }

    @Test func withoutANotificationIdItIsNotAnAriaNotification() {
        #expect(AriaPushPayload(userInfo: ["aps": ["alert": "test"]]) == nil)
        #expect(AriaPushPayload(userInfo: ["notificationId": "  "]) == nil)
        #expect(AriaPushPayload(userInfo: ["notificationId": 42]) == nil)
    }

    @Test func aWorkOrderWithoutAnIdOpensNoOrder() {
        #expect(AriaPushPayload(notificationId: "n", subjectType: "work_order").isWorkOrder == false)
    }

    // MARK: Sezione

    @Test func aWorkOrderOpensTasksForTheOperatorAndWorkOrdersForTheCompany() {
        #expect(AriaPushRoute.destination(for: "work_order", operatorLayout: true) == .tasks)
        #expect(AriaPushRoute.destination(for: "work_order", operatorLayout: false) == .adminWorkOrders)
    }

    @Test(arguments: [("alarm_event", AriaDestination.adminAlarms), ("spare_part", .spareParts),
                      ("maintenance_plan", .adminMaintenance), ("approval", .adminAgentStudio),
                      ("run", .adminAgentStudio), ("connector", .adminMarketplace), ("member", .adminUsers),
                      ("memory_request", .adminLearnedKnowledge)])
    func everySubjectWithAScreenOpensItsSection(subject: String, section: AriaDestination) {
        #expect(AriaPushRoute.destination(for: subject, operatorLayout: false) == section)
    }

    @Test(arguments: ["closure", "", "something_new"])
    func aSubjectWithoutAScreenOpensTheChat(subject: String) {
        #expect(AriaPushRoute.destination(for: subject, operatorLayout: false) == .chat)
        #expect(AriaPushRoute.destination(for: subject, operatorLayout: true) == .chat)
    }

    @Test func everySubjectOfTheContractIsKnown() {
        #expect(AriaPushSubject.allCases.map(\.rawValue).sorted() == [
            "alarm_event", "approval", "closure", "connector", "maintenance_plan", "member", "memory_request", "run",
            "spare_part", "work_order",
        ])
    }

    // MARK: Token

    @Test func theTokenIsLowercaseHex() {
        let token = Data([0x00, 0x0f, 0xa0, 0xff])

        #expect(AriaPushNotifications.hex(token) == "000fa0ff")
    }

    // MARK: Tocco

    /// iOS dà il tocco su un thread qualunque; UIKit vuole la risposta sul main thread, o l'app crasha.
    @Test @MainActor func aTapFromABackgroundThreadAnswersOnTheMainThread() async {
        let notifications = AriaPushNotifications.shared
        _ = notifications.takeTap()
        let payload = AriaPushPayload(notificationId: "n1", kind: "work_order_assigned")

        let answeredOnMain = await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
            DispatchQueue.global().async {
                notifications.tapped(payload) { continuation.resume(returning: Thread.isMainThread) }
            }
        }

        #expect(answeredOnMain)
        #expect(notifications.takeTap() == payload)
    }
}
