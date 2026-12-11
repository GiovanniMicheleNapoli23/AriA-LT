//
//  AriaPlanOption.swift
//  AriaLite
//
//  Created by Giovanni Michele on 25/11/26.
//
//  Una riga del selettore del piano (contratto "Trial settings on the phone apps", §4). I piani sono i `tiers` di
//  GET /v1/public/price-list, nell'ordine del server: il server toglie quelli non in vendita, quindi ogni riga si può
//  scegliere e l'app non ne aggiunge né ne toglie. La chiave è un dato: va al server com'è arrivata. Il prezzo si
//  scrive con la sua base (`price_basis`); un piano senza prezzo è "Price on request".
//

import Foundation

nonisolated struct AriaPlanOption: Sendable, Equatable, Identifiable {
    /// La chiave del piano nel listino: è quella che va a POST plan-choice.
    let key: String
    /// Il nome tradotto, o la chiave se l'app non la conosce.
    let name: String
    /// "€99 per user / month", o "Price on request".
    let price: String

    var id: String { key }

    /// "Choose Basic Plus".
    var buttonTitle: String { String(localized: "Choose \(name)") }

    /// Una riga per ogni piano del listino, nell'ordine del server; una chiave ripetuta conta una volta.
    static func make(list: AriaPublicPriceList, locale: Locale = .current) -> [AriaPlanOption] {
        var seen = Set<String>()
        return list.tiers.compactMap { tier in
            guard !tier.key.isEmpty, seen.insert(tier.key).inserted else { return nil }
            return AriaPlanOption(key: tier.key, name: AriaPlanName.of(tier.key),
                                  price: priceLine(tier, currency: list.currency, locale: locale))
        }
    }

    /// Il prezzo con la sua base. Senza prezzo, o senza valuta (l'app non ne inventa una), "Price on request"; una
    /// base che l'app non conosce lascia solo l'importo.
    static func priceLine(_ tier: AriaPublicTier, currency: String?, locale: Locale) -> String {
        guard let amount = tier.price, let currency, !currency.isEmpty else { return String(localized: "Price on request") }
        let price = AriaTrialOffer.money(amount, currency: currency, locale: locale)
        return switch tier.priceBasis {
        case "per_user_month": String(localized: "\(price) per user / month")
        case "per_month": String(localized: "\(price) per month")
        case "per_contract": String(localized: "\(price) per contract")
        default: price
        }
    }
}
