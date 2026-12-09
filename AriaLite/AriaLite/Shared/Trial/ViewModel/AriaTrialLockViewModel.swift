//
//  AriaTrialLockViewModel.swift
//  AriaLite
//
//  Created by Giovanni Michele on 07/12/26.
//
//  Tutta la logica della schermata di blocco di fine prova (contratto §3): quali parole, se c'è il selettore del
//  piano, il passaggio a un'altra azienda e l'uscita. Finché la schermata è visibile rilegge GET /v1/me ogni 10 s,
//  come la web (e subito, all'apertura): il blocco finisce da solo quando un Owner sceglie un piano o il team sposta
//  la fine della prova. L'azienda resta selezionata e non si esce mai da soli.
//

import Foundation
import Observation

@MainActor
@Observable
final class AriaTrialLockViewModel {
    let backend: AriaBackend
    @ObservationIgnored private let signOut: () -> Void
    @ObservationIgnored private let pollInterval: Duration

    /// Il selettore del piano è aperto (solo per chi può scegliere).
    var showsPlanPicker = false

    init(backend: AriaBackend, signOut: @escaping () -> Void, pollInterval: Duration = .seconds(10)) {
        self.backend = backend
        self.signOut = signOut
        self.pollInterval = pollInterval
    }

    // MARK: Parole

    var canChoosePlan: Bool { backend.canChoosePlan }

    var copy: AriaTrialLockCopy {
        AriaTrialLockCopy.make(lock: backend.trialLock ?? AriaTrialEnded(), companyName: activeCompanyName)
    }

    private var activeCompanyName: String? { backend.companies.first { $0.id == backend.activeCompanyId }?.name }

    // MARK: Aziende

    /// Le altre aziende della persona a cui l'app può passare: per chi ne ha due è l'unica via d'uscita dal blocco.
    var otherCompanies: [AriaCompany] {
        backend.companies.filter { $0.appAccess != false && $0.id != backend.activeCompanyId }
    }

    var showsCompanySwitch: Bool { !otherCompanies.isEmpty }

    func switchCompany(_ id: String) async {
        guard id != backend.activeCompanyId else { return }
        await backend.selectCompany(id)
    }

    // MARK: Azioni

    func choosePlan() {
        guard canChoosePlan else { return }
        showsPlanPicker = true
    }

    func logout() { signOut() }

    // MARK: Rilettura

    /// Ogni `pollInterval`, finché il task non è annullato (la schermata sparisce con lo sblocco, e il task si
    /// ferma quando l'app va in background). All'apertura non si rilegge se GET /v1/me è appena stato letto: il
    /// rifiuto che ha bloccato l'app l'ha già fatto rileggere, e una seconda lettura direbbe la stessa cosa.
    func watch() async {
        await backend.refreshMembershipIfStale(maxAge: .seconds(2))
        while !Task.isCancelled {
            do {
                try await Task.sleep(for: pollInterval)
            } catch {
                return
            }
            await backend.refreshMembership()
        }
    }
}
