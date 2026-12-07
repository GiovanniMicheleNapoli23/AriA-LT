//
//  AriaPlanPickerViewModel.swift
//  AriaLite
//
//  Created by Giovanni Michele on 25/11/26.
//
//  La logica del selettore del piano (contratto §7). POST /v1/companies/{id}/plan-choice con la scelta; poi:
//  200 → "Opening AriA…": si toglie il blocco (planChosen) e, se il server risponde ancora bloccato, si rilegge
//  GET /v1/me ogni 30 s finché non si sblocca; 402 `demo_ended` e 403 `plan_choice_owner_only` → chi scrive non è
//  l'Owner, niente pulsanti; 409 `not_on_free_tier` → non c'è niente da scegliere, si rilegge GET /v1/me e si
//  chiude; ogni altro errore → "We could not save your choice. Try again.", coi pulsanti ancora lì.
//

import Foundation
import Observation

@MainActor
@Observable
final class AriaPlanPickerViewModel {
    enum Phase: Equatable {
        /// I tre piani, pronti.
        case choosing
        /// La scelta è partita.
        case saving(AriaPaidPlan)
        /// Scelta salvata: si aspetta che il server apra l'app.
        case opening
        /// Chi scrive non è l'Owner: niente pulsanti.
        case ownerOnly
    }

    let backend: AriaBackend
    private(set) var phase = Phase.choosing
    /// "We could not save your choice. Try again." sotto i piani; `nil` se non c'è errore.
    private(set) var errorMessage: String?
    private(set) var options = AriaPlanOption.make(list: nil)
    /// Il selettore ha finito: la vista si chiude.
    private(set) var isFinished = false
    @ObservationIgnored private var refusedOwnerName: String?
    @ObservationIgnored private var priceListLoaded = false
    @ObservationIgnored private var chooseTask: Task<Void, Never>?
    @ObservationIgnored private let pollInterval: Duration

    init(backend: AriaBackend, pollInterval: Duration = .seconds(30)) {
        self.backend = backend
        self.pollInterval = pollInterval
    }

    // MARK: Parole

    var subtitle: String {
        String(localized: "Pick the plan you want to continue with. Your data is kept, our team is told and will set it up with you, and nothing is charged now.")
    }

    /// "Only Ada Rossi can choose a plan" (o senza nome).
    var ownerOnlyMessage: String {
        AriaFreeTierRefusal.ownerOnly(ownerName: refusedOwnerName ?? backend.demoOwnerName)
    }

    var showsPlans: Bool {
        switch phase {
        case .choosing, .saving: true
        case .opening, .ownerOnly: false
        }
    }

    var isOpening: Bool { phase == .opening }

    /// La richiesta è in volo: i pulsanti non rispondono e il foglio non si chiude a gesto.
    var isSaving: Bool {
        if case .saving = phase { true } else { false }
    }

    func isSaving(_ plan: AriaPaidPlan) -> Bool { phase == .saving(plan) }

    // MARK: Listino

    /// Una volta sola: senza listino (o con un errore) i piani restano senza prezzo.
    func loadPrices() async {
        guard !priceListLoaded else { return }
        priceListLoaded = true
        let list = try? await AriaSignUpAPI(api: backend.api).priceList()
        options = AriaPlanOption.make(list: list?.published == true ? list : nil)
    }

    // MARK: Scelta

    /// Parte la scelta; la vista la annulla chiudendosi (`stop`).
    func choose(_ plan: AriaPaidPlan) {
        guard phase == .choosing else { return }
        chooseTask = Task { await submit(plan) }
    }

    func stop() {
        chooseTask?.cancel()
        chooseTask = nil
    }

    func submit(_ plan: AriaPaidPlan) async {
        guard phase == .choosing else { return }
        guard let companyId = backend.activeCompanyId else {
            errorMessage = Self.failedText
            return
        }
        errorMessage = nil
        phase = .saving(plan)
        do {
            _ = try await AriaFreeTierAPI(api: backend.api).choosePlan(plan, companyId: companyId)
        } catch {
            await refused(error)
            return
        }
        await open()
    }

    /// 200: l'azienda è sbloccata subito; se GET /v1/me dice ancora bloccato (un altro processo del server non lo
    /// sa), si rilegge ogni 30 s finché non cambia.
    private func open() async {
        phase = .opening
        // Fuori dall'annullamento: se la vista sparisce perché l'app si è sbloccata, il ricaricamento deve finire.
        await Task { await backend.planChosen() }.value
        while backend.isDemoLocked {
            do {
                try await Task.sleep(for: pollInterval)
            } catch {
                return
            }
            await backend.refreshMembership()
        }
        isFinished = true
    }

    private func refused(_ error: any Error) async {
        guard case .freeTier(let refusal)? = error as? AriaError else {
            phase = .choosing
            errorMessage = Self.failedText
            return
        }
        switch refusal.code {
        case .demoEnded:
            // Il blocco c'è e chi scrive non è l'Owner: la schermata del blocco passa alle parole degli altri.
            backend.noteFreeTier(refusal)
            refusedOwnerName = refusal.ownerName
            phase = .ownerOnly
        case .planChoiceOwnerOnly:
            refusedOwnerName = refusal.ownerName
            phase = .ownerOnly
        case .notOnFreeTier:
            await backend.refreshMembership()
            isFinished = true
        case .dailyLimit, .storageFull, .planChoiceRequired:
            phase = .choosing
            errorMessage = Self.failedText
        }
    }

    static var failedText: String { String(localized: "We could not save your choice. Try again.") }
}
