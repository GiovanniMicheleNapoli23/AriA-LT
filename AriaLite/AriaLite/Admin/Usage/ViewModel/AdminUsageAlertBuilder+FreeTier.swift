//
//  AdminUsageAlertBuilder+FreeTier.swift
//  AriaLite
//
//  Created by Giovanni Michele on 25/11/26.
//
//  L'avviso della pagina Usage per un'azienda sul piano gratuito (contratto "The Free plan", §9): solo la pausa, con le
//  sue parole (`overage` o `capped` di un'azienda gratuita sono la pausa). Nessuna frase dei piani a pagamento (crediti
//  extra, fatturato, modello più leggero, tetto di spesa) e nessuna azione di vendita.
//

import Foundation

nonisolated extension AdminUsageAlertBuilder {
    static func free(_ f: AdminUsageFacts) -> AdminUsageAlert? {
        let state = f.dashboard.state
        guard state == .overage || state == .capped || f.pause != nil else { return nil }
        let text = f.pause ?? AriaDemoPauseText.make(resumesAt: nil, freeTier: nil)
        return AdminUsageAlert(tone: .warning, title: text.headline, body: text.detail)
    }
}
