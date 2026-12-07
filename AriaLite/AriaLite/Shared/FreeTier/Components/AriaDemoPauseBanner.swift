//
//  AriaDemoPauseBanner.swift
//  AriaLite
//
//  Created by Giovanni Michele on 25/11/26.
//
//  La pausa dell'IA sopra il composer: titolo, quando torna e [Choose a plan]. Ambra, mai rosso.
//

import SwiftUI

/// La pausa dell'IA: titolo, quando torna e, se si può, "Choose a plan". Una sola rilettura di /v1/me, all'ora della ripresa.
struct AriaDemoPauseBanner: View {
    let model: AriaDemoPauseBannerViewModel
    var onChoosePlan: () -> Void

    var body: some View {
        let text = model.text
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "clock.fill")
                    .font(.footnote)
                    .foregroundStyle(Color.liteWarning)
                    .padding(.top, 2)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(text.headline).font(.footnote.weight(.semibold))
                    Text(text.detail).font(.footnote).foregroundStyle(.secondary)
                }
                .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            if model.canChoosePlan {
                Button("Choose a plan", action: onChoosePlan)
                    .font(.footnote.weight(.semibold))
                    .buttonStyle(.bordered)
                    .buttonBorderShape(.capsule)
                    .controlSize(.small)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .ariaGlass(in: RoundedRectangle(cornerRadius: 16, style: .continuous), tint: Color.liteWarning.opacity(0.14))
        .accessibilityElement(children: .contain)
        .task(id: model.resumesAt) { await model.refreshWhenResumed() }
    }
}
