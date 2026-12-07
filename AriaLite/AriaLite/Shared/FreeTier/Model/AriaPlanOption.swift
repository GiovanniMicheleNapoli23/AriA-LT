//
//  AriaPlanOption.swift
//  AriaLite
//
//  Created by Giovanni Michele on 25/11/26.
//
//  Una riga del selettore del piano (contratto §7): nome, frase di presentazione e prezzo di listino. Il prezzo
//  viene da GET /v1/public/price-list e si scrive come nella card dell'iscrizione (AriaTrialOffer.money); se il
//  listino non lo dice, o non è un importo positivo, la riga non ha prezzo. Mai una cifra del Free plan.
//

import Foundation

nonisolated struct AriaPlanOption: Sendable, Equatable, Identifiable {
    let plan: AriaPaidPlan
    /// "Ideal for single-site tasks." e le altre due frasi, le stesse della card dell'iscrizione.
    let tagline: String?
    /// "€99"; `nil` se il listino non ha il prezzo.
    let price: String?

    var id: String { plan.id }
    var name: String { plan.name }

    /// "Choose Basic Plus".
    var buttonTitle: String { String(localized: "Choose \(plan.name)") }

    /// I tre piani in ordine, con i prezzi del listino (o senza, finché non c'è).
    static func make(list: AriaPublicPriceList?, locale: Locale = .current) -> [AriaPlanOption] {
        let taglines = Dictionary(uniqueKeysWithValues: AriaTrialOffer.makeOtherPlans(salesEmail: nil).map { ($0.id, $0.tagline) })
        return AriaPaidPlan.allCases.map { plan in
            let amount = list?.tier(plan.rawValue)?.price.flatMap { $0 > 0 ? $0 : nil }
            let price = amount.map { AriaTrialOffer.money($0, currency: list?.currency ?? "EUR", locale: locale) }
            return AriaPlanOption(plan: plan, tagline: taglines[plan.rawValue], price: price)
        }
    }
}
