//
//  AriaDemoChatBannersViewModel.swift
//  AriaLite
//
//  Created by Giovanni Michele on 25/11/26.
//
//  Gli avvisi della demo gratuita sopra il composer della chat: uno alla volta. La pausa dell'IA vince; i giorni
//  rimasti si mostrano solo quando la pausa non c'è. Tiene anche il foglio della scelta del piano, aperto da
//  [Choose a plan] di entrambi.
//

import Foundation
import Observation

@MainActor
@Observable
final class AriaDemoChatBannersViewModel {
    enum Content: Equatable {
        case pause
        case daysLeft(AriaDemoDaysLeftViewModel.Banner)
    }

    let pause: AriaDemoPauseBannerViewModel
    let daysLeft: AriaDemoDaysLeftViewModel
    /// Il foglio della scelta del piano (AriaPlanPickerView) è aperto.
    var isChoosingPlan = false

    init(backend: AriaBackend) {
        pause = AriaDemoPauseBannerViewModel(backend: backend)
        daysLeft = AriaDemoDaysLeftViewModel(backend: backend)
    }

    /// L'avviso da disegnare, se c'è.
    var content: Content? {
        if pause.isVisible { return .pause }
        return daysLeft.banner.map(Content.daysLeft)
    }

    func choosePlan() {
        isChoosingPlan = true
    }
}
