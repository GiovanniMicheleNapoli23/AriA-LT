//
//  AriaFreeTier.swift
//  AriaLite
//
//  Created by Giovanni Michele on 25/11/26.
//
//  `freeTier` di GET /v1/me (contratto "The Free plan on the phone apps", §2): la demo gratuita dell'azienda attiva.
//  `nil` quando l'azienda non è sul Free plan (o prima della release): allora l'app non disegna niente della demo.
//  Ogni cifra e ogni decisione (blocco, pausa, giorni) è del server: qui non si calcola niente. Lettura tollerante:
//  un campo illeggibile vale `nil` (o `false`) e non fa fallire GET /v1/me.
//

import Foundation

nonisolated struct AriaFreeTier: Decodable, Sendable, Equatable {
    /// `active` o `ended`. Solo informativo: si decide con `locked` e `pausedToday`, mai con la fase (un'azienda di
    /// prova del team può leggere `ended` e non essere bloccata).
    var phase: String?
    /// Primo e ultimo giorno della demo, date UTC semplici (`YYYY-MM-DD`); `endsOn` è incluso.
    var startsOn: String?
    var endsOn: String?
    /// 0 nell'ultimo giorno.
    var daysLeft: Int?
    /// Quota del limite di token della demo già usata, da 0 a 1. Mai mostrata come token.
    var usedShare: Double?
    /// `time` o `cap`; `nil` finché la demo è attiva.
    var endedReason: String?
    var endedAt: Date?
    /// La demo è finita e l'azienda è bloccata: la schermata del blocco al posto dell'app.
    var locked = false
    var isOwner = false
    var ownerName: String?
    /// Mostrare [Choose a plan]. Oggi vero solo per l'Owner (mai dedotto da `isOwner`).
    var canChoosePlan = false
    /// I crediti delle ultime 24 ore sono finiti: le nuove azioni IA sono rifiutate fino a `resumesAt`.
    var pausedToday = false
    /// Quando l'IA torna. `nil` se non in pausa, e anche per una pausa senza fine (0 crediti al giorno).
    var resumesAt: Date?
    /// Il contatore delle 24 ore sui crediti al giorno, da 0 a 1.
    var todayUsedShare: Double?

    init(phase: String? = "active", startsOn: String? = nil, endsOn: String? = nil, daysLeft: Int? = nil,
         usedShare: Double? = nil, endedReason: String? = nil, endedAt: Date? = nil, locked: Bool = false,
         isOwner: Bool = false, ownerName: String? = nil, canChoosePlan: Bool = false, pausedToday: Bool = false,
         resumesAt: Date? = nil, todayUsedShare: Double? = nil) {
        self.phase = phase
        self.startsOn = startsOn
        self.endsOn = endsOn
        self.daysLeft = daysLeft
        self.usedShare = usedShare
        self.endedReason = endedReason
        self.endedAt = endedAt
        self.locked = locked
        self.isOwner = isOwner
        self.ownerName = ownerName
        self.canChoosePlan = canChoosePlan
        self.pausedToday = pausedToday
        self.resumesAt = resumesAt
        self.todayUsedShare = todayUsedShare
    }

    private enum CodingKeys: String, CodingKey {
        case phase, startsOn, endsOn, daysLeft, usedShare, endedReason, endedAt, locked, isOwner, ownerName
        case canChoosePlan, pausedToday, resumesAt, todayUsedShare
    }

    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        phase = try? c.decodeIfPresent(String.self, forKey: .phase)
        startsOn = try? c.decodeIfPresent(String.self, forKey: .startsOn)
        endsOn = try? c.decodeIfPresent(String.self, forKey: .endsOn)
        daysLeft = try? c.decodeIfPresent(Int.self, forKey: .daysLeft)
        usedShare = try? c.decodeIfPresent(Double.self, forKey: .usedShare)
        endedReason = try? c.decodeIfPresent(String.self, forKey: .endedReason)
        endedAt = AriaDate.parse(try? c.decodeIfPresent(String.self, forKey: .endedAt))
        locked = (try? c.decodeIfPresent(Bool.self, forKey: .locked)) ?? false
        isOwner = (try? c.decodeIfPresent(Bool.self, forKey: .isOwner)) ?? false
        ownerName = (try? c.decodeIfPresent(String.self, forKey: .ownerName)).flatMap(Self.nonEmpty)
        canChoosePlan = (try? c.decodeIfPresent(Bool.self, forKey: .canChoosePlan)) ?? false
        pausedToday = (try? c.decodeIfPresent(Bool.self, forKey: .pausedToday)) ?? false
        resumesAt = AriaDate.parse(try? c.decodeIfPresent(String.self, forKey: .resumesAt))
        todayUsedShare = try? c.decodeIfPresent(Double.self, forKey: .todayUsedShare)
    }

    /// La demo è ancora in corso: è la condizione del banner dei giorni rimasti (con `locked` falso).
    var isActive: Bool { phase == "active" && !locked }

    /// La fine della finestra della demo: l'inizio (UTC) del giorno dopo `endsOn`. `nil` se `endsOn` non si legge.
    var windowEnd: Date? {
        guard let endsOn, let lastDay = AriaUsageDay.date(endsOn) else { return nil }
        return lastDay.addingTimeInterval(24 * 60 * 60)
    }

    static func nonEmpty(_ text: String?) -> String? {
        guard let trimmed = text?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else { return nil }
        return trimmed
    }
}
