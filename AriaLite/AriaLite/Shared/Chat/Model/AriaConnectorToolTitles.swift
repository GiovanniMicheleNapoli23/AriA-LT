//
//  AriaConnectorToolTitles.swift
//  AriaLite
//
//  Created by Giovanni Michele on 11/12/26.
//
//  Il titolo di un tool di un connettore sulla card di approvazione e nella striscia dei tool, come `toolTitle`
//  della web (components/agent/tool-title.ts). I testi sono quelli della web (`agent.toolLabels` mcp_*, in inglese
//  e italiano), esportati in ConnectorToolTitles.json da scripts/export-marketplace-catalog.mjs: non si scrivono a mano.
//
//  Due forme. Un tool legato da solo arriva col suo nome (`mcp_excel_excel_add_worksheet`). Un connettore con troppi
//  tool arriva come `mcp_<provider>_list_actions` e `mcp_<provider>_run_action`, con il tool del server in
//  `args.action`: si ricostruisce il nome legato e si cerca quello. I nomi oltre 64 caratteri il backend li taglia
//  con un digest, e i titoli stanno sotto il nome tagliato.
//

import Foundation

nonisolated struct AriaConnectorToolTitles: Sendable {
    /// Il nome della card e i prefissi (minuscoli, solo lettere e cifre) che i tool del suo server ripetono.
    nonisolated struct Connector: Decodable, Sendable {
        let name: String
        let prefixes: [String]
    }

    let titles: [String: String]
    /// "{connector}: {action}"; nil senza il file.
    let actionFormat: String?
    /// "{connector}: list what it can do"; nil senza il file.
    let listActionsFormat: String?
    let cutNames: [String: String]
    let acronyms: [String: String]
    /// Per provider scritto come nei nomi dei tool (`google_docs`).
    let connectors: [String: Connector]

    /// Letto una volta, alla prima card che lo chiede.
    static let shared = load()

    private static let prefix = "mcp_"
    private static let runAction = "_run_action"
    private static let listActions = "_list_actions"

    static func load(bundle: Bundle = .main, language: String? = nil) -> AriaConnectorToolTitles {
        // L'app ha solo en e it: la lingua scelta da iOS fra quelle del bundle, come il catalogo del Marketplace.
        let language = (language ?? bundle.preferredLocalizations.first ?? "en").hasPrefix("it") ? "it" : "en"
        guard let url = bundle.url(forResource: "ConnectorToolTitles", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let file = try? JSONDecoder().decode(File.self, from: data) else {
            return AriaConnectorToolTitles(titles: [:], actionFormat: nil, listActionsFormat: nil,
                                           cutNames: [:], acronyms: [:], connectors: [:])
        }
        let collapsed = file.collapsed[language] ?? file.collapsed["en"]
        return AriaConnectorToolTitles(
            titles: file.titles[language] ?? file.titles["en"] ?? [:],
            actionFormat: collapsed?.action,
            listActionsFormat: collapsed?.listActions,
            cutNames: file.cutNames, acronyms: file.acronyms, connectors: file.connectors)
    }

    /// Il titolo della web, o nil quando il tool non è di un connettore (resta il titolo dell'app).
    func title(name: String, args: [String: AriaJSON]?) -> String? {
        if let own = titles[name] { return own }
        if let provider = Self.provider(of: name, ending: Self.listActions) {
            return listActionsFormat?.replacingOccurrences(of: "{connector}", with: connectorName(provider))
        }
        guard let provider = Self.provider(of: name, ending: Self.runAction),
              let action = args?["action"]?.nonEmptyString else { return nil }
        let bound = Self.prefix + provider + "_" + Self.slug(action)
        if let label = titles[cutNames[bound] ?? bound] { return label }
        // Un'azione senza titolo (una lettura, un server dell'azienda): il connettore e l'azione a parole.
        return actionFormat?
            .replacingOccurrences(of: "{connector}", with: connectorName(provider))
            .replacingOccurrences(of: "{action}", with: words(action, prefixes: connectors[provider]?.prefixes ?? [provider.filter { $0.isLetter || $0.isNumber }]))
    }

    // MARK: Nomi

    /// `mcp_excel_run_action` con "_run_action" → "excel"; nil se il nome non è di quella forma.
    private static func provider(of name: String, ending: String) -> String? {
        guard name.hasPrefix(prefix), name.hasSuffix(ending), name.count > prefix.count + ending.count else { return nil }
        return String(name.dropFirst(prefix.count).dropLast(ending.count))
    }

    /// Come il backend scrive un nome nel tool legato: minuscolo, ogni sequenza fuori da a-z, 0-9 e _ diventa "_".
    static func slug(_ text: String) -> String {
        var result = ""
        var inRun = false
        for character in text.lowercased() {
            if character.isASCII, character.isLetter || character.isNumber || character == "_" {
                result.append(character)
                inRun = false
            } else if !inRun {
                result.append("_")
                inRun = true
            }
        }
        return result
    }

    private func connectorName(_ provider: String) -> String {
        connectors[provider]?.name ?? words(provider, prefixes: [])
    }

    /// `EXCEL_GET_RANGE` → "Get range": senza il nome del connettore davanti, con le sigle maiuscole (`toolLabel`).
    private func words(_ name: String, prefixes: [String]) -> String {
        var list: [String] = []
        var current = ""
        var previous: Character?
        for character in name {
            if character == "_" || character == "." || character == "-" || character == "/" || character.isWhitespace {
                if !current.isEmpty { list.append(current) }
                current = ""
            } else {
                // "camelCase" → "camel Case".
                if character.isUppercase, let previous, previous.isLowercase || previous.isNumber, !current.isEmpty {
                    list.append(current)
                    current = ""
                }
                current.append(character)
            }
            previous = character
        }
        if !current.isEmpty { list.append(current) }
        list = list.map { $0.lowercased() }
        let known = Set(prefixes)
        if let lead = [2, 1].first(where: { list.count > $0 && known.contains(list.prefix($0).joined()) }) {
            list.removeFirst(lead)
        }
        guard !list.isEmpty else { return name }
        let text = list.map { acronyms[$0] ?? $0 }.joined(separator: " ")
        return text.prefix(1).uppercased() + text.dropFirst()
    }

    // MARK: File

    private nonisolated struct File: Decodable {
        let titles: [String: [String: String]]
        let collapsed: [String: Collapsed]
        let cutNames: [String: String]
        let acronyms: [String: String]
        let connectors: [String: Connector]
    }

    private nonisolated struct Collapsed: Decodable {
        let action: String?
        let listActions: String?
    }
}
