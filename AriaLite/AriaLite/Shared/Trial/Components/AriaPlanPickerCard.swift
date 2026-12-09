//
//  AriaPlanPickerCard.swift
//  AriaLite
//
//  Created by Giovanni Michele on 25/11/26.
//
//  Una scheda del selettore del piano: il nome, il prezzo di listino con la sua base (o "Price on request") e il
//  pulsante "Choose {plan}". Tutto arriva già scritto in AriaPlanOption.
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
                Text(verbatim: option.price)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Button(action: choose) {
                ZStack {
                    if isSaving {
                        HStack(spacing: 8) {
                            ProgressView().tint(Color.liteOnAccent)
                            Text("Choosing…")
                        }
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
            .accessibilityIdentifier("planPicker.choose.\(option.key)")
        }
        .padding(16)
        .background(Color.liteSurface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Color.liteBorder)
        }
    }
}
