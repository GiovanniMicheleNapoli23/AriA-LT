//
//  AriaSidebarPan.swift
//  AriaLite
//
//  Created by Giovanni Michele on 23/11/26.
//
//  Il trascinamento che apre e chiude la sidebar, come pan di UIKit. Un `DragGesture` simultaneo lasciava vivo
//  anche il tocco sotto il dito: una riga della sezione (o della sidebar) larga quanto lo schermo scattava al
//  rilascio. Questo pan, quando parte, si prende il tocco (`cancelsTouchesInView`): i pulsanti sotto si annullano
//  e il contenuto resta com'è. Parte solo se il movimento è orizzontale, così scroll e tocchi non lo avviano.
//

import SwiftUI
import UIKit

struct AriaSidebarPan: UIGestureRecognizerRepresentable {
    /// Se un tocco che parte qui (coordinate della finestra) può diventare il trascinamento della sidebar.
    let accepts: (CGPoint) -> Bool
    /// A sidebar chiusa conta solo il trascinamento verso destra: uno verso sinistra resta dei contenuti.
    let isOpen: Bool
    /// Lo spostamento orizzontale da quando il trascinamento è partito.
    let onChange: (CGFloat) -> Void
    /// Dove il trascinamento atterrerebbe (spostamento più slancio); `nil` se è stato interrotto.
    let onEnd: (CGFloat?) -> Void

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }

    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let pan = UIPanGestureRecognizer()
        pan.maximumNumberOfTouches = 1
        pan.delegate = context.coordinator
        return pan
    }

    func updateUIGestureRecognizer(_ recognizer: UIPanGestureRecognizer, context: Context) {
        context.coordinator.accepts = accepts
        context.coordinator.isOpen = isOpen
    }

    func handleUIGestureRecognizerAction(_ recognizer: UIPanGestureRecognizer, context: Context) {
        let translation = recognizer.translation(in: nil).x
        switch recognizer.state {
        case .began, .changed:
            onChange(translation)
        case .ended:
            // Come `predictedEndTranslation`: uno scatto veloce apre o chiude anche se il dito si è mosso poco.
            onEnd(translation + recognizer.velocity(in: nil).x * 0.2)
        case .cancelled, .failed:
            onEnd(nil)
        default:
            break
        }
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var accepts: (CGPoint) -> Bool = { _ in false }
        var isOpen = false

        /// A sidebar chiusa il pan non segue i tocchi lontani dal bordo: scroll e tocchi lì non aspettano nulla.
        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            accepts(touch.location(in: nil))
        }

        /// Solo un movimento orizzontale (e, a sidebar chiusa, verso destra): uno verticale resta allo scroll.
        func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            guard let pan = gestureRecognizer as? UIPanGestureRecognizer else { return false }
            let velocity = pan.velocity(in: nil)
            guard abs(velocity.x) > abs(velocity.y) else { return false }
            return isOpen || velocity.x > 0
        }

        /// Lo scroll e gli swipe delle righe aspettano di sapere se il trascinamento è della sidebar: se lo è,
        /// la riga non si sposta e la lista non scorre.
        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                               shouldBeRequiredToFailBy otherGestureRecognizer: UIGestureRecognizer) -> Bool {
            otherGestureRecognizer is UIPanGestureRecognizer && !Self.isNavigationPop(otherGestureRecognizer)
        }

        /// In una pagina aperta dentro una NavigationStack lo swipe dal bordo torna indietro: la sidebar parte
        /// solo se quello non parte (alla radice non parte mai).
        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                               shouldRequireFailureOf otherGestureRecognizer: UIGestureRecognizer) -> Bool {
            Self.isNavigationPop(otherGestureRecognizer)
        }

        private static func isNavigationPop(_ recognizer: UIGestureRecognizer) -> Bool {
            var responder: UIResponder? = recognizer.view
            while let current = responder {
                if let navigation = current as? UINavigationController {
                    if navigation.interactivePopGestureRecognizer === recognizer { return true }
                    if #available(iOS 26, *) {
                        return navigation.interactiveContentPopGestureRecognizer === recognizer
                    }
                    return false
                }
                responder = current.next
            }
            return false
        }
    }
}
