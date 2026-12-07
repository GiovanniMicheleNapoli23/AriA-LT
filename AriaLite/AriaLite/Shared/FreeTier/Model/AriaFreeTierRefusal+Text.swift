//
//  AriaFreeTierRefusal+Text.swift
//  AriaLite
//
//  Created by Giovanni Michele on 25/11/26.
//
//  Il testo di un rifiuto del Free plan quando chi lo mostra ha solo l'errore (AriaError.errorDescription). Chi ha
//  anche GET /v1/me (AriaBackend.freeTier) usa le funzioni con `freeTier`/`canChoosePlan`, che sono più precise:
//  l'ultimo giorno della pausa, la pausa senza fine, il nome dell'Owner.
//

import Foundation

nonisolated extension AriaFreeTierRefusal {
    var localized: String {
        switch code {
        case .demoEnded:
            isOwner == true
                ? String(localized: "Your free demo has ended.")
                : String(localized: "Your company's free demo has ended.")
        case .dailyLimit:
            AriaDemoPauseText.make(resumesAt: resumesAt, freeTier: nil).sentence
        case .storageFull:
            Self.storageFullSentence(canChoosePlan: isOwner == true, ownerName: ownerName)
        case .planChoiceOwnerOnly:
            Self.ownerOnly(ownerName: ownerName)
        case .notOnFreeTier, .planChoiceRequired:
            String(localized: "We could not save your choice. Try again.")
        }
    }

    /// Titolo dello spazio pieno (§6).
    static var storageFullTitle: String { String(localized: "Your free demo's storage is full") }

    /// Cosa fare con lo spazio pieno: [Choose a plan] per chi può, altrimenti chiedere all'Owner. Mai "elimina
    /// documenti": durante la demo non libera spazio.
    static func storageFullBody(canChoosePlan: Bool, ownerName: String?) -> String {
        if canChoosePlan { return String(localized: "Choose a plan to add more documents.") }
        let owner = ownerName ?? String(localized: "an owner")
        return String(localized: "Ask \(owner) to choose a plan to add more documents.")
    }

    static func storageFullSentence(canChoosePlan: Bool, ownerName: String?) -> String {
        "\(storageFullTitle). \(storageFullBody(canChoosePlan: canChoosePlan, ownerName: ownerName))"
    }

    /// "Only Ada Rossi can choose a plan" (§7).
    static func ownerOnly(ownerName: String?) -> String {
        if let ownerName { return String(localized: "Only \(ownerName) can choose a plan") }
        return String(localized: "Only the company's owner can choose a plan")
    }
}
