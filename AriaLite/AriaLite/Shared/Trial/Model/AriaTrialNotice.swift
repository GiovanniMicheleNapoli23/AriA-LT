//
//  AriaTrialNotice.swift
//  AriaLite
//
//  Created by Giovanni Michele on 09/12/26.
//
//  Gli avvisi della prova che la casella porta agli Owner (contratto "Trial settings on the phone apps", §7), con le
//  parole della web (`notifications.usage.trial_*`):
//
//  • `trial_days_left` (`days_left` come stringa, `ends_on`): "3 days left in your trial" e "Your trial ends on
//    Dec 14." Vale solo per la prova in corso: `ends_on` deve essere quello di GET /v1/usage/config → `trial`, così la
//    riga di una prova passata, o di una fine poi spostata, non si mostra.
//  • `trial_ended` con `locks` falso: la prova è finita e l'azienda non si blocca. Con `locks` vero la sua faccia è la
//    schermata del blocco, e qui non si mostra.
//
//  Uno alla volta: la riga non letta più recente (per `created_at`). Ogni altro `kind` si salta. I giorni e le date
//  sono quelli della riga: l'app non conta niente.
//

import Foundation

nonisolated struct AriaTrialNotice: Sendable, Equatable, Identifiable {
    static let daysLeftKind = "trial_days_left"
    static let endedKind = "trial_ended"

    /// L'id della riga: è quello che si segna letto.
    let id: String
    let title: String
    let body: String?

    /// L'avviso da mostrare, se c'è. `trial`: la prova in corso secondo il server (`nil` se non c'è).
    static func newest(in rows: [AriaInboxNotification], trial: AriaUsageTrial?,
                       locale: Locale = .autoupdatingCurrent) -> AriaTrialNotice? {
        // Prima si sceglie la riga (un passaggio solo, senza ordinare né formattare), poi si scrive solo quella.
        let row = rows.lazy.filter { shows($0, trial: trial) }
            .max { ($0.createdAt ?? .distantPast) < ($1.createdAt ?? .distantPast) }
        return row.map { make($0, locale: locale) }
    }

    /// La riga è di quelle che l'app mostra: non letta, di un tipo che conosce, e ancora valida.
    static func shows(_ row: AriaInboxNotification, trial: AriaUsageTrial?) -> Bool {
        guard !row.read else { return false }
        switch row.kind {
        case daysLeftKind:
            guard let endsOn = row.params["ends_on"], let trial else { return false }
            return endsOn == trial.endsOn
        case endedKind:
            return row.params["locks"] != "true"
        default:
            return false
        }
    }

    /// Le parole di una riga già scelta con `shows`.
    static func make(_ row: AriaInboxNotification, locale: Locale) -> AriaTrialNotice {
        if row.kind == endedKind {
            return AriaTrialNotice(id: row.id, title: String(localized: "Your trial has ended"),
                                   body: String(localized: "Your free trial is over. Choose a plan to carry on."))
        }
        let day = row.params["ends_on"].flatMap { AriaUsageDay.short($0, locale: locale) }
        return AriaTrialNotice(id: row.id, title: daysLeftTitle(row.params["days_left"]),
                               body: day.map { String(localized: "Your trial ends on \($0).") })
    }

    /// "3 days left in your trial" (col plurale del catalogo); senza un numero intero positivo, "Your trial is
    /// ending soon".
    static func daysLeftTitle(_ raw: String?) -> String {
        guard let raw, let days = Int(raw.trimmingCharacters(in: .whitespaces)), days > 0 else {
            return String(localized: "Your trial is ending soon")
        }
        return String(localized: "\(days) days left in your trial")
    }
}
