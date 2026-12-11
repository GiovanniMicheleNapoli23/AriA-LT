//
//  AriaPlanName.swift
//  AriaLite
//
//  Created by Giovanni Michele on 09/12/26.
//
//  Il nome di un piano dalla sua chiave. Le chiavi sono dati del server (contratto "Trial settings on the phone
//  apps", regola 6): l'app traduce quelle che conosce e mostra ogni altra chiave com'è arrivata, come la web.
//  Nessuna chiave è speciale: un piano nuovo si legge senza una nuova versione dell'app. È l'unico posto dove i
//  nomi dei piani sono scritti.
//

import Foundation

nonisolated enum AriaPlanName {
    /// "basic_plus" → "Basic Plus"; una chiave che l'app non conosce resta la chiave.
    static func of(_ key: String) -> String {
        switch key {
        case "basic": String(localized: "usage.plan.basic", defaultValue: "Basic")
        case "basic_plus": String(localized: "usage.plan.basic_plus", defaultValue: "Basic Plus")
        case "professional": String(localized: "usage.plan.professional", defaultValue: "Professional")
        case "enterprise": String(localized: "usage.plan.enterprise", defaultValue: "Enterprise")
        case "enterprise_ar_plus": String(localized: "usage.plan.enterprise_ar_plus", defaultValue: "Enterprise AR+")
        // L'etichetta di un'azienda in prova (`free_demo`): non è la chiave di un piano del listino.
        case trialLabel: trial
        default: key
        }
    }

    /// L'etichetta che il server dà a un'azienda in prova.
    static let trialLabel = "free_demo"

    /// Il nome della prova, quando la pagina parla della prova e non del piano su cui gira.
    static var trial: String { String(localized: "usage.plan.free_demo", defaultValue: "Free Demo") }

    /// "No plan is assigned yet; your company runs on Basic.": il piano su cui gira un'azienda senza piano assegnato
    /// è quello che dice il server (`tier`), mai un nome scritto qui. Senza la chiave, solo la prima metà.
    static func noPlanAssigned(runningOn key: String?) -> String {
        guard let key, !key.isEmpty else { return String(localized: "No plan is assigned yet.") }
        return String(localized: "No plan is assigned yet; your company runs on \(of(key)).")
    }

    /// La stessa frase, seguita da "Extra credits are not billed, and work continues as usual."
    static func noPlanAssignedNotBilled(runningOn key: String?) -> String {
        "\(noPlanAssigned(runningOn: key)) \(String(localized: "Extra credits are not billed, and work continues as usual."))"
    }
}
