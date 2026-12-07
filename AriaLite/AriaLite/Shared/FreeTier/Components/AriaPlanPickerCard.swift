//
//  AriaPlanPickerCard.swift
//  AriaLite
//
//  Created by Giovanni Michele on 25/11/26.
//
//  Una scheda del selettore del piano: nome, frase, prezzo di listino (se c'è) e il pulsante "Choose {plan}".
//

import SwiftUI

struct AriaPlanPickerCard: View {
    let option: AriaPlanOption
    let isSaving: Bool
    let isEnabled: Bool
    let choose: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: option.name)
                    .font(.headline)
                    .foregroundStyle(Color.liteText)
                if let tagline = option.tagline {
                    Text(verbatim: tagline)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                if let price = option.price {
                    Text(verbatim: price)
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(Color.liteText)
                        .padding(.top, 2)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Button(action: choose) {
                ZStack {
                    if isSaving {
                        ProgressView().tint(Color.liteOnAccent)
                    } else {
                        Text(verbatim: option.buttonTitle)
                    }
                }
                .font(.headline)
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .tint(Color.liteAccent)
            .foregroundStyle(Color.liteOnAccent)
            .controlSize(.large)
            .disabled(!isEnabled)
            .accessibilityLabel(Text(verbatim: option.buttonTitle))
            .accessibilityIdentifier("planPicker.choose.\(option.plan.rawValue)")
        }
        .padding(16)
        .background(Color.liteSurface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Color.liteBorder)
        }
    }
}
