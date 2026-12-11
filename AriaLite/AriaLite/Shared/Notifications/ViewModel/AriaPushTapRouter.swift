//
//  AriaPushTapRouter.swift
//  AriaLite
//
//  Created by Giovanni Michele on 07/12/26.
//
//  Il tocco su una push (guida "enrolling a mobile device", §9): si passa all'azienda della notifica se non è
//  quella attiva, la notifica si segna letta e si decide quale sezione aprire. La shell fa solo il cambio di
//  sezione con la destinazione che torna da qui.
//
//  • Un'azienda che l'app non può aprire (accesso tolto): si segna letta e non si apre niente.
//  • Una sezione che il ruolo non concede: l'app resta dov'è.
//  • L'ordine di lavoro si apre per id, in Task per l'operatore e in Work Orders per chi vede quelli dell'azienda.
//  • Segnare letta è al meglio: se fallisce, la notifica resta da leggere nella campanella della web.
//

import Foundation
import Observation

@MainActor
final class AriaPushTapRouter {
    private let backend: AriaBackend
    /// Apre il lavoro nei Task dell'operatore.
    private let openTask: (String) -> Void
    /// Apre l'ordine nei Work Orders dell'azienda.
    private let openWorkOrder: (String) -> Void

    init(backend: AriaBackend, openTask: @escaping (String) -> Void, openWorkOrder: @escaping (String) -> Void) {
        self.backend = backend
        self.openTask = openTask
        self.openWorkOrder = openWorkOrder
    }

    /// La sezione da mostrare; `nil` se l'app resta dov'è.
    func open(_ tap: AriaPushPayload) async -> AriaDestination? {
        // App aperta dal tocco: aziende e diritti si leggono prima di sapere dove andare. Se la shell li sta già
        // leggendo, `bootstrapIfNeeded` torna subito: si aspetta che quella lettura finisca.
        await backend.bootstrapIfNeeded()
        await loaded()
        guard backend.isSignedIn else { return nil }
        let wanted = tap.companyId.isEmpty ? backend.activeCompanyId : tap.companyId
        if wanted != backend.activeCompanyId {
            guard let wanted, backend.companies.contains(where: { $0.id == wanted }) else {
                markRead(tap)
                return nil
            }
            await backend.selectCompany(wanted)
        }
        markRead(tap)
        guard backend.isSignedIn, backend.activeCompanyId == wanted else { return nil }

        let operatorLayout = backend.usesOperatorLayout
        let target = AriaPushRoute.destination(for: tap.subjectType, operatorLayout: operatorLayout)
        let offered = AriaSidebarSections.destinations(operatorLayout: operatorLayout, rights: backend.rights,
                                                       usageVisible: backend.usageEntryVisible)
        guard target == .chat || offered.contains(target) else { return nil }
        if tap.isWorkOrder {
            if target == .tasks { openTask(tap.subjectId) } else { openWorkOrder(tap.subjectId) }
        }
        return target
    }

    /// Torna quando il backend non sta più leggendo aziende, siti e diritti.
    private func loaded() async {
        while backend.isLoading {
            await withCheckedContinuation { continuation in
                withObservationTracking { _ = backend.isLoading } onChange: { continuation.resume() }
            }
        }
    }

    /// Non si aspetta e non si riprova.
    private func markRead(_ tap: AriaPushPayload) {
        let api = AriaPushAPI(api: backend.api)
        Task { try? await api.markRead(notificationId: tap.notificationId, companyId: tap.companyId) }
    }
}
