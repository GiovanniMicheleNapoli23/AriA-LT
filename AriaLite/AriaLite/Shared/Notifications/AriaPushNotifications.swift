//
//  AriaPushNotifications.swift
//  AriaLite
//
//  Created by Giovanni Michele on 17/10/26.
//
//  Le notifiche push di Aria sul telefono (APNs diretto, senza Firebase): permesso, token, arrivo e tocco.
//  Ogni notifica che la persona vede nella campanella arriva anche come push; vale per l'operatore e per gli
//  account della piattaforma.
//
//  • Il permesso si chiede quando la persona è dentro; il telefono si registra ad APNs a ogni apertura e a ogni
//    ritorno in primo piano (APNs può cambiare il token). Il token va al backend con AriaPushEnrollment
//    (`onToken`, lo collega AppViewModel).
//  • Tocco sulla notifica → `pendingTap`, che la shell passa ad AriaPushTapRouter (azienda, sezione, letta).
//  • Notifica con l'app aperta → il banner di sistema, e se parla di lavori la lista dell'operatore si ricarica
//    (`lastWorkOrderArrival`).
//  • All'uscita le notifiche ricevute e il numero sull'icona si cancellano: chi entra dopo sullo stesso telefono
//    non vede i titoli dei lavori di chi è uscito.
//
//  Il payload è in AriaPushPayload: titolo e testo arrivano già scritti dal server, nella lingua di
//  `preferredLocale`; `thread-id` è la categoria e iOS raggruppa da solo.
//

import Foundation
import Observation
import OSLog
import UIKit
import UserNotifications

@Observable
final class AriaPushNotifications: NSObject {
    /// Unica: il delegate di UNUserNotificationCenter va messo all'avvio (AriaAppDelegate),
    /// prima che esista AppViewModel, o il tocco che apre l'app da chiusa va perso.
    static let shared = AriaPushNotifications()

    private(set) var authorization: UNAuthorizationStatus = .notDetermined
    /// La notifica toccata (anche quella che ha aperto l'app), in attesa che la shell la apra.
    private(set) var pendingTap: AriaPushPayload?
    /// Ultima notifica di lavori arrivata con l'app in primo piano: la lista dell'operatore si ricarica.
    private(set) var lastWorkOrderArrival: Date?

    /// Il device token APNs in esadecimale minuscolo. Non si scrive mai nei log.
    @ObservationIgnored private(set) var deviceToken: String?
    /// APNs ha dato un token (nuovo o lo stesso di prima): chi è dentro lo registra sul backend.
    @ObservationIgnored var onToken: (() -> Void)?

    #if DEBUG
    @ObservationIgnored private let log = Logger(subsystem: "com.giovanniMichele.AriaLite", category: "push")
    #endif

    private override init() {
        super.init()
    }

    // MARK: Permesso e registrazione

    /// Persona dentro, app in primo piano: chiede il permesso la prima volta, poi registra il telefono ad APNs.
    /// Risponde se le notifiche sono permesse. Senza permesso non si registra: se arriva più tardi da
    /// Impostazioni, al ritorno si riprova.
    @discardableResult
    func enable() async -> Bool {
        let center = UNUserNotificationCenter.current()
        var status = await center.notificationSettings().authorizationStatus
        if status == .notDetermined {
            _ = try? await center.requestAuthorization(options: [.alert, .sound, .badge])
            status = await center.notificationSettings().authorizationStatus
        }
        authorization = status
        trace("authorization=\(status.rawValue)")
        guard status == .authorized || status == .provisional || status == .ephemeral else { return false }
        UIApplication.shared.registerForRemoteNotifications()
        return true
    }

    /// Da AriaAppDelegate: APNs ha dato il token.
    func didRegister(_ token: Data) {
        deviceToken = Self.hex(token)
        trace("token \(deviceToken?.count ?? 0) caratteri")
        onToken?()
    }

    func didFailToRegister(_ error: any Error) {
        // Simulatore senza APNs, o capability Push Notifications mancante nel profilo.
        trace("registrazione fallita: \(error.localizedDescription)")
    }

    /// Uscita dall'account: le notifiche già ricevute portano i titoli dei lavori, non restano a chi entra dopo.
    func forgetDelivered() async {
        pendingTap = nil
        lastWorkOrderArrival = nil
        let center = UNUserNotificationCenter.current()
        center.removeAllDeliveredNotifications()
        try? await center.setBadgeCount(0)
    }

    /// App in primo piano: il numero sull'icona si azzera.
    func clearBadge() async {
        try? await UNUserNotificationCenter.current().setBadgeCount(0)
    }

    // MARK: Arrivo e tocco

    /// La notifica toccata, una volta sola: chi la prende la apre.
    func takeTap() -> AriaPushPayload? {
        defer { pendingTap = nil }
        return pendingTap
    }

    func received(_ payload: AriaPushPayload) {
        trace("arrivata \(payload.kind)")
        if payload.category == AriaPushPayload.workOrdersCategory { lastWorkOrderArrival = .now }
    }

    func opened(_ payload: AriaPushPayload) {
        trace("toccata \(payload.kind)")
        pendingTap = payload
    }

    // MARK: Utilità

    nonisolated static func hex(_ token: Data) -> String {
        token.map { String(format: "%02x", $0) }.joined()
    }

    private func trace(_ message: String) {
        #if DEBUG
        log.notice("\(message, privacy: .public)")
        #endif
    }
}

extension AriaPushNotifications: UNUserNotificationCenterDelegate {
    /// App aperta: la notifica si mostra lo stesso (di default iOS la nasconde). È l'unico avviso: l'app non ha
    /// una sua campanella che lo ripeta.
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                            willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        if let payload = AriaPushPayload(userInfo: notification.request.content.userInfo) {
            await received(payload)
        }
        return [.banner, .list, .sound]
    }

    /// Il tocco. Non la variante `async`: quella chiama il completion handler da un thread in background, e UIKit
    /// sul telefono vuole la risposta al tocco sul main thread (crash appena si tocca la notifica).
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                            didReceive response: UNNotificationResponse,
                                            withCompletionHandler completionHandler: @escaping () -> Void) {
        let payload = response.actionIdentifier == UNNotificationDefaultActionIdentifier
            ? AriaPushPayload(userInfo: response.notification.request.content.userInfo)
            : nil
        nonisolated(unsafe) let completion = completionHandler
        tapped(payload) { completion() }
    }

    /// Da qualunque thread: la notifica toccata passa alla shell e `completion` parte sul main thread, dopo.
    nonisolated func tapped(_ payload: AriaPushPayload?, completion: @escaping @Sendable () -> Void) {
        Task { @MainActor in
            if let payload { opened(payload) }
            completion()
        }
    }
}
