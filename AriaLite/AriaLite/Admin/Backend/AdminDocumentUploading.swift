//
//  AdminDocumentUploading.swift
//  AriaLite
//
//  Created by Giovanni Michele on 25/11/26.
//
//  Quello che AdminDocumentUploadCenter chiede alla sessione in background dei documenti. Un'interfaccia sola,
//  così i test provano l'arresto del lotto (spazio pieno) senza aprire una vera URLSession in background.
//

import Foundation

nonisolated protocol AdminDocumentUploading: Sendable {
    func setListener(_ listener: (@Sendable (AdminDocumentUploadSession.Event) -> Void)?)
    func enqueue(_ request: URLRequest, jobId: UUID)
    func liveJobs() async -> [UUID: Double]
    func cancel(_ jobId: UUID) async
    func cancelAll() async
}

extension AdminDocumentUploadSession: AdminDocumentUploading {}
