//
//  AriaDemoChatBanner.swift
//  AriaLite
//
//  Created by Giovanni Michele on 25/11/26.
//
//  L'avviso della demo gratuita sopra il composer: la pausa dell'IA oppure i giorni rimasti, mai insieme.
//  Tono calmo (ambra, mai rosso). Qui solo il disegno: la scelta e le regole sono nei view model.
//

import SwiftUI

struct AriaDemoChatBanner: View {
    let model: AriaDemoChatBannersViewModel

    var body: some View {
        switch model.content {
        case .pause:
            AriaDemoPauseBanner(model: model.pause, onChoosePlan: model.choosePlan)
                .transition(.move(edge: .bottom).combined(with: .opacity))
        case .daysLeft(let banner):
            AriaDemoDaysLeftBanner(banner: banner, canChoosePlan: model.daysLeft.canChoosePlan,
                                   onChoosePlan: model.choosePlan) {
                Task { await model.daysLeft.close() }
            }
            .transition(.move(edge: .bottom).combined(with: .opacity))
        case nil:
            EmptyView()
        }
    }
}
