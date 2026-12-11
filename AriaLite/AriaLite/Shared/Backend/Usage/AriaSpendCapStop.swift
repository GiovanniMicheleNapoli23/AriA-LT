//
//  AriaSpendCapStop.swift
//  AriaLite
//
//  Created by Giovanni Michele on 09/12/26.
//
//  Lo stop al tetto di spesa (contratto "Trial settings on the phone apps", §5): 402 con `error.type`
//  `spend_cap_reached`, senza `detail`. Un piano con `at_spend_cap: stop` rifiuta le nuove azioni IA quando il limite
//  è raggiunto; su una prova che conta a giorni è lo stop giornaliero, e le azioni ripartono alle 00:00 UTC. Niente è
//  bloccato: lavori, asset e documenti vanno avanti.
//
//  `error.details` arriva solo sui rifiuti che lo portano: `resets_at` (un istante UTC) e `on_trial`. Un turno già in
//  streaming, un turno in background o un blocco di un workflow portano solo il codice: lì l'ora si prende da
//  GET /v1/usage/allowance → `today.resets_at`. Il `message` del server è una frase di riserva: non si mostra mai.
//

import Foundation

nonisolated struct AriaSpendCapStop: Sendable, Equatable {
    /// `error.type` del 402, e il codice nudo di un frame di stream o del run di un documento.
    static let code = "spend_cap_reached"

    /// Quando le nuove azioni ripartono; `nil` se il rifiuto non lo dice.
    var resetsAt: Date?
    /// L'azienda è in prova; `nil` se il rifiuto non porta i dettagli (allora lo dice GET /v1/usage/config → `trial`).
    var onTrial: Bool?

    init(resetsAt: Date? = nil, onTrial: Bool? = nil) {
        self.resetsAt = resetsAt
        self.onTrial = onTrial
    }

    /// Dal corpo di un rifiuto già letto: solo se `error.type` è `spend_cap_reached` (mai dallo stato HTTP: i 402
    /// sono tre).
    init?(body: AriaJSON?) {
        guard let error = body?["error"], error["type"]?.stringValue == Self.code else { return nil }
        let details = error["details"]
        self.init(resetsAt: AriaDate.parse(details?["resets_at"]?.stringValue),
                  onTrial: details?["on_trial"]?.boolValue)
    }
}
