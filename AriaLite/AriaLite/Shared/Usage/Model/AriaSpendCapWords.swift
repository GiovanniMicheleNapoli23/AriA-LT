//
//  AriaSpendCapWords.swift
//  AriaLite
//
//  Created by Giovanni Michele on 09/12/26.
//
//  Le parole dello stop al tetto di spesa (contratto "Trial settings on the phone apps", §5, come `refusalWords` della
//  web: `credits.refused.*`). Si scrivono dal codice e dai dettagli, mai dal `message` del server.
//
//  • Lo stop giornaliero di una prova: l'azienda è in prova E il saldo non è a pool. Titolo "Today's credits are used
//    up", e quando ripartono: ora (HH:MM) e data di `resets_at` scritte in UTC con l'etichetta "UTC", mai spostate nel
//    fuso della persona. Senza `resets_at` il corpo è quello di un piano a pagamento.
//  • Un piano a pagamento con crediti al giorno: ripartono alle 00:00 UTC.
//  • Un piano a pool: ripartono all'inizio del prossimo ciclo, con la sua data.
//
//  "In prova" lo dice `on_trial` del rifiuto; se il rifiuto non lo porta (un turno già in streaming), lo dice `trial`
//  di GET /v1/usage/config. L'ora, se il rifiuto non la porta, è `today.resets_at` del saldo. Nessuna cifra è dell'app.
//

import Foundation

nonisolated struct AriaSpendCapWords: Sendable, Equatable {
    let title: String
    /// `nil` solo per un piano a pool di cui non si conosce l'inizio del prossimo ciclo.
    let body: String?
    /// "Ask an owner to raise the limit.", per chi non può alzarlo su un piano a pagamento. `nil` per chi può (ha la
    /// scheda del limite nella pagina Usage), in prova (il limite della prova non si alza) e quando non si sa.
    let nextStep: String?
    /// È lo stop giornaliero di una prova.
    let isTrialDayStop: Bool
    /// "Today's credits start again at 00:00 UTC on December 4.": la sola riga della ripartenza, per chi mostra lo
    /// stop di una prova fuori da una richiesta rifiutata (la pagina dei crediti). `nil` se l'ora non si conosce.
    var restart: String?

    /// Tutto in una frase, per un errore in linea o un messaggio della chat.
    var sentence: String {
        var text = title
        if let body { text += ". \(body)" }
        if let nextStep { text += body == nil ? ". \(nextStep)" : " \(nextStep)" }
        return text
    }

    static func make(stop: AriaSpendCapStop, allowance: AriaAllowance? = nil, config: AriaUsageConfig? = nil,
                     locale: Locale = .autoupdatingCurrent) -> AriaSpendCapWords {
        let pool = allowance?.mode == .pool
        let onTrial = stop.onTrial ?? (config?.isOnTrial == true)
        let trialDayStop = onTrial && !pool
        if trialDayStop {
            let restart = (stop.resetsAt ?? allowance?.todayResetsAt).map { resets in
                let time = AriaUsageDay.utcTime(resets)
                let date = AriaUsageDay.long(resets, locale: locale)
                return String(localized: "Today's credits start again at \(time) UTC on \(date).")
            }
            // Senza l'ora della ripartenza il corpo è quello di un piano a pagamento, come la web.
            let body = restart.map { "\(String(localized: "This request did not run and nothing was charged.")) \($0)" }
            return AriaSpendCapWords(title: String(localized: "Today's credits are used up"), body: body ?? dayBody,
                                     nextStep: nil, isTrialDayStop: true, restart: restart)
        }
        let body: String?
        if pool {
            body = (stop.resetsAt ?? allowance?.period?.resetsAt).map { resets in
                let date = AriaUsageDay.long(resets, locale: locale)
                return String(localized: "This cycle's included credits are used up, so this request did not run and nothing was charged. Usage within the included credits still works: they start again on \(date).")
            }
        } else {
            body = dayBody
        }
        let asksOwner = !onTrial && config?.canManagePlan == false
        return AriaSpendCapWords(title: String(localized: "Monthly spending limit reached"), body: body,
                                 nextStep: asksOwner ? String(localized: "Ask an owner to raise the limit.") : nil,
                                 isTrialDayStop: false)
    }

    private static var dayBody: String {
        String(localized: "Today's included credits are used up, so this request did not run and nothing was charged. Usage within the daily credits still works: they start again at 00:00 UTC.")
    }
}
