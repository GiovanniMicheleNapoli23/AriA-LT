//
//  StorageFullTests.swift
//  AriaLiteTests
//
//  Created by Giovanni Michele on 09/12/26.
//
//  Lo spazio pieno (contratto "Trial settings on the phone apps", §6): il 402 `storage_full` si riconosce dal solo
//  `detail.code`, ha le sue parole ("Remove documents to make room"), ferma il resto del lotto e, prima di spedire
//  un byte, l'app chiede al server se il caricamento sarebbe rifiutato (POST /v1/documents/upload/check).
//

import Foundation
import Synchronization
import Testing
@testable import AriaLite

/// La sessione in background finta: non apre niente, ricorda cosa le si affida e cosa le si chiede di annullare.
private nonisolated final class FakeUploadSession: AdminDocumentUploading {
    private let cancelledIDs = Mutex<Set<UUID>>([])
    private let enqueuedIDs = Mutex<[UUID]>([])
    private let live = Mutex<[UUID: Double]>([:])

    var cancelled: Set<UUID> { cancelledIDs.withLock { $0 } }
    var enqueued: [UUID] { enqueuedIDs.withLock { $0 } }
    func setLive(_ ids: [UUID]) { live.withLock { $0 = Dictionary(uniqueKeysWithValues: ids.map { ($0, 0.0) }) } }

    func setListener(_ listener: (@Sendable (AdminDocumentUploadSession.Event) -> Void)?) {}
    func enqueue(_ request: URLRequest, jobId: UUID) { enqueuedIDs.withLock { $0.append(jobId) } }
    func liveJobs() async -> [UUID: Double] { live.withLock { $0 } }
    func cancel(_ jobId: UUID) async { cancelledIDs.withLock { _ = $0.insert(jobId) } }
    func cancelAll() async {}
}

@Suite("Storage full model")
struct StorageFullModelTests {
    /// Il corpo del contratto, §6.
    private static let refusal = #"""
    {
      "error": { "type": "http_error", "message": "Your plan's storage is full. Remove documents to make room.", "code": 402, "request_id": "r" },
      "detail": {
        "code": "storage_full",
        "message": "Your plan's storage is full. Remove documents to make room.",
        "capacity_bytes": 1000000000,
        "used_bytes": 998400000
      }
    }
    """#

    private func error(_ status: Int, _ body: String) -> AriaError? {
        let response = HTTPURLResponse(url: URL(string: "https://api.test/v1/documents/upload")!, statusCode: status,
                                       httpVersion: nil, headerFields: nil)!
        do {
            try AriaHTTP.check(response, Data(body.utf8))
            return nil
        } catch {
            return error as? AriaError
        }
    }

    @Test func theRefusalIsReadFromDetailWithTheServersFigures() {
        guard case .storageFull(let full)? = error(402, Self.refusal) else {
            Issue.record("atteso .storageFull")
            return
        }
        #expect(full == AriaStorageFull(capacityBytes: 1_000_000_000, usedBytes: 998_400_000))
    }

    @Test func onlyTheCodeDecides() {
        // Un 402 con un altro codice non è lo spazio pieno; e lo spazio pieno si riconosce anche senza cifre.
        #expect(AriaStorageFull(detail: try? UsageFixture.json(#"{"code":"trial_ended"}"#)) == nil)
        #expect(AriaStorageFull(detail: try? UsageFixture.json(#"{"code":"storage_full"}"#)) == AriaStorageFull())
        if case .storageFull? = error(402, #"{"detail":"Payment required"}"#) { Issue.record("un 402 nudo non è lo spazio pieno") }
    }

    @Test func theWordsSayToRemoveDocuments() {
        #expect(AriaError.storageFull(AriaStorageFull()).localizedDescription
            == "Your plan's storage is full. Remove documents to make room.")
    }

    @Test func theUploadCheckReadsRefusedAndToleratesAnOlderServer() throws {
        let check = try JSONDecoder().decode(AdminDocumentUploadCheck.self, from: Data(
            #"{"used_bytes":998400000,"included_bytes":1000000000,"projected_bytes":999950000,"projected_state":"over_cap","mode":"refuse","refused":true,"max_file_size_mb":100}"#.utf8))
        #expect(check.refused)
        #expect(try !JSONDecoder().decode(AdminDocumentUploadCheck.self, from: Data(#"{"used_bytes":1}"#.utf8)).refused)
    }

    @Test func theConfigSaysWhetherThePlanStopsUploads() throws {
        func config(_ plan: String) throws -> AriaUsageConfig {
            try UsageFixture.decode(AriaUsageConfig.self, #"{"plan":\#(plan)}"#)
        }
        #expect(try config(#"{"tier":"free","kb_uploads_at_cap":"refuse"}"#).refusesUploadsAtCap)
        #expect(try !config(#"{"tier":"basic","kb_uploads_at_cap":"allow"}"#).refusesUploadsAtCap)
        #expect(try !config(#"{"tier":"basic"}"#).refusesUploadsAtCap, "assente vale allow (server precedente)")
    }
}

extension BackendTests {
    @Suite("Storage full on upload")
    @MainActor
    struct StorageFullUpload {
        private let server = StubServer.shared
        private let check = "POST /v1/documents/upload/check"

        init() { TestEnv.reset() }

        private static let full = AriaError.storageFull(AriaStorageFull(capacityBytes: 1_000_000_000, usedBytes: 1_000_000_000))

        // MARK: Parole e codice

        @Test func theRefusalHasItsWordsAndIsNeverASignOut() {
            let backend = AriaBackend()

            #expect(AdminDocumentsFailure.message(for: Self.full, backend: backend) == AriaStorageFull.sentence)
            #expect(backend.lastError == nil)
            #expect(AdminDocumentsFailure.message(for: AriaError.http(status: 403, detail: ""), backend: backend)
                == AdminDocumentsFailure.roleMessage)
            #expect(AdminDocumentsFailure.message(for: URLError(.cancelled), backend: backend) == nil)
        }

        @Test func onlyStorageFullIsRememberedAsACode() {
            #expect(AdminDocumentUploadJob.failureCode(for: Self.full) == "storage_full")
            #expect(AdminDocumentUploadJob.failureCode(for: AriaError.spendCapReached(AriaSpendCapStop())) == nil)
            #expect(AdminDocumentUploadJob.failureCode(for: AriaError.http(status: 413, detail: "")) == nil)
            #expect(AdminDocumentUploadJob.failureCode(for: URLError(.timedOut)) == nil)
        }

        @Test func aJobSavedBeforeTheFailureCodeStillDecodes() throws {
            let old = #"""
            {"id":"6F9619FF-8B86-D011-B42D-00C04FC964FF","filename":"a.pdf","mimeType":"application/pdf","size":10,
             "boundary":"b","companyId":"c1","plantId":"p1","pipelines":["ingestion"],"replaceExisting":false,
             "createdAt":764000000,"failure":"Rete assente","authRetries":0}
            """#
            let job = try JSONDecoder().decode(AdminDocumentUploadJob.self, from: Data(old.utf8))

            #expect(job.failure == "Rete assente" && job.failureCode == nil)
            #expect(job.isFailed && !job.isStorageFull)
        }

        // MARK: Arresto del lotto

        @Test func theFirstStorageFullStopsTheRestOfTheBatch() async throws {
            let store = Self.temporaryStore()
            let session = FakeUploadSession()
            let first = try Self.savedJob(in: store, name: "1.pdf")
            let second = try Self.savedJob(in: store, name: "2.pdf")
            let third = try Self.savedJob(in: store, name: "3.pdf")
            let done = try Self.savedJob(in: store, name: "0.pdf")
            session.setLive([first.id, second.id, third.id, done.id])
            let center = AdminDocumentUploadCenter(backend: AriaBackend(), session: session, store: store)
            await center.start()

            // Uno è già arrivato al server: resta com'è (esce dalla lista).
            center.handle(.finished(done.id, .uploaded))
            center.handle(.finished(first.id, .failed(Self.full)))

            #expect(Set(center.jobs.map(\.id)) == [first.id, second.id, third.id], "il caricato non torna e gli altri restano")
            for job in center.jobs {
                #expect(job.isStorageFull && job.failure == AriaStorageFull.sentence, "\(job.filename) fallito per lo spazio")
                #expect(store.job(job.id)?.failureCode == "storage_full")
            }
            #expect(center.activeCount == 0)
            #expect(await TestEnv.waitUntilAsync { session.cancelled == [second.id, third.id] },
                    "solo i due non ancora arrivati si annullano")

            // L'annullamento risponde "cancelled": il motivo non cambia.
            center.handle(.finished(second.id, .failed(URLError(.cancelled))))
            #expect(center.jobs.first { $0.id == second.id }?.isStorageFull == true)
        }

        @Test func anotherFailureDoesNotStopTheBatch() async throws {
            let store = Self.temporaryStore()
            let session = FakeUploadSession()
            let first = try Self.savedJob(in: store, name: "1.pdf")
            let second = try Self.savedJob(in: store, name: "2.pdf")
            session.setLive([first.id, second.id])
            let center = AdminDocumentUploadCenter(backend: AriaBackend(), session: session, store: store)
            await center.start()

            center.handle(.finished(first.id, .failed(AriaError.http(status: 500, detail: "boom"))))

            #expect(center.jobs.first { $0.id == first.id }?.failureCode == nil)
            #expect(center.jobs.first { $0.id == second.id }?.isFailed == false)
            #expect(session.cancelled.isEmpty)
        }

        // MARK: Chiedere prima

        @Test func aRefusedCheckSendsNothing() async throws {
            let (backend, _) = try await TestEnv.signedInStore()
            server.route(check, .json(#"{"refused":true}"#))
            let store = Self.temporaryStore()
            let session = FakeUploadSession()
            let center = AdminDocumentUploadCenter(backend: backend, session: session, store: store)
            let file = try Self.file(in: store, name: "big.pdf")

            let notSaved = await center.enqueue([file], companyId: "c1", plantId: "p1", pipelines: ["ingestion"], replacing: [])

            #expect(notSaved.isEmpty)
            #expect(session.enqueued.isEmpty, "nessun byte parte")
            #expect(center.jobs.count == 1 && center.jobs[0].isStorageFull)
            #expect(center.jobs[0].failure == AriaStorageFull.sentence)
            let sizes = server.calls(check).last?.json?["fileSizes"] as? [Int]
            #expect(sizes == [file.size], "le misure vanno in byte, in `fileSizes`")
        }

        @Test func aBatchThatDoesNotFitStillStartsWhenTheFirstFileFits() async throws {
            let (backend, _) = try await TestEnv.signedInStore()
            // Tutti insieme non ci stanno, il primo sì: il lotto parte e si ferma da solo dove lo spazio finisce.
            server.route(check, .json(#"{"refused":true}"#), .json(#"{"refused":false}"#))
            let store = Self.temporaryStore()
            let session = FakeUploadSession()
            let center = AdminDocumentUploadCenter(backend: backend, session: session, store: store)
            let files = [try Self.file(in: store, name: "1.pdf"), try Self.file(in: store, name: "2.pdf")]

            _ = await center.enqueue(files, companyId: "c1", plantId: "p1", pipelines: ["ingestion"], replacing: [])

            #expect(session.enqueued.count == 2)
            #expect(server.calls(check).count == 2, "al più due chiamate: tutti, poi il primo")
            #expect((server.calls(check).last?.json?["fileSizes"] as? [Int]) == [files[0].size])
        }

        @Test func aCheckThatDoesNotAnswerLetsTheUploadDecide() async throws {
            let (backend, _) = try await TestEnv.signedInStore()
            server.route(check, .json(#"{"detail":"Not Found"}"#, status: 404))
            let store = Self.temporaryStore()
            let session = FakeUploadSession()
            let center = AdminDocumentUploadCenter(backend: backend, session: session, store: store)

            _ = await center.enqueue([try Self.file(in: store, name: "1.pdf")], companyId: "c1", plantId: "p1",
                                     pipelines: ["ingestion"], replacing: [])

            #expect(session.enqueued.count == 1, "un server senza il controllo: si invia come sempre")
            #expect(center.jobs.first?.isFailed == false)
        }

        // MARK: [Choose a plan]

        @Test func choosePlanIsOfferedOnlyToAnOwnerOnTrial() async throws {
            server.route("GET /v1/me", .json(#"{"id":"u1","membership":{"role":"owner","restricted":false}}"#))
            server.route("GET /v1/usage/config", .json(#"{"plan":{"tier":"free","kb_uploads_at_cap":"refuse"},"trial":{"starts_on":"2026-12-01","ends_on":"2026-12-14","days_left":9,"locks_at_end":true}}"#))
            let (backend, _) = try await TestEnv.signedInStore()
            await backend.refreshMembership()
            await backend.usage.loadConfig(force: true)
            let store = Self.temporaryStore()
            let session = FakeUploadSession()
            let job = try Self.savedJob(in: store, name: "1.pdf")
            session.setLive([job.id])
            let center = AdminDocumentUploadCenter(backend: backend, session: session, store: store)
            await center.start()
            center.handle(.finished(job.id, .failed(Self.full)))

            #expect(center.offersPlanChoice(for: try #require(center.jobs.first)))

            // Fuori dalla prova lo spazio si libera togliendo documenti: nessun bottone.
            let plain = AdminDocumentUploadCenter(backend: AriaBackend(), session: session, store: store)
            #expect(!plain.offersPlanChoice(for: try #require(center.jobs.first)))
        }

        // MARK: Run fermato al tetto di spesa

        @Test func aRunStoppedAtTheSpendingLimitSaysTheStopNotTheCode() throws {
            let words = AriaSpendCapWords.make(stop: AriaSpendCapStop()).sentence
            let run = try JSONDecoder().decode(AdminDocumentRun.self, from: Data(#"""
            {"id":"r1","state":"failed","error":{"code":"spend_cap_reached","message":"The spending limit for this billing cycle has been reached."},
             "stages":[{"name":"parsing","state":"failed","error":"spend_cap_reached"}]}
            """#.utf8))

            #expect(run.error == words)
            #expect(run.stages.first?.error == words)

            func failed(_ error: String) throws -> AdminDocumentRun {
                try JSONDecoder().decode(AdminDocumentRun.self, from: Data(#"{"id":"r1","state":"failed","error":\#(error)}"#.utf8))
            }
            #expect(try failed(#""Parser crashed""#).error == "Parser crashed")
            #expect(try failed(#"{"code":"parse_failed","message":"Bad PDF"}"#).error == "Bad PDF")
        }

        // MARK: Aiuti

        private static func temporaryStore() -> AdminDocumentUploadStore {
            AdminDocumentUploadStore(directory: FileManager.default.temporaryDirectory
                .appending(path: "uploads-\(UUID().uuidString)", directoryHint: .isDirectory))
        }

        /// Un file scelto, col suo corpo già scritto nella cartella dei caricamenti.
        private static func file(in store: AdminDocumentUploadStore, name: String) throws -> AdminDocumentUploadFile {
            let source = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString)-\(name)")
            try Data(name.utf8).write(to: source)
            let id = UUID()
            let size = try store.writeBody(from: source, id: id, filename: name, mimeType: "application/pdf", boundary: "b")
            return AdminDocumentUploadFile(id: id, filename: name, mimeType: "application/pdf", boundary: "b", size: size)
        }

        /// Un job salvato con il suo corpo, come lo lascia `enqueue`.
        private static func savedJob(in store: AdminDocumentUploadStore, name: String) throws -> AdminDocumentUploadJob {
            let job = AdminDocumentUploadJob(file: try file(in: store, name: name), companyId: "c1", plantId: "p1",
                                             pipelines: ["ingestion"], replaceExisting: false)
            try store.save(job)
            return job
        }
    }
}
