//
//  AriaPlanPickerView.swift
//  AriaLite
//
//  Created by Giovanni Michele on 25/11/26.
//
//  Il selettore del piano (contratto "Trial settings on the phone apps", §4), da presentare in un `.sheet`: si
//  avvolge da solo in una NavigationStack e si chiude da solo quando un'azienda bloccata si riapre. Si apre dalla
//  schermata del blocco e da ogni [Choose a plan] dell'app: `AriaPlanPickerView(backend: backend)`. I piani sono
//  quelli del listino del server; niente carta, niente addebiti. Logica in AriaPlanPickerViewModel.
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
                if model.isChosen {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") { dismiss() }
                    }
                } else {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel") { dismiss() }
                            .disabled(model.isSaving)
                    }
                }
            }
            .navigationBarTitleDisplayMode(.inline)
        }
        .interactiveDismissDisabled(model.isSaving)
        .task { await model.loadPlans() }
        .onChange(of: model.isFinished) { _, finished in
            if finished { dismiss() }
        }
        .onDisappear { model.stop() }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Choose a plan")
                .font(.title.weight(.bold))
                .foregroundStyle(Color.liteText)
            Text(verbatim: model.subtitle)
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
    }

    @ViewBuilder
    private var content: some View {
        if let message = model.noticeMessage {
            Label(message, systemImage: "exclamationmark.circle.fill")
                .font(.footnote.weight(.medium))
                .foregroundStyle(.red)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityIdentifier("planPicker.notice")
        }
        if model.showsPlans {
            VStack(spacing: 14) {
                ForEach(model.options) { option in
                    AriaPlanPickerCard(option: option, isSaving: model.isSaving(option),
                                       isEnabled: !model.isSaving) { model.choose(option) }
                }
            }
        } else if let message = model.statusMessage {
            status(message)
        }
    }

    private func status(_ message: String) -> some View {
        VStack(spacing: 14) {
            if model.isLoading || model.isOpening {
                ProgressView()
            }
            Text(verbatim: message)
                .font(.body.weight(.medium))
                .foregroundStyle(Color.liteText)
                .multilineTextAlignment(.center)
            if model.canRetryLoading {
                Button("Try again") { Task { await model.loadPlans() } }
                    .buttonStyle(.bordered)
                    .tint(Color.liteAccent)
                    .accessibilityIdentifier("planPicker.retry")
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 32)
        .accessibilityIdentifier("planPicker.status")
    }
}
