//
//  AriaDemoLockCopy.swift
//  AriaLite
//
//  Created by Giovanni Michele on 25/11/26.
//
//  Le parole della schermata di blocco (contratto "The Free plan on the phone apps", §4): una per l'Owner, che può
//  scegliere il piano, e una per tutti gli altri, che col nome dell'Owner (o senza, se il server non lo dice).
//

import Foundation

nonisolated struct AriaDemoLockCopy: Sendable, Equatable {
    let title: String
    let body: String

    /// `canChoosePlan` decide la schermata (mai `isOwner`); `ownerName` vuoto vale "senza nome".
    static func make(canChoosePlan: Bool, ownerName: String?) -> AriaDemoLockCopy {
        if canChoosePlan {
            return AriaDemoLockCopy(
                title: String(localized: "Your free demo has ended."),
                body: String(localized: "Liked what you saw? Choose a plan to keep using AriA. Your data is kept."))
        }
        let title = String(localized: "Your company's free demo has ended.")
        guard let name = AriaFreeTier.nonEmpty(ownerName) else {
            return AriaDemoLockCopy(title: title, body: String(localized: "Its owner can choose a plan to keep using AriA."))
        }
        return AriaDemoLockCopy(title: title,
                                body: String(localized: "\(name) (owner) can choose a plan to keep using AriA."))
    }
}
