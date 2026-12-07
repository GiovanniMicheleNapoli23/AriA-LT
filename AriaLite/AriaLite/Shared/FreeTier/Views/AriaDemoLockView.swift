//
//  AriaDemoLockView.swift
//  AriaLite
//
//  Created by Giovanni Michele on 25/11/26.
//
//  La schermata al posto dell'app quando la demo gratuita è finita (contratto §4). L'Owner (`canChoosePlan`) apre il
//  selettore del piano; chiunque altro legge chi può scegliere ed esce. Con più aziende c'è il cambio azienda. Tono
//  calmo: niente rosso, la demo non è un errore. Ogni decisione è in AriaDemoLockViewModel, che rilegge GET /v1/me
//  ogni 30 s finché la schermata è visibile.
//

import SwiftUI

struct AriaDemoLockView: View {
    @State private var model: AriaDemoLockViewModel

    init(app: AppViewModel) {
        _model = State(initialValue: AriaDemoLockViewModel(backend: app.backend, signOut: { [weak app] in app?.logout() }))
    }

    var body: some View {
        GeometryReader { proxy in
            ScrollView {
                VStack(spacing: 28) {
                    Spacer(minLength: 24)
                    AriaWordmark(size: 32, stacked: true)
                    message
                    actions
                    Spacer(minLength: 24)
                }
                .padding(.horizontal, 28)
                .ariaReadableWidth(520)
                .frame(minHeight: proxy.size.height)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
        .background { LoginBackdrop() }
        .task { await model.watch() }
        .sheet(isPresented: $model.showsPlanPicker) {
            AriaPlanPickerView(backend: model.backend)
        }
    }

    private var message: some View {
        VStack(spacing: 12) {
            Image(systemName: "hourglass")
                .font(.largeTitle)
                .foregroundStyle(Color.liteAccent)
                .accessibilityHidden(true)
            Text(model.copy.title)
                .font(.title2.weight(.semibold))
                .foregroundStyle(Color.liteText)
            Text(model.copy.body)
                .font(.body)
                .foregroundStyle(.secondary)
            if model.showsCompanySwitch, let name = model.activeCompanyName {
                Text(verbatim: name)
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(Color.liteText.opacity(0.6))
                    .padding(.top, 4)
            }
        }
        .multilineTextAlignment(.center)
        .fixedSize(horizontal: false, vertical: true)
    }

    private var actions: some View {
        VStack(spacing: 12) {
            if model.canChoosePlan {
                LoginPrimaryButton(title: "Choose a plan", isEnabled: true, isBusy: false) { model.choosePlan() }
                    .accessibilityIdentifier("demoLock.choosePlan")
                signOutLink
            } else {
                LoginPrimaryButton(title: "Sign out", isEnabled: true, isBusy: false) { model.logout() }
                    .accessibilityIdentifier("demoLock.signOut")
            }
            if model.showsCompanySwitch {
                AriaDemoLockCompanyMenu(companies: model.switchableCompanies, activeId: model.activeCompanyId) { id in
                    Task { await model.switchCompany(id) }
                }
            }
        }
    }

    /// L'Owner ha il pulsante grande per scegliere; uscire resta possibile, ma discreto.
    private var signOutLink: some View {
        Button("Sign out") { model.logout() }
            .font(.subheadline.weight(.medium))
            .foregroundStyle(Color.liteAccent)
            .padding(.vertical, 8)
    }
}
