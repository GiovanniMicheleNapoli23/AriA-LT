//
//  AriaPlanChoiceAPI.swift
//  AriaLite
//
//  Created by Giovanni Michele on 09/12/26.
//
//  La scelta del piano di un Owner (contratto "Trial settings on the phone apps", §4):
//  POST /v1/companies/{company_id}/plan-choice con `{"plan": "<chiave>"}`. La chiave è una di quelle del listino
//  pubblico (GET /v1/public/price-list → `tiers`): l'app non ne conosce nessuna. La rotta scrive la richiesta e basta;
//  un'azienda bloccata si sblocca. Vale per qualunque azienda, bloccata o no.
//
//  Risposte: 200 (richiesta scritta), 402 `trial_ended` (azienda bloccata e chi scrive non è un Owner), 403 (non è un
//  Owner; il corpo non ha un codice stabile), 422 `plan_not_on_sale` (AriaError.planNotOnSale), 503 (listino illeggibile).
//

import Foundation

/// `{"plan_request": {"plan": "professional", "requested_at": "2026-12-15T09:12:03.418123+00:00"}}`.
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

nonisolated struct AriaPlanChoiceAPI: Sendable {
    /// `detail.code` del 422: il piano non è (più) in vendita.
    static let notOnSaleCode = "plan_not_on_sale"

    let api: AriaAPIClient

    @discardableResult
    func choose(_ plan: String, companyId: String) async throws -> AriaPlanChoiceResponse {
        try AriaAPIClient.checkPath(companyId)
        return try await api.call(.post("v1/companies/\(companyId)/plan-choice", body: ["plan": plan]))
    }
}
