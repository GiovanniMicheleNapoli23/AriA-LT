//
//  AriaTrialOffer+FreeTier.swift
//  AriaLite
//
//  Created by Giovanni Michele on 25/11/26.
//
//  La card della demo quando il listino dice `trial.tier == "free"` (contratto "The Free plan", §10): le righe della
//  tabella (crediti al giorno, spazio, modello), utenti e attività in parallelo solo se il listino li manda. Ogni cifra
//  viene dal server; un `null` nasconde la sua riga. Mai un prezzo, né le righe del piano Basic.
//

import Foundation

nonisolated extension AriaTrialOffer {
    /// Gli utenti, solo se il listino dà un tetto.
    static func makeFreeFigures(_ trial: AriaPublicTrial?, locale: Locale) -> [Figure] {
        guard let cap = trial?.userCap else { return [] }
        let label = cap == 1 ? String(localized: "user") : String(localized: "users")
        return [Figure(value: number(cap, locale: locale), label: label)]
    }

    /// Crediti al giorno, spazio durante la demo, modello e, se noti, le attività in parallelo.
    static func makeFreeLines(_ trial: AriaPublicTrial?, locale: Locale) -> [String] {
        guard let trial else { return [] }
        var lines: [String] = []
        if let credits = trial.creditsPerDay {
            let count = number(credits, locale: locale)
            lines.append(credits == 1 ? String(localized: "\(count) AI credit a day") : String(localized: "\(count) AI credits a day"))
        }
        if let gb = trial.kbCapacityGb {
            let size = gigabytes(gb, locale: locale)
            lines.append(String(localized: "Uploads stop at \(size) GB during the demo."))
        }
        lines.append(String(localized: "Haiku by default; Sonnet uses your daily credits faster"))
        if let tasks = trial.parallelTasks {
            lines.append(String(localized: "\(tasks) parallel agent tasks"))
        }
        return lines
    }
}
