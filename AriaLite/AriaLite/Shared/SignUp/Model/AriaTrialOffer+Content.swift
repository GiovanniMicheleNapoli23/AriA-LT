//
//  AriaTrialOffer+Content.swift
//  AriaLite
//
//  Created by Giovanni Michele on 18/11/26.
//
//  Le cifre, le righe incluse e gli altri piani della card della demo gratuita, nell'ordine e con le regole della web.
//

import Foundation

nonisolated extension AriaTrialOffer {
    /// Utenti, crediti AI al giorno e GB di knowledge base: ogni cifra solo se il listino la dice (un `null` nasconde la sua riga).
    static func makeFigures(_ trial: AriaPublicTrial?, locale: Locale) -> [Figure] {
        guard let trial else { return [] }
        var figures: [Figure] = []
        if let cap = trial.userCap {
            let users = cap == 1 ? String(localized: "user") : String(localized: "users")
            figures.append(Figure(value: number(cap, locale: locale), label: users))
        }
        if let credits = trial.creditsPerDay {
            figures.append(Figure(value: number(credits, locale: locale), label: String(localized: "AI credits every day")))
        }
        if let gb = trial.kbCapacityGb {
            figures.append(Figure(value: gigabytes(gb, locale: locale), label: String(localized: "GB knowledge base")))
        }
        return figures
    }

    /// Con la prova: operatori mobile e attività parallele del piano su cui gira (se è nel listino: un piano non in
    /// vendita non c'è, e quelle due righe mancano), le quattro claim e, solo con il tetto di spesa a 0, "mai
    /// addebitati". Mai cosa succede oltre lo spazio o oltre i crediti: il listino pubblico non dice se la prova
    /// ferma i caricamenti o si ferma a giornata (contratto "Trial settings", §10 e §14). Senza prova: le sole claim
    /// (nessuna riga mentre il listino arriva).
    static func makeLines(state: AriaPriceListState, list: AriaPublicPriceList?, trial: AriaPublicTrial?,
                      locale: Locale) -> [String] {
        guard let trial else { return state == .loading ? [] : claims }
        var lines: [String] = []
        let tier = list?.tier(trial.tier)
        if let operators = tier?.mobileOperatorsIncluded {
            lines.append(String(localized: "Mobile app for \(operators) operators"))
        }
        if let tasks = tier?.maxParallelTasks {
            lines.append(String(localized: "\(tasks) parallel agent tasks"))
        }
        lines += claims
        if trial.overageSpendCapEur == 0 {
            lines.append(String(localized: "Extra credits are never billed during the trial"))
        }
        return lines
    }

    /// Le quattro claim senza numeri della prova.
    private static var claims: [String] {
        [String(localized: "Single · Vertical RAG"), String(localized: "Limited Work Orders"),
         String(localized: "Limited compliance"), String(localized: "Community support")]
    }

    /// Gli altri piani: quelli del listino (`tiers`), nell'ordine del server, tranne quello su cui gira la prova. Un
    /// piano con un prezzo non si sceglie dall'iscrizione; uno a contratto (senza prezzo) scrive alle vendite. Senza
    /// un listino pubblicato non c'è nessuna riga: l'app non elenca piani che il server non ha detto.
    static func makeOtherPlans(list: AriaPublicPriceList?, salesEmail: String?) -> [PlanRow] {
        guard let list else { return [] }
        let trimmed = salesEmail?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let email = trimmed.isEmpty ? defaultSalesEmail : trimmed
        let mailto = URL(string: "mailto:\(email)") ?? URL(string: "mailto:\(defaultSalesEmail)")!
        var seen = Set<String>()
        return list.tiers.compactMap { tier in
            guard !tier.key.isEmpty, tier.key != list.trial?.tier, seen.insert(tier.key).inserted else { return nil }
            return PlanRow(id: tier.key, name: tierName(tier.key), tagline: tagline(tier.key),
                           kind: tier.price == nil ? .contact(mailto) : .soon)
        }
    }

    /// La frase di presentazione di un piano, per le chiavi di cui l'app ha una traduzione (come i nomi); `nil` per
    /// ogni altra chiave.
    static func tagline(_ key: String) -> String? {
        switch key {
        case "basic": String(localized: "Ideal for single-site tasks.")
        case "basic_plus": String(localized: "Built for small to mid-size sites.")
        case "professional": String(localized: "Suitable for most teams.")
        case "enterprise": String(localized: "Designed for large-scale needs.")
        case "enterprise_ar_plus": String(localized: "AI in the operator’s field of view.")
        default: nil
        }
    }
}
