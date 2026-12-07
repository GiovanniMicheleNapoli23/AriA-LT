//
//  AdminDocumentsFailure.swift
//  AriaLite
//
//  Created by Giovanni Michele on 22/10/26.
//
//  Come la sezione Documents racconta un errore. Un 403 è un ruolo senza permesso (es. member che
//  carica o cancella): si dice chiaramente e si resta dentro. Solo la sessione scaduta passa da `backend.handle`.
//  Un rifiuto del Free plan (pausa dei crediti, spazio pieno, demo finita) non è mai un'uscita dall'account: ha le
//  sue parole (`backend.freeTierMessage`) e fa rileggere la demo da GET /v1/me.
//

import Foundation

@MainActor
enum AdminDocumentsFailure {
    /// Il testo da mostrare; `nil` se non c'è niente da dire (richiesta annullata da una nuova).
    static func message(for error: any Error, backend: AriaBackend) -> String? {
        if error is CancellationError || (error as? URLError)?.code == .cancelled { return nil }
        switch error as? AriaError {
        case .signedOut?:
            backend.handle(error)
            return error.localizedDescription
        case .freeTier(let refusal)?:
            backend.noteFreeTier(refusal)
            return backend.freeTierMessage(for: error) ?? error.localizedDescription
        case .http(let status, _)? where status == 403:
            return roleMessage
        case .notOnPhone?, .permissionDenied?:
            return roleMessage
        case .http(let status, _)? where status == 404:
            return String(localized: "Document not found. It may have been deleted.")
        case .http(let status, _)? where status == 413:
            return String(localized: "This file is too large to upload.")
        default:
            return error.localizedDescription
        }
    }

    static var roleMessage: String {
        String(localized: "Your role isn't allowed to do this. Ask a company owner or admin.")
    }
}
