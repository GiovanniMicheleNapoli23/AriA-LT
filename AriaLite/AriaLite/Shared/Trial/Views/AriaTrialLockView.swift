//
//  AriaTrialLockView.swift
//  AriaLite
//
//  Created by Giovanni Michele on 07/12/26.
//
//  La schermata al posto dell'app quando la prova dell'azienda è finita e l'azienda è bloccata (contratto "Trial
//  settings on the phone apps", §3). L'Owner (`canChoosePlan`) apre il selettore del piano; chiunque altro legge a
//  chi chiederlo. Tutti possono passare a un'altra loro azienda e uscire. Tono calmo: niente rosso, la fine della
//  prova non è un errore. Ogni decisione è in AriaTrialLockViewModel, che rilegge GET /v1/me ogni 10 s finché la
//  schermata è visibile.
//

import SwiftUI

struct AriaTrialLockView: View {
    @State private var model: AriaTrialLockViewModel
    @Environment(\.scenePhase) private var scenePhase

    init(app: AppViewModel) {
        _model = State(initialValue: AriaTrialLockViewModel(backend: app.backend, signOut: { [weak app] in app?.logout() }))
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
        // Solo in primo piano: in background la rilettura si ferma, e riparte (subito) al ritorno.
        .task(id: scenePhase == .active) {
            guard scenePhase == .active else { return }
            await model.watch()
        }
        .sheet(isPresented: $model.showsPlanPicker) {
            AriaPlanPickerView(backend: model.backend)
        }
    }

    private var message: some View {
        let copy = model.copy
        return VStack(spacing: 12) {
            Image(systemName: "hourglass")
                .font(.largeTitle)
                .foregroundStyle(Color.liteAccent)
                .accessibilityHidden(true)
            Text(verbatim: copy.title)
                .font(.title2.weight(.semibold))
                .foregroundStyle(Color.liteText)
            if let company = copy.company {
                Text(verbatim: company)
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(Color.liteText.opacity(0.6))
            }
            VStack(spacing: 6) {
                if let endedOn = copy.endedOn {
                    Text(verbatim: endedOn)
                }
                Text(verbatim: copy.body)
            }
            .font(.body)
            .foregroundStyle(.secondary)
            if let ask = copy.ask {
                Text(verbatim: ask)
                    .font(.body.weight(.medium))
                    .foregroundStyle(Color.liteText)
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
                    .accessibilityIdentifier("trialLock.choosePlan")
                signOutLink
            } else {
                LoginPrimaryButton(title: "Sign out", isEnabled: true, isBusy: false) { model.logout() }
                    .accessibilityIdentifier("trialLock.signOut")
            }
            if model.showsCompanySwitch {
                AriaTrialLockCompanyMenu(companies: model.otherCompanies) { id in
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
