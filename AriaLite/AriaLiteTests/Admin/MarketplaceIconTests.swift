//
//  MarketplaceIconTests.swift
//  AriaLiteTests
//
//  Created by Giovanni Michele on 11/12/26.
//
//  Le icone del Marketplace: ogni nome Lucide del catalogo ha un simbolo SF che esiste, ogni logo dichiarato è
//  negli asset, e un connettore senza logo prende il simbolo della sua card (come la web), non l'iniziale.
//

import Testing
import UIKit
@testable import AriaLite

@MainActor
struct MarketplaceIconTests {
    private let catalog = AdminMarketplaceCatalog.load(language: "en")

    @Test func everyCatalogIconIsAnExistingSymbol() {
        let names = Set(catalog.compactMap(\.icon))
        #expect(!names.isEmpty)
        for name in names {
            let symbol = AdminMarketplaceGlyph.systemImage(lucide: name)
            #expect(symbol != nil, "\(name) has no SF Symbol")
            if let symbol { #expect(UIImage(systemName: symbol) != nil, "\(symbol) does not exist") }
        }
    }

    @Test func everyDeclaredLogoIsInTheAssets() {
        for item in catalog where item.kind == .connector {
            let brand = AdminConnectorBrand.forProvider(item.sourceId)
            if let image = brand.imageName { #expect(UIImage(named: image) != nil, "\(image) missing") }
        }
    }

    /// PI, Salesforce, ServiceNow e Canva non hanno logo: fuori dal Marketplace vale il simbolo della card.
    @Test(arguments: ["pi", "salesforce-crm", "servicenow", "canva"])
    func aConnectorWithoutALogoUsesItsCardSymbol(provider: String) {
        let brand = AdminConnectorBrand.forProvider(provider)
        #expect(brand.imageName == nil)
        #expect(brand.lucideIcon.flatMap(AdminMarketplaceGlyph.systemImage(lucide:)) != nil)
    }
}
