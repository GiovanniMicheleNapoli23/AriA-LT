//
//  AriaBackend+FreeTier.swift
//  AriaLite
//
//  Created by Giovanni Michele on 25/11/26.
//
//  Quello che le viste chiedono della demo gratuita (contratto "The Free plan on the phone apps"): blocco, pausa,
//  chi può scegliere il piano e il nome dell'Owner. Tutto da GET /v1/me (`freeTier`) e, finché non arriva, dall'ultimo
//  rifiuto 402. La scelta del piano è POST /v1/companies/{company_id}/plan-choice.
//

import Foundation

extension AriaBackend {
    /// L'azienda attiva è bloccata (demo finita): ContentView mostra la schermata del blocco al posto dell'app.
    var isDemoLocked: Bool { freeTier?.locked == true || demoEndedRefusal != nil }

    /// L'IA è in pausa per i crediti delle 24 ore. Niente è bloccato: lavori, asset e documenti vanno avanti.
    var isDemoPaused: Bool { !isDemoLocked && (freeTier?.pausedToday == true || dailyLimitRefusal != nil) }

    /// Mostrare [Choose a plan]: da GET /v1/me; con il solo rifiuto `demo_ended`, `is_owner` finché /v1/me non risponde.
    var canChoosePlan: Bool { freeTier?.canChoosePlan ?? demoEndedRefusal?.isOwner ?? false }

    /// Il nome dell'Owner per le parole del blocco e dello spazio pieno; può mancare.
    var demoOwnerName: String? { freeTier?.ownerName ?? demoEndedRefusal?.ownerName ?? dailyLimitRefusal?.ownerName }

    /// Le parole della pausa con quello che l'app sa: l'ora del rifiuto (o di /v1/me) e l'ultimo giorno della demo.
    func demoPauseText(for refusal: AriaFreeTierRefusal? = nil, now: Date = .now) -> AriaDemoPauseText {
        AriaDemoPauseText.make(resumesAt: refusal?.resumesAt ?? dailyLimitRefusal?.resumesAt, freeTier: freeTier, now: now)
    }

    /// Il testo da mostrare per un errore, con quello che l'app sa della demo (pausa con l'ultimo giorno, spazio pieno
    /// con `canChoosePlan` e il nome dell'Owner). Ogni altro errore resta il suo `localizedDescription`.
    func freeTierMessage(for error: any Error) -> String? {
        guard case .freeTier(let refusal)? = error as? AriaError else { return nil }
        switch refusal.code {
        case .dailyLimit:
            return demoPauseText(for: refusal).sentence
        case .storageFull:
            return AriaFreeTierRefusal.storageFullSentence(canChoosePlan: canChoosePlan,
                                                           ownerName: refusal.ownerName ?? demoOwnerName)
        case .planChoiceOwnerOnly:
            return AriaFreeTierRefusal.ownerOnly(ownerName: demoOwnerName)
        default:
            return refusal.localized
        }
    }
}
