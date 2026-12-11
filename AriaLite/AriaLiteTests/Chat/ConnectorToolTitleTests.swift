//
//  ConnectorToolTitleTests.swift
//  AriaLiteTests
//
//  Created by Giovanni Michele on 11/12/26.
//
//  Il titolo dei tool dei connettori sulla card di approvazione: per nome legato, per connettore collassato
//  (`run_action` con `args.action`), con i nomi tagliati a 64 caratteri, e il titolo dell'app per il resto.
//

import Foundation
import Testing
@testable import AriaLite

struct ConnectorToolTitleTests {
    private let english = AriaConnectorToolTitles.load(language: "en")
    private let italian = AriaConnectorToolTitles.load(language: "it")

    private func action(_ name: String) -> [String: AriaJSON] {
        ["action": .string(name), "args": .object([:])]
    }

    @Test func boundToolIsTitledByItsName() {
        #expect(english.title(name: "mcp_excel_excel_add_worksheet", args: nil) == "Excel: add this sheet")
        #expect(english.title(name: "mcp_google_docs_googledocs_create_document", args: nil) == "Google Docs: create this document")
    }

    @Test func cutNameIsTitledAsSent() {
        #expect(english.title(name: "mcp_powerpoint_microsoft_powerpoint_update_presentation_c_4fabf0", args: nil)
                == "PowerPoint: update these slides")
    }

    @Test func collapsedRunActionIsTitledByItsAction() {
        #expect(english.title(name: "mcp_excel_run_action", args: action("EXCEL_ADD_WORKSHEET")) == "Excel: add this sheet")
        #expect(english.title(name: "mcp_google_docs_run_action", args: action("GOOGLEDOCS_CREATE_DOCUMENT"))
                == "Google Docs: create this document")
    }

    /// Il nome ricostruito supera i 64 caratteri: si passa dal nome tagliato.
    @Test func collapsedRunActionUsesTheCutName() {
        #expect(english.title(name: "mcp_powerpoint_run_action",
                              args: action("MICROSOFT_POWERPOINT_UPDATE_PRESENTATION_CONTENT_SAFE"))
                == "PowerPoint: update these slides")
    }

    /// Una lettura non ha titolo: il connettore e l'azione a parole, senza il nome del toolkit davanti.
    @Test func untitledActionIsReadAsWords() {
        #expect(english.title(name: "mcp_word_run_action", args: action("MICROSOFT_WORD_GET_DOCX_PDF"))
                == "Word: Get docx PDF")
        #expect(english.title(name: "mcp_excel_run_action", args: action("EXCEL_GET_RANGE")) == "Excel: Get range")
    }

    /// Un server dell'azienda, senza card: il provider a parole, e il suo nome non si ripete davanti all'azione.
    @Test func companyServerIsNamedByItsProvider() {
        #expect(english.title(name: "mcp_acme_erp_run_action", args: action("ACME_ERP_LIST_ORDERS"))
                == "Acme erp: List orders")
    }

    @Test func listActionsNamesTheConnector() {
        #expect(english.title(name: "mcp_onedrive_list_actions", args: nil) == "OneDrive: list what it can do")
        #expect(italian.title(name: "mcp_onedrive_list_actions", args: nil) == "OneDrive: elenca cosa può fare")
    }

    @Test func italianTitlesComeFromTheWeb() {
        #expect(italian.title(name: "mcp_excel_run_action", args: action("EXCEL_ADD_WORKSHEET")) == "Excel: aggiungi questo foglio")
    }

    /// I tool dell'app e un `run_action` senza azione restano all'etichetta dell'app.
    @Test func otherToolsAreNotConnectorTitles() {
        #expect(english.title(name: "create_work_order", args: nil) == nil)
        #expect(english.title(name: "mcp_excel_run_action", args: nil) == nil)
        #expect(AriaChatCopy.toolTitle("create_work_order", args: nil) == AriaChatCopy.toolLabel("create_work_order"))
    }

    @Test func slugMatchesTheBackend() {
        #expect(AriaConnectorToolTitles.slug("EXCEL_ADD_WORKSHEET") == "excel_add_worksheet")
        #expect(AriaConnectorToolTitles.slug("Google Docs.v2--x") == "google_docs_v2_x")
    }
}
