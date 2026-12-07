//
//  AriaDemoPauseBannerViewModel.swift
//  AriaLite
//
//  Created by Giovanni Michele on 25/11/26.
//
//  L'avviso della pausa giornaliera nella chat (contratto §5): titolo e quando l'IA torna, da `AriaDemoPauseText`, e
//  [Choose a plan] se `canChoosePlan`. Niente polling: GET /v1/me si rilegge all'ora della ripresa, e di nuovo (sempre
//  più distanziato) solo se a quell'ora il server dice ancora "in pausa".
//

import Foundation
import Observation

@MainActor
@Observable
final class AriaDemoPauseBannerViewModel {
    private let backend: AriaBackend

    init(backend: AriaBackend) {
        self.backend = backend
    }

    var isVisible: Bool { backend.isDemoPaused }
    var text: AriaDemoPauseText { backend.demoPauseText() }
    var canChoosePlan: Bool { backend.canChoosePlan }

    /// Quando l'IA torna: quella di GET /v1/me se una lettura partita dopo il rifiuto l'ha detta (il backend allora
    /// scarta il rifiuto), altrimenti quella del rifiuto. `nil` per una pausa senza fine.
    var resumesAt: Date? { backend.dailyLimitRefusal?.resumesAt ?? backend.freeTier?.resumesAt }

    /// Dopo la ripresa, se il server dice ancora "in pausa" (orologi un po' sfasati, una lettura fallita), si riprova
    /// più distanziato: mai un polling a intervalli fissi mentre la pausa ha un'ora nel futuro.
    static let retries: [Duration] = [.seconds(1), .seconds(30), .seconds(60), .seconds(120), .seconds(300)]

    /// Aspetta l'ora della ripresa (più un margine) e rilegge GET /v1/me; finché la pausa resta con un'ora già passata
    /// riprova con i margini di `retries` (l'ultimo si ripete). Senza un'ora non c'è niente da aspettare. Si annulla da
    /// sola quando l'avviso sparisce o l'ora cambia (`.task(id:)`).
    func refreshWhenResumed(sleep: (Duration) async throws -> Void = { try await Task.sleep(for: $0) }) async {
        var attempt = 0
        while !Task.isCancelled, isVisible, let resumesAt {
            let margin = Self.retries[min(attempt, Self.retries.count - 1)]
            let wait = max(0, resumesAt.timeIntervalSinceNow)
            do { try await sleep(.seconds(wait) + margin) } catch { return }
            guard !Task.isCancelled else { return }
            await backend.refreshMembership()
            attempt += 1
        }
    }
}
