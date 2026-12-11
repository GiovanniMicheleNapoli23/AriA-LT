//
//  AriaStorageFull.swift
//  AriaLite
//
//  Created by Giovanni Michele on 09/12/26.
//
//  Lo spazio del piano è pieno (contratto "Trial settings on the phone apps", §6): 402 con `detail.code`
//  `storage_full` su POST /v1/documents/upload, prima che qualcosa sia salvato (nessun file, nessun documento, nessun
//  run). Lo risponde solo un piano con `kb_uploads_at_cap: refuse`. Conta i byte dei documenti vivi dell'azienda:
//  cancellarne uno libera spazio. Le cifre sono del server (1 GB = 1.000.000.000 byte): l'app non ne tiene nessuna.
//

import Foundation

nonisolated struct AriaStorageFull: Sendable, Equatable {
    static let code = "storage_full"

    /// Lo spazio del piano, in byte; `nil` se il server non lo dice.
    var capacityBytes: Int?
    var usedBytes: Int?

    init(capacityBytes: Int? = nil, usedBytes: Int? = nil) {
        self.capacityBytes = capacityBytes
        self.usedBytes = usedBytes
    }

    /// Dal `detail` di un rifiuto: solo se `detail.code` è `storage_full`.
    init?(detail: AriaJSON?) {
        guard let detail, detail["code"]?.stringValue == Self.code else { return nil }
        self.init(capacityBytes: detail["capacity_bytes"]?.doubleValue.flatMap(Self.whole),
                  usedBytes: detail["used_bytes"]?.doubleValue.flatMap(Self.whole))
    }

    private static func whole(_ number: Double) -> Int? {
        number.isFinite && number >= 0 ? Int(exactly: number.rounded()) : nil
    }

    /// "Your plan's storage is full. Remove documents to make room." (`knowledge.upload.refused.storageFull`).
    static var sentence: String { String(localized: "Your plan's storage is full. Remove documents to make room.") }
}
