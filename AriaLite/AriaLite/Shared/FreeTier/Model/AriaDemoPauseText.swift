//
//  AriaDemoPauseText.swift
//  AriaLite
//
//  Created by Giovanni Michele on 25/11/26.
//
//  Le parole della pausa giornaliera della demo (contratto §5, come daily-stop.ts della web): il titolo e quando
//  l'IA torna, scritto nel fuso della persona con oggi, domani o una data. L'ultimo giorno: se l'IA tornerebbe in
//  un giorno UTC dopo `endsOn`, non torna (la demo finisce prima, all'inizio UTC del giorno dopo `endsOn`): si dice
//  quando finisce la demo, all'ora della fine della finestra, non a `resumes_at`. Tutto qui è puro: `now`, fuso e
//  lingua si passano, così i test non dipendono dal telefono.
//

import Foundation

nonisolated struct AriaDemoPauseText: Sendable, Equatable {
    /// "You've used your free demo's AI credits for the last 24 hours."
    let headline: String
    /// Quando l'IA torna, o quando finisce la demo.
    let detail: String

    /// Titolo e dettaglio in una frase sola (errori in linea, messaggi della chat).
    var sentence: String { "\(headline) \(detail)" }

    /// `resumesAt`: quello del rifiuto; se manca vale `freeTier.resumesAt`. `freeTier` è l'ultimo GET /v1/me letto
    /// (può mancare: allora l'ultimo giorno non si riconosce e una pausa senza fine non si conferma).
    static func make(resumesAt: Date?, freeTier: AriaFreeTier?, now: Date = .now,
                     timeZone: TimeZone = .autoupdatingCurrent, locale: Locale = .autoupdatingCurrent) -> AriaDemoPauseText {
        let headline = String(localized: "You've used your free demo's AI credits for the last 24 hours.")
        let clock = Clock(now: now, timeZone: timeZone, locale: locale)
        guard let resumes = resumesAt ?? freeTier?.resumesAt else {
            // Senza un'ora: una pausa senza fine solo se GET /v1/me la conferma.
            let detail = freeTier?.pausedToday == true
                ? String(localized: "AI features stay paused until a plan is chosen.")
                : String(localized: "AI features come back when your credits refill.")
            return AriaDemoPauseText(headline: headline, detail: detail)
        }
        if let endsOn = freeTier?.endsOn, Self.utcDay(of: resumes) > endsOn {
            return AriaDemoPauseText(headline: headline, detail: endingDetail(windowEnd: freeTier?.windowEnd, clock: clock))
        }
        return AriaDemoPauseText(headline: headline, detail: resumingDetail(resumes, clock: clock))
    }

    /// "AI features come back at 09:12 today/tomorrow" o "on December 3 at 09:12".
    private static func resumingDetail(_ date: Date, clock: Clock) -> String {
        let time = clock.time(date)
        switch clock.day(of: date) {
        case .today: return String(localized: "AI features come back at \(time) today.")
        case .tomorrow: return String(localized: "AI features come back at \(time) tomorrow.")
        case .later: return String(localized: "AI features come back on \(clock.date(date)) at \(time).")
        }
    }

    /// "Your free demo ends at 01:00 tomorrow"; senza l'ora della fine, "at the end of its last day".
    private static func endingDetail(windowEnd: Date?, clock: Clock) -> String {
        guard let end = windowEnd else { return String(localized: "Your free demo ends at the end of its last day.") }
        let time = clock.time(end)
        switch clock.day(of: end) {
        case .today: return String(localized: "Your free demo ends at \(time) today.")
        case .tomorrow: return String(localized: "Your free demo ends at \(time) tomorrow.")
        case .later: return String(localized: "Your free demo ends on \(clock.date(end)) at \(time).")
        }
    }

    /// Il giorno UTC di un istante, come `YYYY-MM-DD`: si confronta come testo con `endsOn` (stessa forma).
    static func utcDay(of date: Date) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    /// Ora e giorno nel fuso della persona.
    private struct Clock {
        enum Day { case today, tomorrow, later }

        let now: Date
        let timeZone: TimeZone
        let locale: Locale

        private var calendar: Calendar {
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = timeZone
            calendar.locale = locale
            return calendar
        }

        func day(of date: Date) -> Day {
            let calendar = calendar
            if calendar.isDate(date, inSameDayAs: now) { return .today }
            if let tomorrow = calendar.date(byAdding: .day, value: 1, to: now),
               calendar.isDate(date, inSameDayAs: tomorrow) { return .tomorrow }
            return .later
        }

        /// "09:12" / "9:12 AM", come lo scrive il telefono.
        func time(_ date: Date) -> String {
            date.formatted(Date.FormatStyle(date: .omitted, time: .shortened, locale: locale, timeZone: timeZone))
        }

        /// "December 3" / "3 dicembre".
        func date(_ date: Date) -> String {
            date.formatted(Date.FormatStyle(locale: locale, timeZone: timeZone).month(.wide).day())
        }
    }
}
