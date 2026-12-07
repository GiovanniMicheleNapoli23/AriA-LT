//
//  AriaPlanPickerView.swift
//  AriaLite
//
//  Created by Giovanni Michele on 25/11/26.
//
//  Il selettore del piano (contratto §7), da presentare in un `.sheet`: si avvolge da solo in una NavigationStack
//  con "Cancel" e si chiude da solo a scelta andata. Si apre dal blocco, dall'avviso dei giorni rimasti e dallo
//  spazio pieno: `AriaPlanPickerView(backend: backend)`. Niente carta, niente addebiti. Logica in
//  AriaPlanPickerViewModel.
//

import SwiftUI

struct AriaPlanPickerView: View {
    @State private var model: AriaPlanPickerViewModel
    @Environment(\.dismiss) private var dismiss

    init(backend: AriaBackend) {
        _model = State(initialValue: AriaPlanPickerViewModel(backend: backend))
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    header
                    content
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 16)
                .ariaReadableWidth(560)
            }
            .scrollBounceBehavior(.basedOnSize)
            .background { LoginBackdrop() }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                        .disabled(model.isSaving)
                }
            }
            .navigationBarTitleDisplayMode(.inline)
        }
        .interactiveDismissDisabled(model.isSaving)
        .task { await model.loadPrices() }
        .onChange(of: model.isFinished) { _, finished in
            if finished { dismiss() }
        }
        .onDisappear { model.stop() }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Choose your plan")
                .font(.title.weight(.bold))
                .foregroundStyle(Color.liteText)
            Text(model.subtitle)
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
    }

    @ViewBuilder
    private var content: some View {
        if model.isOpening {
            HStack(spacing: 12) {
                ProgressView()
                Text("Opening AriA…")
                    .font(.headline)
                    .foregroundStyle(Color.liteText)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 32)
        } else if model.showsPlans {
            VStack(spacing: 14) {
                if let message = model.errorMessage {
                    Label(message, systemImage: "exclamationmark.circle.fill")
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(.red)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                ForEach(model.options) { option in
                    AriaPlanPickerCard(option: option, isSaving: model.isSaving(option.plan),
                                       isEnabled: !model.isSaving) { model.choose(option.plan) }
                }
            }
        } else {
            Text(model.ownerOnlyMessage)
                .font(.body.weight(.medium))
                .foregroundStyle(Color.liteText)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}
