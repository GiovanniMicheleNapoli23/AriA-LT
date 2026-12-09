//
//  AriaTrialEnded.swift
//  AriaLite
//
//  Created by Giovanni Michele on 07/12/26.
//
//  Il blocco di fine prova (contratto "Trial settings on the phone apps", §3): la prova dell'azienda è finita e
//  l'azienda è bloccata per tutti, Owner e operatori compresi, finché un Owner non sceglie un piano. Arriva in due
//  forme con lo stesso contenuto: `trialEnded` di GET /v1/me (camelCase) e il `detail` di un 402 `trial_ended`, o
//  dell'ultimo evento `permission_denied` di uno stream (snake_case). Lo decide il server: qui non si calcola niente.
//

import Foundation

nonisolated struct AriaTrialEnded: Decodable, Sendable, Equatable {
    static let code = "trial_ended"

    /// L'ultimo giorno della prova (incluso), una data UTC semplice (`YYYY-MM-DD`).
    var endedOn: String?
    /// Chi legge è un Owner dell'azienda: solo lui sceglie il piano. Mai dedotto dal ruolo che l'app conosce.
    var canChoosePlan = false
    /// Il nome dell'Owner attivo entrato per primo; `nil` se non c'è o non si legge.
    var ownerName: String?

    init(endedOn: String? = nil, canChoosePlan: Bool = false, ownerName: String? = nil) {
        self.endedOn = endedOn
        self.canChoosePlan = canChoosePlan
        self.ownerName = Self.nonEmpty(ownerName)
    }

    private enum CodingKeys: String, CodingKey { case endedOn, canChoosePlan, ownerName }

    /// `trialEnded` di GET /v1/me. Lettura tollerante: un campo illeggibile non fa fallire GET /v1/me, e il blocco resta.
    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(endedOn: try? c.decodeIfPresent(String.self, forKey: .endedOn),
                  canChoosePlan: (try? c.decodeIfPresent(Bool.self, forKey: .canChoosePlan)) ?? false,
                  ownerName: try? c.decodeIfPresent(String.self, forKey: .ownerName))
    }

    /// Dal `detail` di un rifiuto: solo se `detail.code` è `trial_ended` (mai dallo stato HTTP: i 402 sono tre).
    init?(detail: AriaJSON?) {
        guard let detail, detail["code"]?.stringValue == Self.code else { return nil }
        self.init(endedOn: detail["ended_on"]?.stringValue,
                  canChoosePlan: detail["can_choose_plan"]?.boolValue ?? false,
                  ownerName: detail["owner_name"]?.stringValue)
    }

    /// Dal corpo di una risposta. `nil` per ogni altro rifiuto.
    init?(data: Data) {
        let json = try? JSONDecoder().decode(AriaJSON.self, from: data)
        self.init(detail: json?["detail"])
    }

    private static func nonEmpty(_ text: String?) -> String? {
        guard let trimmed = text?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else { return nil }
        return trimmed
    }
}
