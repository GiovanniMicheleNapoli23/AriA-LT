//
//  AriaDemoDaysLeft.swift
//  AriaLite
//
//  Created by Giovanni Michele on 25/11/26.
//
//  Le regole dell'avviso dei giorni rimasti della demo (contratto §9): un solo avviso alla volta, e candidata è solo
//  la riga `demo_days_left` più recente (per `created_at`, non per ordine della lista), se non è letta e se la sua
//  `ends_on` è quella di `freeTier`. Il numero nel testo viene da `freeTier.daysLeft`, mai dalla riga.
//

import Foundation

nonisolated enum AriaDemoDaysLeft {
    /// Il `kind` della riga della casella.
    static let kind = "demo_days_left"

    /// La riga da mostrare, se c'è. Solo con la demo in corso e non bloccata (`isActive`), e con `ends_on` uguale a
    /// quella di `/v1/me`: una riga di una demo passata o di un'altra azienda non vale.
    static func candidate(in rows: [AriaInboxNotification], freeTier: AriaFreeTier?) -> AriaInboxNotification? {
        guard let freeTier, freeTier.isActive, let endsOn = freeTier.endsOn else { return nil }
        let newest = rows.filter { $0.kind == kind }.max { ($0.createdAt ?? .distantPast) < ($1.createdAt ?? .distantPast) }
        guard let newest, !newest.read, newest.params["ends_on"] == endsOn else { return nil }
        return newest
    }

    /// "Today is the last day…" per 0, altrimenti il plurale del catalogo (one / other). `nil` senza un numero.
    static func text(daysLeft: Int?) -> String? {
        guard let daysLeft, daysLeft >= 0 else { return nil }
        if daysLeft == 0 { return String(localized: "Today is the last day of your free demo.") }
        return String(localized: "\(daysLeft) days left in your free demo.")
    }
}
