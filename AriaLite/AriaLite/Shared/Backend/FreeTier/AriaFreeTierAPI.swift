//
//  AriaFreeTierAPI.swift
//  AriaLite
//
//  Created by Giovanni Michele on 25/11/26.
//
//  Le rotte del Free plan che l'app chiama (contratto §3, §7, §9): la scelta del piano dell'Owner e la casella delle
//  notifiche, letta solo per gli avvisi dei giorni rimasti (`demo_days_left`). La casella è la stessa della web
//  (lib/api/notifications.ts): `{"notifications": [...], "unread_count": n}`. Mai read-all.
//

import Foundation

/// Un piano a pagamento che l'Owner può scegliere: le chiavi del contratto.
nonisolated enum AriaPaidPlan: String, Sendable, CaseIterable, Identifiable, Encodable {
    case basic
    case basicPlus = "basic_plus"
    case professional

    var id: String { rawValue }

    /// Nomi uguali in ogni lingua.
    var name: String {
        switch self {
        case .basic: "Basic"
        case .basicPlus: "Basic Plus"
        case .professional: "Professional"
        }
    }
}

/// La risposta di POST plan-choice: `{"plan_request": {"plan": …, "requested_at": …}, "free_tier": null}`.
nonisolated struct AriaPlanChoiceResponse: Decodable, Sendable {
    let plan: String?

    private enum CodingKeys: String, CodingKey { case planRequest = "plan_request" }
    private enum RequestKeys: String, CodingKey { case plan }

    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let request = try? c.nestedContainer(keyedBy: RequestKeys.self, forKey: .planRequest)
        plan = try? request?.decodeIfPresent(String.self, forKey: .plan)
    }
}

/// Una riga della casella (AppNotification della web). Solo i campi che servono agli avvisi della demo.
nonisolated struct AriaInboxNotification: Decodable, Sendable, Equatable, Identifiable {
    let id: String
    let kind: String
    let read: Bool
    let createdAt: Date?
    /// `params` come stringhe: `days_left` ("3", "1") ed `ends_on` arrivano come stringhe; un numero si legge lo stesso.
    let params: [String: String]

    init(id: String, kind: String, read: Bool = false, createdAt: Date? = nil, params: [String: String] = [:]) {
        self.id = id
        self.kind = kind
        self.read = read
        self.createdAt = createdAt
        self.params = params
    }

    private enum CodingKeys: String, CodingKey { case id, kind, read, createdAt = "created_at", params }

    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        kind = (try? c.decodeIfPresent(String.self, forKey: .kind)) ?? ""
        read = (try? c.decodeIfPresent(Bool.self, forKey: .read)) ?? false
        createdAt = AriaDate.parse(try? c.decodeIfPresent(String.self, forKey: .createdAt))
        let raw = (try? c.decodeIfPresent([String: AriaJSON].self, forKey: .params)) ?? [:]
        params = raw.reduce(into: [:]) { result, entry in
            switch entry.value {
            case .string(let text): result[entry.key] = text
            case .number(let number):
                result[entry.key] = number.rounded() == number ? String(Int(number)) : String(number)
            case .bool(let flag): result[entry.key] = flag ? "true" : "false"
            default: break
            }
        }
    }
}

nonisolated struct AriaInbox: Decodable, Sendable {
    let notifications: [AriaInboxNotification]

    private enum CodingKeys: String, CodingKey { case notifications }

    init(notifications: [AriaInboxNotification]) { self.notifications = notifications }

    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        notifications = (try? c.decodeIfPresent(AriaLossyArray<AriaInboxNotification>.self, forKey: .notifications))?.items ?? []
    }
}

nonisolated struct AriaFreeTierAPI: Sendable {
    let api: AriaAPIClient

    /// POST /v1/companies/{company_id}/plan-choice. Rifiuti: 402 `demo_ended` (non Owner, demo bloccata), 403
    /// `plan_choice_owner_only`, 409 `not_on_free_tier`; arrivano come `AriaError.freeTier`.
    func choosePlan(_ plan: AriaPaidPlan, companyId: String) async throws -> AriaPlanChoiceResponse {
        try AriaAPIClient.checkPath(companyId)
        return try await api.call(.post("v1/companies/\(companyId)/plan-choice", body: ["plan": plan.rawValue]))
    }

    /// GET /v1/notifications: la casella dell'azienda attiva.
    func inbox() async throws -> AriaInbox {
        try await api.call(.get("v1/notifications"))
    }

    /// POST /v1/notifications/{id}/read: una riga sola (mai read-all).
    func markRead(_ id: String) async throws {
        try AriaAPIClient.checkPath(id)
        let _: AriaNoContent = try await api.call(.post("v1/notifications/\(id)/read"))
    }
}
