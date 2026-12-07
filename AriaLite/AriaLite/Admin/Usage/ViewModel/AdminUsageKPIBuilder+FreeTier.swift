//
//  AdminUsageKPIBuilder+FreeTier.swift
//  AriaLite
//
//  Created by Giovanni Michele on 25/11/26.
//
//  La tessera dei crediti per un'azienda sul piano gratuito (contratto "The Free plan", §9): una sola, le ultime 24 ore
//  mobili (`window.consumed`) contro i crediti al giorno. Niente ciclo, proiezione, crediti extra né soldi: il Free non li ha.
//

import Foundation

nonisolated extension AdminUsageKPIBuilder {
    static func freeKPIs(_ f: AdminUsageFacts) -> [AdminUsageKPI] {
        let hours = f.allowance?.window?.hours ?? 24
        let label = String(localized: "Last \(hours) hours")
        guard let used = f.allowance?.window?.consumed else {
            return [AdminUsageKPI(id: .today, label: label, value: "—", unit: "")]
        }
        var tile = AdminUsageKPI(id: .today, label: label, value: f.credits(used), unit: unit)
        if let daily = f.daily.map(f.credits) {
            tile.sub = String(localized: "\(daily) a day included")
        }
        return [tile]
    }
}
