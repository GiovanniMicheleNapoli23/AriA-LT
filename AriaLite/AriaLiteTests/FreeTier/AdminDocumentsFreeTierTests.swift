//
//  AdminDocumentsFreeTierTests.swift
//  AriaLiteTests
//
//  Created by Giovanni Michele on 25/11/26.
//
//  I documenti sulla demo gratuita: le parole degli errori (pausa, spazio pieno, mai un'uscita), l'arresto del
//  lotto dopo il primo "spazio pieno", i job salvati prima del codice del fallimento che si leggono ancora e la
//  run fallita per `demo_daily_limit`.
//

import Foundation
import Synchronization
import Testing
@testable import AriaLite

/// La sessione in background finta: non apre niente, ricorda cosa le si chiede di annullare.
private nonisolated final class FakeUploadSession: AdminDocumentUploading {
    private let cancelledIDs = Mutex<Set<UUID>>([])
    private let live = Mutex<[UUID: Double]>([:])

    var cancelled: Set<UUID> { cancelledIDs.withLock { $0 } }
    func setLive(_ ids: [UUID]) { live.withLock { $0 = Dictionary(uniqueKeysWithValues: ids.map { ($0, 0.0) }) } }

    func setListener(_ listener: (@Sendable (AdminDocumentUploadSession.Event) -> Void)?) {}
    func enqueue(_ request: URLRequest, jobId: UUID) {}
    func liveJobs() async -> [UUID: Double] { live.withLock { $0 } }
    func cancel(_ jobId: UUID) async { cancelledIDs.withLock { _ = $0.insert(jobId) } }
    func cancelAll() async {}
}

extension BackendTests {
    @Suite("Admin documents on the free tier")
    @MainActor
    struct AdminDocumentsFreeTier {
        init() { TestEnv.reset() }

        private static let storageFull = AriaFreeTierRefusal(code: .storageFull)
        private static let dailyLimit = AriaFreeTierRefusal(code: .dailyLimit, resumesAt: Date(timeIntervalSince1970: 1_900_000_000))

        // MARK: Parole degli errori

        @Test func dailyLimitRefusalSaysThePauseAndStaysSignedIn() {
            let backend = AriaBackend()
            let error = AriaError.freeTier(Self.dailyLimit)

            let message = AdminDocumentsFailure.message(for: error, backend: backend)

            #expect(message == backend.demoPauseText(for: Self.dailyLimit).sentence)
            #expect(message?.contains("AI credits") == true)
            #expect(backend.lastError == nil, "un rifiuto della demo non è mai un'uscita")
        }

        @Test func storageFullRefusalNeverTellsToDeleteDocuments() {
            let backend = AriaBackend()

            let message = AdminDocumentsFailure.message(for: AriaError.freeTier(Self.storageFull), backend: backend)

            #expect(message == AriaFreeTierRefusal.storageFullSentence(canChoosePlan: false, ownerName: nil))
            #expect(message?.localizedCaseInsensitiveContains("delete") == false)
        }

        @Test func otherErrorsKeepTheirWording() {
            let backend = AriaBackend()
            #expect(AdminDocumentsFailure.message(for: AriaError.http(status: 403, detail: ""), backend: backend)
                == AdminDocumentsFailure.roleMessage)
            #expect(AdminDocumentsFailure.message(for: URLError(.cancelled), backend: backend) == nil)
        }

        // MARK: Fallimento ricordato nel job

        @Test func failureCodeIsTheRefusalCodeOnly() {
            #expect(AdminDocumentUploadJob.failureCode(for: AriaError.freeTier(Self.storageFull)) == "demo_storage_full")
            #expect(AdminDocumentUploadJob.failureCode(for: AriaError.freeTier(Self.dailyLimit)) == "demo_daily_limit")
            #expect(AdminDocumentUploadJob.failureCode(for: AriaError.http(status: 413, detail: "")) == nil)
            #expect(AdminDocumentUploadJob.failureCode(for: URLError(.timedOut)) == nil)
        }

        @Test func jobSavedBeforeTheFailureCodeStillDecodes() throws {
            let old = #"""
            {"id":"6F9619FF-8B86-D011-B42D-00C04FC964FF","filename":"a.pdf","mimeType":"application/pdf","size":10,
             "boundary":"b","companyId":"c1","plantId":"p1","pipelines":["ingestion"],"replaceExisting":false,
             "createdAt":764000000,"failure":"Rete assente","authRetries":0}
            """#
            let job = try JSONDecoder().decode(AdminDocumentUploadJob.self, from: Data(old.utf8))

            #expect(job.failure == "Rete assente")
            #expect(job.failureCode == nil)
            #expect(job.isFailed && !job.isStorageFull)
        }

        @Test func failureCodeSurvivesTheStore() throws {
            let store = Self.temporaryStore()
            let job = try Self.savedJob(in: store, name: "a.pdf")

            store.markFailed(job.id, message: "pieno", code: "demo_storage_full")

            let saved = try #require(store.job(job.id))
            #expect(saved.isStorageFull && saved.failure == "pieno")
        }

        // MARK: Arresto del lotto

        @Test func firstStorageFullStopsTheRestOfTheBatch() async throws {
            let backend = AriaBackend()
            let store = Self.temporaryStore()
            let session = FakeUploadSession()
            let first = try Self.savedJob(in: store, name: "1.pdf")
            let second = try Self.savedJob(in: store, name: "2.pdf")
            let third = try Self.savedJob(in: store, name: "3.pdf")
            let done = try Self.savedJob(in: store, name: "0.pdf")
            session.setLive([first.id, second.id, third.id, done.id])
            let center = AdminDocumentUploadCenter(backend: backend, session: session, store: store)
            await center.start()

            // Uno è già arrivato al server: resta com'è (esce dalla lista).
            center.handle(.finished(done.id, .uploaded))
            center.handle(.finished(first.id, .failed(AriaError.freeTier(Self.storageFull))))

            let expected = AriaFreeTierRefusal.storageFullSentence(canChoosePlan: false, ownerName: nil)
            #expect(Set(center.jobs.map(\.id)) == [first.id, second.id, third.id], "il caricato non torna e gli altri restano")
            for job in center.jobs {
                #expect(job.isFailed && job.isStorageFull, "\(job.filename) fallito per lo spazio")
                #expect(center.failureText(for: job) == expected)
                #expect(store.job(job.id)?.failureCode == "demo_storage_full")
            }
            #expect(center.activeCount == 0)
            #expect(await TestEnv.waitUntilAsync { session.cancelled == [second.id, third.id] },
                    "solo i due non ancora arrivati si annullano")

            // L'annullamento risponde "cancelled": il motivo non cambia.
            center.handle(.finished(second.id, .failed(URLError(.cancelled))))
            #expect(center.jobs.first { $0.id == second.id }?.isStorageFull == true)
            #expect(store.job(second.id)?.failureCode == "demo_storage_full")
        }

        @Test func otherFailuresDoNotStopTheBatch() async throws {
            let store = Self.temporaryStore()
            let session = FakeUploadSession()
            let first = try Self.savedJob(in: store, name: "1.pdf")
            let second = try Self.savedJob(in: store, name: "2.pdf")
            session.setLive([first.id, second.id])
            let center = AdminDocumentUploadCenter(backend: AriaBackend(), session: session, store: store)
            await center.start()

            center.handle(.finished(first.id, .failed(AriaError.freeTier(Self.dailyLimit))))

            #expect(center.jobs.first { $0.id == first.id }?.failureCode == "demo_daily_limit")
            #expect(center.jobs.first { $0.id == second.id }?.isFailed == false)
            #expect(session.cancelled.isEmpty)
        }

        @Test func choosePlanButtonFollowsCanChoosePlan() async throws {
            TestEnv.reset()
            StubServer.shared.route("GET /v1/me", .json(
                #"{"id":"u1","membership":{"role":"owner","restricted":false},"freeTier":{"phase":"active","locked":false,"isOwner":true,"canChoosePlan":true,"pausedToday":false}}"#))
            let (backend, _) = try await TestEnv.signedInStore()
            backend.noteFreeTier(Self.storageFull)
            #expect(await TestEnv.waitUntil { backend.canChoosePlan })

            let store = Self.temporaryStore()
            let session = FakeUploadSession()
            let job = try Self.savedJob(in: store, name: "1.pdf")
            session.setLive([job.id])
            let center = AdminDocumentUploadCenter(backend: backend, session: session, store: store)
            await center.start()
            center.handle(.finished(job.id, .failed(AriaError.freeTier(Self.storageFull))))

            let failed = try #require(center.jobs.first)
            #expect(center.offersPlanChoice(for: failed))
            #expect(center.failureText(for: failed) == AriaFreeTierRefusal.storageFullSentence(canChoosePlan: true, ownerName: nil))
        }

        @Test func noPlanButtonWithoutTheRightToChoose() async throws {
            let store = Self.temporaryStore()
            let session = FakeUploadSession()
            let job = try Self.savedJob(in: store, name: "1.pdf")
            session.setLive([job.id])
            let center = AdminDocumentUploadCenter(backend: AriaBackend(), session: session, store: store)
            await center.start()
            center.handle(.finished(job.id, .failed(AriaError.freeTier(Self.storageFull))))

            #expect(!center.offersPlanChoice(for: try #require(center.jobs.first)))
        }

        // MARK: Run fallita per i crediti

        @Test func runFailedForDailyLimitAsksToSendItAgain() throws {
            let waiting = AdminDocumentDecoding.waitingForCredits
            let run = try JSONDecoder().decode(AdminDocumentRun.self, from: Data(#"""
            {"id":"r1","state":"failed","error":{"code":"demo_daily_limit","message":"Daily AI limit reached"},
             "stages":[{"name":"parsing","state":"failed","error":"demo_daily_limit"}]}
            """#.utf8))

            #expect(run.error == waiting)
            #expect(run.stages.first?.error == waiting)
        }

        @Test func plainStringErrorAndOtherCodesKeepTheirOldWording() throws {
            func run(_ error: String) throws -> AdminDocumentRun {
                try JSONDecoder().decode(AdminDocumentRun.self, from: Data(#"{"id":"r1","state":"failed","error":\#(error)}"#.utf8))
            }
            #expect(try run(#""demo_daily_limit""#).error == AdminDocumentDecoding.waitingForCredits)
            #expect(try run(#""Parser crashed""#).error == "Parser crashed")
            #expect(try run(#"{"code":"parse_failed","message":"Bad PDF"}"#).error == "Bad PDF")
            #expect(try run(#"{"code":"parse_failed"}"#).error == "parse_failed")
        }

        @Test func documentLastErrorForDailyLimitUsesTheSameWording() throws {
            let document = try JSONDecoder().decode(AdminDocument.self, from: Data(#"""
            {"id":"d1","status":{"lastError":{"code":"demo_daily_limit"}}}
            """#.utf8))
            #expect(document.lastError == AdminDocumentDecoding.waitingForCredits)
        }

        // MARK: Aiuti

        private static func temporaryStore() -> AdminDocumentUploadStore {
            AdminDocumentUploadStore(directory: FileManager.default.temporaryDirectory
                .appending(path: "uploads-\(UUID().uuidString)", directoryHint: .isDirectory))
        }

        /// Un job salvato con il suo corpo, come lo lascia `enqueue`.
        private static func savedJob(in store: AdminDocumentUploadStore, name: String) throws -> AdminDocumentUploadJob {
            let source = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString)-\(name)")
            try Data(name.utf8).write(to: source)
            let id = UUID()
            let size = try store.writeBody(from: source, id: id, filename: name, mimeType: "application/pdf", boundary: "b")
            let file = AdminDocumentUploadFile(id: id, filename: name, mimeType: "application/pdf", boundary: "b", size: size)
            let job = AdminDocumentUploadJob(file: file, companyId: "c1", plantId: "p1", pipelines: ["ingestion"],
                                             replaceExisting: false)
            try store.save(job)
            return job
        }
    }
}
