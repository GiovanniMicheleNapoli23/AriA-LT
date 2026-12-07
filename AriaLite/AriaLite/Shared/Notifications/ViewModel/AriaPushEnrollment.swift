//
//  AriaPushEnrollment.swift
//  AriaLite
//
//  Created by Giovanni Michele on 07/12/26.
//
//  Il telefono registrato per le push di chi è dentro (guida "enrolling a mobile device").
//
//  • PUT /v1/me/push-devices dopo l'accesso, a ogni avvio e quando APNs cambia il token. Lo stesso token non si
//    rimanda due volte nella stessa esecuzione; una registrazione fallita si riprova al prossimo ritorno in primo
//    piano o al prossimo avvio. Non blocca mai l'accesso né il resto dell'app.
//  • L'`id` della risposta resta sul telefono: all'uscita (anche in un avvio successivo) va a DELETE, prima del
//    sign-out, finché il JWT vale. L'uscita non aspetta la rete più di qualche secondo: se il DELETE non parte,
//    il backend toglie il dispositivo da sé quando vede la sessione finita.
//  • Permesso negato o tolto da Impostazioni: non si registra, e un dispositivo registrato si toglie.
//  • La lingua delle push è `preferredLocale` (PATCH /v1/me): si manda all'accesso e quando il telefono cambia lingua.
//

import Foundation
import OSLog

@MainActor
final class AriaPushEnrollment {
    static let deviceIdKey = "aria.push.device_id"
    static let localeKey = "aria.push.locale"

    private let backend: AriaBackend
    private let defaults: UserDefaults
    /// Quanto l'uscita aspetta il DELETE.
    private let removalTimeout: Duration

    /// Il token registrato in questa esecuzione, e quello di una chiamata in volo.
    private var registeredToken: String?
    private var sendingToken: String?

    #if DEBUG
    private let log = Logger(subsystem: "com.giovanniMichele.AriaLite", category: "push")
    #endif

    init(backend: AriaBackend, defaults: UserDefaults = .standard, removalTimeout: Duration = .seconds(3)) {
        self.backend = backend
        self.defaults = defaults
        self.removalTimeout = removalTimeout
    }

    /// L'`id` del dispositivo sul backend; `nil` se questo telefono non è registrato.
    var deviceId: String? { defaults.string(forKey: Self.deviceIdKey) }

    // MARK: Registrazione

    /// `token`: il token APNs in esadecimale, `nil` finché APNs non l'ha dato.
    func register(token: String?) async {
        guard let token, backend.isSignedIn, token != registeredToken, token != sendingToken else { return }
        sendingToken = token
        defer { if sendingToken == token { sendingToken = nil } }
        do {
            let device = try await AriaPushAPI(api: backend.api).register(.thisPhone(token: token))
            // Uscita arrivata a chiamata in volo: l'id non resta a chi entra dopo (il backend lo toglie con la sessione).
            guard backend.isSignedIn else { return }
            defaults.set(device.id, forKey: Self.deviceIdKey)
            registeredToken = token
            trace("registrato")
        } catch {
            // 422 è un errore dell'app, 403 `client_unmarked` un accesso vecchio, 5xx o niente rete si riprova dopo.
            trace("registrazione non riuscita: \(error.localizedDescription)")
        }
    }

    /// Toglie il dispositivo dal backend. Sul telefono l'`id` sparisce subito, comunque vada la chiamata.
    func unregister() async {
        registeredToken = nil
        guard let id = deviceId else { return }
        defaults.removeObject(forKey: Self.deviceIdKey)
        // Sessione già finita: la chiamata non partirebbe, e il backend ha già tolto il dispositivo.
        guard backend.isSignedIn else { return }
        let api = AriaPushAPI(api: backend.api)
        await Self.bounded(removalTimeout) { try? await api.remove(id: id) }
        trace("tolto")
    }

    /// Uscita dall'account: via il dispositivo, e la lingua si rimanda al prossimo accesso.
    func signOut() async {
        defaults.removeObject(forKey: Self.localeKey)
        await unregister()
    }

    // MARK: Lingua

    func syncLocale() async {
        let locale = AriaSignUpLocale.current
        guard backend.isSignedIn, defaults.string(forKey: Self.localeKey) != locale else { return }
        do {
            try await AriaPushAPI(api: backend.api).setPreferredLocale(locale)
            guard backend.isSignedIn else { return }
            defaults.set(locale, forKey: Self.localeKey)
        } catch {
            trace("lingua non salvata: \(error.localizedDescription)")
        }
    }

    // MARK: Utilità

    /// `operation` al massimo per `timeout`: poi si va avanti e la chiamata si annulla.
    private nonisolated static func bounded(_ timeout: Duration, _ operation: @escaping @Sendable () async -> Void) async {
        await withTaskGroup(of: Void.self) { group in
            group.addTask { await operation() }
            group.addTask { try? await Task.sleep(for: timeout) }
            await group.next()
            group.cancelAll()
        }
    }

    /// Mai il token: né qui né nei log di crash.
    private func trace(_ message: String) {
        #if DEBUG
        log.notice("\(message, privacy: .public)")
        #endif
    }
}
