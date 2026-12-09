//
//  AriaNoticesAPI.swift
//  AriaLite
//
//  Created by Giovanni Michele on 09/12/26.
//
//  La casella delle notifiche dell'azienda attiva, letta solo per gli avvisi della prova (contratto "Trial settings on
//  the phone apps", §7): GET /v1/notifications → `{"notifications": [...], "unread_count": n}` e
//  POST /v1/notifications/{id}/read su una riga sola (mai read-all). Le righe della prova vanno solo agli Owner; la
//  sessione ristretta di un operatore non legge la casella (403 `operation_forbidden`). Lettura tollerante: una riga
//  illeggibile si salta, e una riga con un `kind` che l'app non conosce resta nella lista senza far fallire le altre.
//

import Foundation

/// Una riga della casella (AppNotification della web), con i soli campi che servono agli avvisi della prova.
nonisolated struct AriaInboxNotification: Decodable, Sendable, Equatable, Identifiable {
    let id: String
    let kind: String
    let read: Bool
    let createdAt: Date?
    /// Il titolo in inglese scritto dal server: solo come riserva.
    let title: String?
    /// `params` come stringhe: `days_left` ("3") ed `ends_on` arrivano come stringhe, `locks` come booleano ("true");
    /// un numero si legge lo stesso.
    let params: [String: String]

    init(id: String, kind: String, read: Bool = false, createdAt: Date? = nil, title: String? = nil,
         params: [String: String] = [:]) {
        self.id = id
        self.kind = kind
        self.read = read
        self.createdAt = createdAt
        self.title = title
        self.params = params
    }

    private enum CodingKeys: String, CodingKey { case id, kind, read, title, createdAt = "created_at", params }

    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        kind = (try? c.decodeIfPresent(String.self, forKey: .kind)) ?? ""
        read = (try? c.decodeIfPresent(Bool.self, forKey: .read)) ?? false
        createdAt = AriaDate.parse(try? c.decodeIfPresent(String.self, forKey: .createdAt))
        title = try? c.decodeIfPresent(String.self, forKey: .title)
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

nonisolated struct AriaNoticesAPI: Sendable {
    let api: AriaAPIClient

    /// GET /v1/notifications: la casella dell'azienda attiva.
    func inbox() async throws -> AriaInbox {
        try await api.call(.get("v1/notifications"))
    }

    /// POST /v1/notifications/{id}/read: una riga sola.
    func markRead(_ id: String) async throws {
        try AriaAPIClient.checkPath(id)
        let _: AriaNoContent = try await api.call(.post("v1/notifications/\(id)/read"))
    }
}
