//
//  AriaTrialNoticeViewModel.swift
//  AriaLite
//
//  Created by Giovanni Michele on 09/12/26.
//
//  L'avviso della prova sopra il composer della chat (contratto §7): i giorni rimasti, o la prova finita senza
//  blocco, con [Choose a plan] che apre il selettore dell'app (mai il link della web). L'app non ha una campanella:
//  questa è l'unica faccia di quelle righe.
//
//  La casella si legge solo quando può esserci una di quelle righe: per chi può scegliere il piano (vanno solo agli
//  Owner; un operatore avrebbe un 403), mai da bloccati, e solo se l'azienda è in prova o non ha ancora un piano
//  assegnato (un'azienda col suo piano non ha avvisi di prova: nessuna chiamata). Si legge all'apertura della chat e
//  quando cambia l'azienda o la prova, non su un timer; rientrando nella chat entro `AriaFreshness.sectionMaxAge`
//  non si richiede. La X segna letta quella riga sola e l'avviso sparisce subito.
//

import Foundation
import Observation

@MainActor
@Observable
final class AriaTrialNoticeViewModel {
    /// Cosa fa ripartire la lettura: un'altra azienda, un'altra prova, o chi può scegliere che cambia.
    struct LoadKey: Hashable {
        let companyId: String?
        let canChoosePlan: Bool
        let trialEndsOn: String?
        let daysLeft: Int?
    }

    let backend: AriaBackend
    private let fetch: @MainActor () async throws -> [AriaInboxNotification]
    private let markRead: @MainActor (String) async throws -> Void
    private(set) var rows: [AriaInboxNotification] = []
    /// Le righe chiuse in questa visita: non tornano nemmeno se POST …/read non è riuscito.
    private var closed: Set<String> = []
    /// Il foglio della scelta del piano (AriaPlanPickerView) è aperto.
    var isChoosingPlan = false
    @ObservationIgnored private var freshness = AriaFreshness()
    @ObservationIgnored private var loadedKey: LoadKey?

    /// `inbox` e `markRead`: da fuori solo nei test.
    init(backend: AriaBackend,
         inbox: (@MainActor () async throws -> [AriaInboxNotification])? = nil,
         markRead: (@MainActor (String) async throws -> Void)? = nil) {
        self.backend = backend
        let api = AriaNoticesAPI(api: backend.api)
        fetch = inbox ?? { try await api.inbox().notifications }
        self.markRead = markRead ?? { try await api.markRead($0) }
    }

    private var trial: AriaUsageTrial? { backend.usage.config?.trial }

    var loadKey: LoadKey {
        LoadKey(companyId: backend.activeCompanyId, canChoosePlan: readsInbox, trialEndsOn: trial?.endsOn,
                daysLeft: trial?.daysLeft)
    }

    /// Chi riceve quelle righe e può leggerle (un Owner, con l'app aperta sull'azienda), quando possono esserci: in
    /// prova (i giorni rimasti) o senza un piano assegnato (la prova finita senza blocco). Finché la config non è
    /// letta non si sa: non si chiede.
    private var readsInbox: Bool {
        guard backend.isSignedIn, backend.canChoosePlan, !backend.isTrialLocked, let config = backend.usage.config else {
            return false
        }
        return config.isOnTrial || config.tierSource != Self.assignedPlan
    }

    /// `tier_source` di un'azienda col suo piano assegnato.
    private static let assignedPlan = "assignment"

    /// L'avviso pronto da disegnare, se c'è.
    var notice: AriaTrialNotice? {
        guard readsInbox, !rows.isEmpty else { return nil }
        let open = closed.isEmpty ? rows : rows.filter { !closed.contains($0.id) }
        return AriaTrialNotice.newest(in: open, trial: trial)
    }

    /// Legge la casella. Per chi non riceve quelle righe non chiede niente. Un errore non si mostra: l'avviso non è
    /// essenziale, e la prossima apertura riprova.
    func load() async {
        let key = loadKey
        guard key.canChoosePlan else {
            if !rows.isEmpty { rows = [] }
            loadedKey = nil
            return
        }
        guard key != loadedKey || freshness.isStale() else { return }
        // Un'altra azienda: le righe di quella di prima non restano a schermo mentre arrivano le nuove.
        if key.companyId != loadedKey?.companyId, !rows.isEmpty { rows = [] }
        guard let loaded = try? await fetch(), !Task.isCancelled, key == loadKey else { return }
        // Solo le righe che l'app sa mostrare: le altre non servono, e non ridisegnano niente quando cambiano.
        let trialRows = loaded.filter { $0.kind == AriaTrialNotice.daysLeftKind || $0.kind == AriaTrialNotice.endedKind }
        if trialRows != rows { rows = trialRows }
        loadedKey = key
        freshness.markLoaded()
    }

    func choosePlan() {
        guard backend.canChoosePlan else { return }
        isChoosingPlan = true
    }

    /// La X: l'avviso sparisce e la riga si segna letta sul server (solo lei).
    func close() async {
        guard let id = notice?.id else { return }
        closed.insert(id)
        try? await markRead(id)
    }
}
