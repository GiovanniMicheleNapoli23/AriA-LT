//
//  AriaPlanPickerViewModel.swift
//  AriaLite
//
//  Created by Giovanni Michele on 25/11/26.
//
//  La logica del selettore del piano (contratto "Trial settings on the phone apps", §4). I piani sono quelli del
//  listino pubblico (GET /v1/public/price-list → `tiers`): l'app non ne conosce nessuno e non ne offre mai uno che
//  non sia in quella lista. La scelta è POST /v1/companies/{id}/plan-choice:
//
//  • 200 → "Plan chosen. Thank you."; GET /v1/me si rilegge. Un'azienda bloccata si riapre quando `trialEnded` torna
//    `null`: lo vede la schermata del blocco, che rilegge già ogni 10 s (qui non c'è un secondo giro di letture).
//  • 402 `trial_ended` → l'azienda è bloccata e chi scrive non è un Owner: niente pulsanti.
//  • 403 → chi scrive non è un Owner: niente pulsanti (il corpo non ha un codice stabile, non si legge).
//  • 422 `plan_not_on_sale` → "That plan is not on sale any more. Pick another one.", e il listino si rilegge.
//  • 503 e ogni altro errore → "The plan could not be chosen. Try again.", coi pulsanti ancora lì.
//

import Foundation
import Observation

@MainActor
@Observable
final class AriaPlanPickerViewModel {
    enum Phase: Equatable {
        /// Il listino sta arrivando.
        case loading
        /// Il listino non si è letto: si può riprovare.
        case unavailable
        /// Nessun listino in vigore.
        case notPublished
        /// Il listino c'è, ma nessun piano è in vendita.
        case empty
        /// I piani, pronti.
        case choosing
        /// La scelta è partita, per il piano con questa chiave.
        case saving(String)
        /// Scelta salvata.
        case chosen
        /// Chi scrive non è un Owner: niente pulsanti.
        case notOwner
    }

    /// Cosa è andato storto con l'ultima scelta, sopra i piani.
    enum Notice: Equatable {
        case notOnSale, failed
    }

    let backend: AriaBackend
    private(set) var phase = Phase.loading
    private(set) var notice: Notice?
    private(set) var options: [AriaPlanOption] = []
    /// L'azienda era bloccata quando la scelta è andata: il selettore si chiude da solo quando si riapre.
    private(set) var closesWhenUnlocked = false
    @ObservationIgnored private var chooseTask: Task<Void, Never>?
    @ObservationIgnored private var isLoadingPlans = false

    init(backend: AriaBackend) {
        self.backend = backend
    }

    // MARK: Parole

    var subtitle: String { String(localized: "Pick the plan your company continues on.") }

    /// Il testo al posto dei piani quando non ci sono (o non servono più); `nil` mentre i piani sono a schermo.
    var statusMessage: String? {
        switch phase {
        case .loading: String(localized: "Loading the plans")
        case .unavailable: String(localized: "The plans could not be loaded.")
        case .notPublished: String(localized: "The plans are not available yet. Try again later.")
        case .empty: String(localized: "No plan is on sale right now. Try again later.")
        case .chosen: String(localized: "Plan chosen. Thank you.")
        case .notOwner: AriaTrialLockCopy.ask(ownerName: backend.planOwnerName)
        case .choosing, .saving: nil
        }
    }

    var noticeMessage: String? {
        switch notice {
        case .notOnSale: String(localized: "That plan is not on sale any more. Pick another one.")
        case .failed: String(localized: "The plan could not be chosen. Try again.")
        case nil: nil
        }
    }

    var showsPlans: Bool {
        switch phase {
        case .choosing, .saving: true
        default: false
        }
    }

    var isLoading: Bool { phase == .loading }
    /// "Try again" sotto il listino che non si è letto.
    var canRetryLoading: Bool { phase == .unavailable }
    var isChosen: Bool { phase == .chosen }

    /// La richiesta è in volo: i pulsanti non rispondono e il foglio non si chiude a gesto.
    var isSaving: Bool {
        if case .saving = phase { true } else { false }
    }

    func isSaving(_ option: AriaPlanOption) -> Bool { phase == .saving(option.key) }

    /// La scelta è andata e l'azienda, che era bloccata, si è riaperta: la vista si chiude.
    var isFinished: Bool { phase == .chosen && closesWhenUnlocked && !backend.isTrialLocked }

    /// Scelta andata su un'azienda bloccata: si aspetta che il server la riapra.
    var isOpening: Bool { phase == .chosen && closesWhenUnlocked && backend.isTrialLocked }

    // MARK: Listino

    /// All'apertura, e da "Try again". Una lettura alla volta.
    func loadPlans() async {
        guard !isLoadingPlans, !isSaving, phase != .chosen, phase != .notOwner else { return }
        isLoadingPlans = true
        defer { isLoadingPlans = false }
        if options.isEmpty { phase = .loading }
        guard let list = try? await AriaSignUpAPI(api: backend.api).priceList() else {
            // Un listino già a schermo resta: si può ancora scegliere, il server dirà se un piano non c'è più.
            if options.isEmpty { phase = .unavailable }
            return
        }
        // Mentre il listino arrivava la scelta è partita (o finita): non la si copre.
        guard !isSaving, phase != .chosen, phase != .notOwner else { return }
        guard list.published else {
            options = []
            phase = .notPublished
            return
        }
        let fresh = AriaPlanOption.make(list: list)
        if fresh != options { options = fresh }
        phase = fresh.isEmpty ? .empty : .choosing
    }

    // MARK: Scelta

    /// Parte la scelta; la vista la annulla chiudendosi (`stop`).
    func choose(_ option: AriaPlanOption) {
        guard phase == .choosing else { return }
        chooseTask = Task { await submit(option.key) }
    }

    func stop() {
        chooseTask?.cancel()
        chooseTask = nil
    }

    func submit(_ key: String) async {
        // Mai un piano che non è nel listino letto.
        guard phase == .choosing, options.contains(where: { $0.key == key }) else { return }
        guard let companyId = backend.activeCompanyId else {
            notice = .failed
            return
        }
        notice = nil
        phase = .saving(key)
        let wasLocked = backend.isTrialLocked
        do {
            try await AriaPlanChoiceAPI(api: backend.api).choose(key, companyId: companyId)
        } catch {
            await refused(error)
            return
        }
        closesWhenUnlocked = wasLocked
        phase = .chosen
        // Fuori dall'annullamento: se la vista sparisce perché l'app si è riaperta, la rilettura deve finire.
        await Task { await backend.planChosen() }.value
    }

    private func refused(_ error: any Error) async {
        switch error as? AriaError {
        case .trialEnded(let lock)?:
            // Il blocco c'è e chi scrive non è un Owner: la schermata del blocco passa alle parole degli altri.
            backend.noteTrialEnded(lock)
            phase = .notOwner
        case .permissionDenied?, .notOnPhone?, .http(status: 403, _)?:
            phase = .notOwner
        case .planNotOnSale?:
            notice = .notOnSale
            phase = .choosing
            await loadPlans()
        default:
            notice = .failed
            phase = .choosing
        }
    }
}
