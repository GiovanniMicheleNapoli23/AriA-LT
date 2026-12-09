//
//  AriaTrialLockCopy.swift
//  AriaLite
//
//  Created by Giovanni Michele on 07/12/26.
//
//  Le parole della schermata di blocco di fine prova (contratto "Trial settings on the phone apps", §3, le stesse
//  della web: `trialLock.*`). L'Owner (`canChoosePlan`) legge che può scegliere un piano; chiunque altro a chi
//  chiederlo, col nome dell'Owner o "an Owner" se il server non lo dice.
//

import Foundation

nonisolated struct AriaTrialLockCopy: Sendable, Equatable {
    let title: String
    /// "Company: Acme"; `nil` se il nome dell'azienda non si conosce.
    let company: String?
    /// "The trial ended on December 14."; `nil` se il server non dice il giorno.
    let endedOn: String?
    let body: String
    /// "Ask Ada Rossi to choose a plan": solo per chi non può scegliere.
    let ask: String?

    /// `canChoosePlan` decide la schermata, mai il ruolo. L'ultimo giorno è una data UTC e si scrive così com'è.
    static func make(lock: AriaTrialEnded, companyName: String?, locale: Locale = .autoupdatingCurrent) -> AriaTrialLockCopy {
        let name = companyName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let day = lock.endedOn.flatMap { AriaUsageDay.long($0, locale: locale) }
        return AriaTrialLockCopy(
            title: String(localized: "Your trial has ended"),
            company: name.isEmpty ? nil : String(localized: "Company: \(name)"),
            endedOn: day.map { String(localized: "The trial ended on \($0).") },
            body: lock.canChoosePlan
                ? String(localized: "Choose a plan to keep using AriA.")
                : String(localized: "AriA opens again as soon as a plan is chosen."),
            ask: lock.canChoosePlan ? nil : ask(ownerName: lock.ownerName))
    }

    /// "Ask Ada Rossi to choose a plan"; senza il nome, "Ask an Owner to choose a plan". Anche per chi prova a
    /// scegliere il piano senza esserne l'Owner.
    static func ask(ownerName: String?) -> String {
        let owner = ownerName ?? String(localized: "an Owner")
        return String(localized: "Ask \(owner) to choose a plan")
    }
}
