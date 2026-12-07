//
//  AriaDemoLockCompanyMenu.swift
//  AriaLite
//
//  Created by Giovanni Michele on 25/11/26.
//
//  "Switch company" della schermata di blocco: con più aziende, la persona può passare a un'altra senza uscire.
//

import SwiftUI

struct AriaDemoLockCompanyMenu: View {
    let companies: [AriaCompany]
    let activeId: String?
    let select: (String) -> Void

    var body: some View {
        Menu {
            ForEach(companies) { company in
                Button {
                    select(company.id)
                } label: {
                    if company.id == activeId {
                        Label(company.name, systemImage: "checkmark")
                    } else {
                        Text(verbatim: company.name)
                    }
                }
            }
        } label: {
            Label("Switch company", systemImage: "arrow.left.arrow.right")
                .font(.subheadline.weight(.medium))
                .foregroundStyle(Color.liteAccent)
                .padding(.vertical, 8)
                .contentShape(Rectangle())
        }
    }
}
