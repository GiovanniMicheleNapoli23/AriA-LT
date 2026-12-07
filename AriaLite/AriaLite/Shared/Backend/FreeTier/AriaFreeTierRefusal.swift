//
//  AriaFreeTierRefusal.swift
//  AriaLite
//
//  Created by Giovanni Michele on 25/11/26.
//
//  I rifiuti del Free plan (contratto §4–§7, §11). Si decide solo su `detail.code` (regola 2), mai sullo status, su
//  `error.type` o sul testo: i tre 402 della demo (`demo_ended`, `demo_daily_limit`, `demo_storage_full`) e i rifiuti
//  della scelta del piano (`plan_choice_owner_only`, `not_on_free_tier`, `plan_choice_required`). Un 402 con un altro
//  codice (o senza) non è del Free plan. `AriaHTTP.check` li trasforma in `AriaError.freeTier`.
//

import Foundation

nonisolated struct AriaFreeTierRefusal: Sendable, Equatable {
    enum Code: String, Sendable, CaseIterable {
        /// 402: demo finita, azienda bloccata (per tutti, operatori compresi).
        case demoEnded = "demo_ended"
        /// 402: i crediti delle ultime 24 ore sono finiti; niente è bloccato, solo le nuove azioni IA.
        case dailyLimit = "demo_daily_limit"
        /// 402: caricamento oltre lo spazio della demo; nessun documento creato.
        case storageFull = "demo_storage_full"
        /// 403: solo l'Owner sceglie il piano.
        case planChoiceOwnerOnly = "plan_choice_owner_only"
        /// 409: l'azienda non è (più) sul Free plan.
        case notOnFreeTier = "not_on_free_tier"
        /// 409: `planRequest` mandato con PATCH dell'azienda.
        case planChoiceRequired = "plan_choice_required"
    }

    let code: Code
    /// `demo_ended`: `time` o `cap`.
    var reason: String?
    var endedAt: Date?
    /// `demo_daily_limit`: quando l'IA torna; può mancare (allora vale `freeTier.resumesAt`).
    var resumesAt: Date?
    var isOwner: Bool?
    var ownerName: String?
    /// Il testo del server, solo per i log.
    var message: String?

    init(code: Code, reason: String? = nil, endedAt: Date? = nil, resumesAt: Date? = nil, isOwner: Bool? = nil,
         ownerName: String? = nil, message: String? = nil) {
        self.code = code
        self.reason = reason
        self.endedAt = endedAt
        self.resumesAt = resumesAt
        self.isOwner = isOwner
        self.ownerName = ownerName
        self.message = message
    }

    /// Da `detail` (un oggetto con `code`): il corpo di una risposta o l'evento finale di uno stream
    /// (`{"type": "permission_denied", "detail": {"code": "demo_ended", …}}`).
    init?(detail: AriaJSON?) {
        guard let detail, let code = detail["code"]?.stringValue.flatMap(Code.init(rawValue:)) else { return nil }
        self.init(code: code,
                  reason: detail["reason"]?.stringValue,
                  endedAt: AriaDate.parse(detail["ended_at"]?.stringValue),
                  resumesAt: AriaDate.parse(detail["resumes_at"]?.stringValue),
                  isOwner: detail["is_owner"]?.boolValue,
                  ownerName: AriaFreeTier.nonEmpty(detail["owner_name"]?.stringValue),
                  message: detail["message"]?.stringValue)
    }

    /// Dal corpo di una risposta. `nil` per ogni altro rifiuto.
    init?(data: Data) {
        let json = try? JSONDecoder().decode(AriaJSON.self, from: data)
        self.init(detail: json?["detail"])
    }
}
