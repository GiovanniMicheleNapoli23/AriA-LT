//
//  AriaBackend+Trial.swift
//  AriaLite
//
//  Created by Giovanni Michele on 07/12/26.
//
//  Quello che le viste chiedono della prova (contratto "Trial settings on the phone apps"): se l'azienda attiva è
//  bloccata (§3), chi può scegliere il piano e come si chiama l'Owner (§4), e il testo di un rifiuto che riprovare non
//  cambia. Per il blocco vale GET /v1/me (`trialEnded`) e, finché non arriva, il 402 `trial_ended` che ha bloccato.
//  Ogni decisione è del server: qui non si calcola un limite né una data.
//

import Foundation

extension AriaBackend {
    /// Il blocco in vigore: quello di GET /v1/me, o quello dell'ultimo rifiuto finché /v1/me non lo conferma.
    var trialLock: AriaTrialEnded? { trialEnded ?? trialEndedRefusal }

    /// L'azienda attiva è bloccata: ContentView mostra la schermata del blocco al posto dell'app. Nessuna uscita,
    /// l'azienda resta selezionata.
    var isTrialLocked: Bool { trialLock != nil }

    /// Mostrare [Choose a plan]. Con l'azienda bloccata lo dice il blocco (`canChoosePlan`, regola 5); senza blocco
    /// il server non manda quel campo e vale il ruolo di GET /v1/me: solo un Owner sceglie.
    var canChoosePlan: Bool { trialLock?.canChoosePlan ?? (membership?.role == Self.ownerRole) }

    /// Il ruolo dell'Owner in `membership.role`.
    static let ownerRole = "owner"

    /// Il nome dell'Owner a cui chiedere di scegliere il piano: lo dice solo il blocco, e può mancare.
    var planOwnerName: String? { trialLock?.ownerName }

    /// L'azienda è in prova: lo dice `trial` di GET /v1/usage/config, mai il nome o la chiave del piano.
    var isOnTrial: Bool { usage.config?.isOnTrial == true }

    /// Il testo di un rifiuto che riprovare subito non cambia e che ha le sue parole: il blocco di fine prova, lo
    /// stop al tetto di spesa (con quello che l'app sa di crediti e prova) e lo spazio pieno. `nil` per ogni altro
    /// errore: resta il suo `localizedDescription`.
    func refusalText(for error: any Error) -> String? {
        switch error as? AriaError {
        case .trialEnded?, .storageFull?: error.localizedDescription
        case .spendCapReached(let stop)?: spendCapWords(for: stop).sentence
        default: nil
        }
    }

    /// Le parole dello stop al tetto di spesa, con il saldo e la config già letti (l'ora della ripartenza, se il
    /// rifiuto non la porta, e chi può alzare il limite).
    func spendCapWords(for stop: AriaSpendCapStop) -> AriaSpendCapWords {
        AriaSpendCapWords.make(stop: stop, allowance: usage.allowance, config: usage.config)
    }
}
