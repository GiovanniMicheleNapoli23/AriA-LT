//
//  AriaDemoDaysLeftViewModel.swift
//  AriaLite
//
//  Created by Giovanni Michele on 25/11/26.
//
//  L'avviso dei giorni rimasti nella chat (contratto §9). La casella si legge solo mentre `freeTier` esiste ed è
//  `isActive`, all'apertura della chat e quando cambiano `endsOn` o `daysLeft`: mai su un timer. Si chiude con
//  POST /v1/notifications/{id}/read su quella riga sola (mai read-all) e sparisce subito.
//

import Foundation
import Observation

@MainActor
@Observable
final class AriaDemoDaysLeftViewModel {
    /// L'avviso pronto da disegnare.
    struct Banner: Equatable {
        let id: String
        let text: String
    }

    /// Cosa fa ripartire la lettura: la demo cambia giorno (o fase) e la casella si rilegge.
    struct LoadKey: Hashable {
        let endsOn: String?
        let daysLeft: Int?
        let isActive: Bool
    }

    private let backend: AriaBackend
    private let fetch: @MainActor () async throws -> [AriaInboxNotification]
    private let markRead: @MainActor (String) async throws -> Void
    private(set) var rows: [AriaInboxNotification] = []
    /// Le righe chiuse in questa visita: non tornano nemmeno se POST …/read non è riuscito.
    private var closed: Set<String> = []

    /// `inbox` e `markRead`: da fuori solo nei test.
    init(backend: AriaBackend,
         inbox: (@MainActor () async throws -> [AriaInboxNotification])? = nil,
         markRead: (@MainActor (String) async throws -> Void)? = nil) {
        self.backend = backend
        let api = AriaFreeTierAPI(api: backend.api)
        fetch = inbox ?? { try await api.inbox().notifications }
        self.markRead = markRead ?? { try await api.markRead($0) }
    }

    var loadKey: LoadKey {
        let tier = backend.freeTier
        return LoadKey(endsOn: tier?.endsOn, daysLeft: tier?.daysLeft, isActive: tier?.isActive == true)
    }

    var banner: Banner? {
        guard let row = AriaDemoDaysLeft.candidate(in: rows, freeTier: backend.freeTier), !closed.contains(row.id),
              let text = AriaDemoDaysLeft.text(daysLeft: backend.freeTier?.daysLeft) else { return nil }
        return Banner(id: row.id, text: text)
    }

    var canChoosePlan: Bool { backend.canChoosePlan }

    /// Legge la casella. Fuori dalla demo in corso non chiede niente. Un errore non si mostra: l'avviso non è essenziale.
    func load() async {
        guard backend.freeTier?.isActive == true else {
            rows = []
            return
        }
        guard let loaded = try? await fetch(), !Task.isCancelled else { return }
        rows = loaded
    }

    /// La X: l'avviso sparisce e la riga si segna letta sul server (solo lei).
    func close() async {
        guard let id = banner?.id else { return }
        closed.insert(id)
        try? await markRead(id)
    }
}
