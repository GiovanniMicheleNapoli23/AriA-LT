//
//  AriaPushPayload.swift
//  AriaLite
//
//  Created by Giovanni Michele on 07/12/26.
//
//  Cosa porta una push di Aria, letto dallo `userInfo` (guida "enrolling a mobile device", §9). Titolo e testo
//  arrivano già scritti dal server; i dati sono sei stringhe, più `path` che è per i browser e non si legge.
//  Tutto il resto del payload può cambiare e si ignora.
//

import Foundation

nonisolated struct AriaPushPayload: Equatable, Sendable {
    /// Va a POST /v1/notifications/{id}/read.
    let notificationId: String
    /// L'azienda della notifica: l'app ci passa prima di aprire il soggetto. Vuota: resta quella attiva.
    let companyId: String
    /// Il tipo di notifica (`work_order_assigned`…): ne nascono di nuovi senza una versione nuova dell'API.
    let kind: String
    /// `work_orders`, `alarms`, `usage`…
    let category: String
    /// Di cosa parla (`work_order`…); vuoto se non c'è un soggetto.
    let subjectType: String
    let subjectId: String

    static let workOrdersCategory = "work_orders"

    init(notificationId: String, companyId: String = "", kind: String = "", category: String = "",
         subjectType: String = "", subjectId: String = "") {
        self.notificationId = notificationId
        self.companyId = companyId
        self.kind = kind
        self.category = category
        self.subjectType = subjectType
        self.subjectId = subjectId
    }

    /// `nil` senza `notificationId`: non è una notifica della campanella (una push di prova), il tocco apre solo l'app.
    init?(userInfo: [AnyHashable: Any]) {
        // Le chiavi stanno accanto ad `aps`; un payload che le porta sotto `data` si legge lo stesso.
        let fields = userInfo["notificationId"] == nil ? (userInfo["data"] as? [AnyHashable: Any] ?? userInfo) : userInfo
        func text(_ key: String) -> String {
            (fields[key] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        }
        let id = text("notificationId")
        guard !id.isEmpty else { return nil }
        self.init(notificationId: id, companyId: text("companyId"), kind: text("kind"), category: text("category"),
                  subjectType: text("subjectType"), subjectId: text("subjectId"))
    }

    var isWorkOrder: Bool { subjectType == AriaPushSubject.workOrder.rawValue && !subjectId.isEmpty }
}
