//
//  AriaTrialNoticeBanner.swift
//  AriaLite
//
//  Created by Giovanni Michele on 09/12/26.
//
//  L'avviso della prova sopra il composer: titolo, una riga sotto, [Choose a plan] e la X che segna letta quella
//  riga. Tono calmo (ambra, mai rosso): la fine di una prova non è un errore. Qui solo il disegno; le regole sono in
//  AriaTrialNoticeViewModel.
//

import SwiftUI

struct AriaTrialNoticeBanner: View {
    let model: AriaTrialNoticeViewModel
    @ScaledMetric(relativeTo: .caption2) private var closeSide: CGFloat = 26

    var body: some View {
        if let notice = model.notice {
            banner(notice)
                .transition(.move(edge: .bottom).combined(with: .opacity))
        }
    }

    private func banner(_ notice: AriaTrialNotice) -> some View {
        HStack(alignment: .center, spacing: 10) {
            Image(systemName: "calendar")
                .font(.footnote)
                .foregroundStyle(Color.liteWarning)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 6) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: notice.title).font(.footnote.weight(.semibold))
                    if let body = notice.body {
                        Text(verbatim: body).font(.footnote).foregroundStyle(.secondary)
                    }
                }
                Button("Choose a plan") { model.choosePlan() }
                    .font(.footnote.weight(.semibold))
                    .buttonStyle(.bordered)
                    .buttonBorderShape(.capsule)
                    .controlSize(.small)
                    .accessibilityIdentifier("trialNotice.choosePlan")
            }
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 4)
            Button {
                Task { await model.close() }
            } label: {
                Image(systemName: "xmark")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(.secondary)
                    .frame(width: closeSide, height: closeSide)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Dismiss")
        }
        .padding(.leading, 12)
        .padding(.trailing, 6)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .ariaGlass(in: RoundedRectangle(cornerRadius: 16, style: .continuous), tint: Color.liteWarning.opacity(0.14))
        .accessibilityElement(children: .contain)
    }
}
