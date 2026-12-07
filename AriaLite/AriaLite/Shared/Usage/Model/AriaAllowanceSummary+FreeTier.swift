//
//  AriaAllowanceSummary+FreeTier.swift
//  AriaLite
//
//  Created by Giovanni Michele on 25/11/26.
//
//  I testi del saldo per un'azienda sul piano gratuito (contratto "The Free plan", §9): il conteggio è dell'azienda e
//  scorre su 24 ore mobili, quindi mai "resets at 00:00 UTC" né un rinnovo con la data, e mai le parole dei piani a
//  pagamento (crediti extra, "work continues as usual", fatturato, modello più leggero, soldi). Lo stato `overage` (o
//  `capped`) di un'azienda gratuita è la pausa: si dice con le parole della pausa. Solo le cifre del server.
//

import Foundation

nonisolated extension AriaAllowanceSummary.Figures {
    /// "Credits refill over a rolling 24 hours."
    static var rollingLine: String { String(localized: "Credits refill over a rolling 24 hours.") }

    /// Le parole della pausa: quelle del chiamante, altrimenti quelle senza ora (nessuna frase dei piani a pagamento).
    private var pauseText: AriaDemoPauseText {
        pause ?? AriaDemoPauseText.make(resumesAt: nil, freeTier: nil)
    }

    /// Titolo, seconda riga e anello: "27.6 credits available" con "refills in 3 h" (o la frase delle 24 ore mobili).
    func freeTrigger() -> (headline: String, subline: String?, ring: Double?) {
        if pausing {
            let text = pauseText
            return (text.headline, text.detail, 1)
        }
        guard kind == .daily else {
            let count = number(consumed)
            let headline = isOne(consumed) ? String(localized: "1 credit used") : String(localized: "\(count) credits used")
            return (headline, nil, nil)
        }
        let room = AriaCredits.floorOneDecimal(available ?? 0)
        let count = number(room)
        let headline = isOne(room) ? String(localized: "1 credit available") : String(localized: "\(count) credits available")
        let total = window?.dailyAllowance ?? 0
        return (headline, refillText ?? Self.rollingLine, total > 0 ? unit((available ?? 0) / total) : 0)
    }

    /// La cifra grande: i crediti che restano nelle 24 ore, con la frase delle ore mobili sotto.
    func freeBig() -> AriaAllowanceSummary.Big {
        if pausing {
            return .init(value: number(0), label: String(localized: "credits available"), note: nil)
        }
        guard kind == .daily else {
            let label = isOne(consumed) ? String(localized: "credit used") : String(localized: "credits used")
            return .init(value: number(consumed), label: label, note: nil)
        }
        let room = AriaCredits.floorOneDecimal(available ?? 0)
        let label = isOne(room) ? String(localized: "credit available") : String(localized: "credits available")
        return .init(value: number(room), label: label, note: Self.rollingLine)
    }

    /// L'avviso: solo la pausa, con le sue parole. Nessun altro stato ha parole sul Free.
    func freeAlert() -> AriaAllowanceSummary.Alert? {
        guard pausing else { return nil }
        let text = pauseText
        return .init(title: text.headline, body: text.detail, severity: .critical, offersPlanChange: false)
    }
}
