//
//  AriaDemoDaysLeftBanner.swift
//  AriaLite
//
//  Created by Giovanni Michele on 25/11/26.
//
//  I giorni rimasti della demo, con la X che segna letta quella riga e [Choose a plan].
//

import SwiftUI

/// "3 days left in your free demo." con la X (segna letta quella riga) e, se si può, "Choose a plan".
struct AriaDemoDaysLeftBanner: View {
    let banner: AriaDemoDaysLeftViewModel.Banner
    let canChoosePlan: Bool
    var onChoosePlan: () -> Void
    var onClose: () -> Void
    @ScaledMetric(relativeTo: .caption2) private var closeSide: CGFloat = 26

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            Image(systemName: "calendar")
                .font(.footnote)
                .foregroundStyle(Color.liteWarning)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 6) {
                Text(banner.text).font(.footnote.weight(.medium))
                if canChoosePlan {
                    Button("Choose a plan", action: onChoosePlan)
                        .font(.footnote.weight(.semibold))
                        .buttonStyle(.bordered)
                        .buttonBorderShape(.capsule)
                        .controlSize(.small)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 4)
            Button(action: onClose) {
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
