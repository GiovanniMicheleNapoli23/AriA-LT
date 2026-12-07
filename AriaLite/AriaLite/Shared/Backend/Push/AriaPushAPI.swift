//
//  AriaPushAPI.swift
//  AriaLite
//
//  Created by Giovanni Michele on 07/12/26.
//
//  Le rotte delle push (guida "enrolling a mobile device"): il telefono si registra e si toglie, la lingua delle
//  notifiche, e la notifica toccata che si segna letta. Il dispositivo è della persona, non di un'azienda: le sue
//  rotte partono senza Company-Id. Corpi e risposte in camelCase.
//

import Foundation
import UIKit

/// Body di PUT /v1/me/push-devices per APNs diretto. Nessun'altra chiave è accettata (422): `client` e la sessione
/// li legge il backend dal JWT. `label` va a ogni chiamata, perché la chiamata sostituisce il dispositivo salvato.
nonisolated struct AriaPushDeviceRegistration: Encodable, Sendable, Equatable {
    /// Il token APNs in esadecimale minuscolo.
    let token: String
    var provider = "apns"
    var platform = "ios"
    let apnsEnvironment: String
    let bundleId: String
    let label: String

    /// Dalla configurazione della build: una Debug registrata come `production` Apple la rifiuta all'invio, e
    /// all'app non lo dice nessuno.
    static var buildEnvironment: String {
        #if DEBUG
        "sandbox"
        #else
        "production"
        #endif
    }

    @MainActor
    static func thisPhone(token: String) -> AriaPushDeviceRegistration {
        AriaPushDeviceRegistration(token: token, apnsEnvironment: buildEnvironment,
                                   bundleId: Bundle.main.bundleIdentifier ?? "",
                                   label: String(UIDevice.current.name.prefix(200)))
    }
}

/// La risposta di PUT /v1/me/push-devices: serve solo `id`, che all'uscita si cancella.
nonisolated struct AriaPushDevice: Decodable, Sendable, Equatable {
    let id: String
}

nonisolated struct AriaPushAPI: Sendable {
    let api: AriaAPIClient

    private static let devices = "v1/me/push-devices"

    /// PUT /v1/me/push-devices: idempotente, registrare di nuovo è il rinnovo (e fa ripartire i 120 giorni).
    func register(_ device: AriaPushDeviceRegistration) async throws -> AriaPushDevice {
        var endpoint: AriaEndpoint<AriaPushDevice> = .put(Self.devices, body: device)
        endpoint.companyScoped = false
        return try await api.call(endpoint)
    }

    /// DELETE /v1/me/push-devices/{id}: risponde 204 sempre, anche per un id che non c'è più.
    func remove(id: String) async throws {
        try AriaAPIClient.checkPath(id)
        var endpoint: AriaEndpoint<AriaNoContent> = .delete("\(Self.devices)/\(id)")
        endpoint.companyScoped = false
        let _: AriaNoContent = try await api.call(endpoint)
    }

    /// PATCH /v1/me con la sola lingua: le push sono scritte in inglese o in italiano da `preferredLocale`.
    func setPreferredLocale(_ locale: String) async throws {
        var endpoint: AriaEndpoint<AriaNoContent> = .patch("v1/me", body: ["preferredLocale": locale])
        endpoint.companyScoped = false
        let _: AriaNoContent = try await api.call(endpoint)
    }

    /// POST /v1/notifications/{id}/read con il Company-Id della notifica, che può non essere l'azienda attiva.
    func markRead(notificationId: String, companyId: String) async throws {
        try AriaAPIClient.checkPath(notificationId)
        var endpoint: AriaEndpoint<AriaNoContent> = .post("v1/notifications/\(notificationId)/read")
        if !companyId.isEmpty { endpoint.headers["Company-Id"] = companyId }
        let _: AriaNoContent = try await api.call(endpoint)
    }
}
