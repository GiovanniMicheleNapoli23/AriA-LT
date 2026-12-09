//
//  AriaTrialLockCompanyMenu.swift
//  AriaLite
//
//  Created by Giovanni Michele on 07/12/26.
//
//  "Or switch to another company" della schermata di blocco: chi è in più aziende passa a un'altra senza uscire.
//

import SwiftUI

struct AriaTrialLockCompanyMenu: View {
    let companies: [AriaCompany]
    let select: (String) -> Void

    var body: some View {
        Menu {
            ForEach(companies) { company in
                Button {
                    select(company.id)
                } label: {
                    Text(verbatim: company.name)
                }
            }
        } label: {
            Label("Or switch to another company", systemImage: "arrow.left.arrow.right")
                .font(.subheadline.weight(.medium))
                .foregroundStyle(Color.liteAccent)
                .padding(.vertical, 8)
                .contentShape(Rectangle())
        }
    }
}
