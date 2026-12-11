//
//  AriaPushRoute.swift
//  AriaLite
//
//  Created by Giovanni Michele on 07/12/26.
//
//  Dove porta il tocco su una push: dal tipo di soggetto alla sezione dell'app. Solo l'ordine di lavoro si apre
//  per id (AriaPushTapRouter); gli altri aprono la loro sezione. Un soggetto senza schermata, o un tipo che questa
//  versione non conosce, porta alla chat: l'app non ha una lista delle notifiche.
//

import Foundation

/// I tipi di soggetto del contratto ("Notifications for clients", "Subject types").
nonisolated enum AriaPushSubject: String, Sendable, CaseIterable {
    case workOrder = "work_order"
    case alarmEvent = "alarm_event"
    case sparePart = "spare_part"
    case closure
    case memoryRequest = "memory_request"
    case approval
    case run
    case connector
    case member
    case maintenancePlan = "maintenance_plan"
}

nonisolated enum AriaPushRoute {
    /// La sezione del soggetto. I lavori dell'operatore sono in Task, quelli dell'azienda in Work Orders.
    static func destination(for subjectType: String, operatorLayout: Bool) -> AriaDestination {
        switch AriaPushSubject(rawValue: subjectType) {
        case .workOrder: operatorLayout ? .tasks : .adminWorkOrders
        case .alarmEvent: .adminAlarms
        case .sparePart: .spareParts
        case .maintenancePlan: .adminMaintenance
        case .approval, .run: .adminAgentStudio
        case .connector: .adminMarketplace
        case .member: .adminUsers
        case .memoryRequest: .adminLearnedKnowledge
        case .closure, nil: .chat
        }
    }
}
