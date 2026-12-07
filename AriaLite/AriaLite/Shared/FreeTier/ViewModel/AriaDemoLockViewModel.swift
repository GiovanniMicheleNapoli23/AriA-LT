//
//  AriaDemoLockViewModel.swift
//  AriaLite
//
//  Created by Giovanni Michele on 25/11/26.
//
//  Tutta la logica della schermata di blocco (demo gratuita finita): quali parole, se c'è il selettore del piano,
//  il cambio azienda e l'uscita. Finché la schermata è visibile rilegge GET /v1/me ogni 30 s (e subito, all'apertura):
//  è l'unico polling dell'app, perché il blocco finisce da solo quando l'Owner sceglie un piano o il team riapre la
//  demo. L'azienda resta selezionata e non si esce mai da soli.
//

import Foundation
import Observation

@MainActor
@Observable
final class AriaDemoLockViewModel {
    let backend: AriaBackend
    @ObservationIgnored private let signOut: () -> Void
    @ObservationIgnored private let pollInterval: Duration

    /// Il selettore del piano è aperto (solo per chi può scegliere).
    var showsPlanPicker = false

    init(backend: AriaBackend, signOut: @escaping () -> Void, pollInterval: Duration = .seconds(30)) {
        self.backend = backend
        self.signOut = signOut
        self.pollInterval = pollInterval
    }

    // MARK: Parole

    var canChoosePlan: Bool { backend.canChoosePlan }

    var copy: AriaDemoLockCopy {
        AriaDemoLockCopy.make(canChoosePlan: backend.canChoosePlan, ownerName: backend.demoOwnerName)
    }

    // MARK: Aziende

    /// Le aziende tra cui si può passare: quelle a cui la persona ha ancora accesso dall'app.
    var switchableCompanies: [AriaCompany] { backend.companies.filter { $0.appAccess != false } }

    /// Il menu "Switch company" c'è solo con più di un'azienda.
    var showsCompanySwitch: Bool { switchableCompanies.count > 1 }

    var activeCompanyId: String? { backend.activeCompanyId }

    var activeCompanyName: String? { backend.companies.first { $0.id == backend.activeCompanyId }?.name }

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

    /// Subito e poi ogni `pollInterval`, finché il task non è annullato (la schermata sparisce con lo sblocco).
    func watch() async {
        while !Task.isCancelled {
            await backend.refreshMembership()
            do {
                try await Task.sleep(for: pollInterval)
            } catch {
                return
            }
        }
    }
}
