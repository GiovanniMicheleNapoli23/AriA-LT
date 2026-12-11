//
//  AdminDocumentUploadCenter.swift
//  AriaLite
//
//  Created by Giovanni Michele on 27/10/26.
//
//  I caricamenti di documenti in corso, fuori dal foglio che li ha scelti: vive in AdminDocumentsViewModel,
//  quindi il foglio si chiude subito e l'invio continua (anche in background, con AdminDocumentUploadSession).
//  Ogni file ha la sua barra; uno fallito resta con il motivo per riprovarlo o toglierlo. Un 401 si riprova
//  da solo una volta con un token nuovo. All'avvio ritrova i caricamenti lasciati dall'esecuzione precedente.
//  Lo spazio pieno (contratto "Trial settings", §6): prima di spedire un byte si chiede al server se il caricamento
//  sarebbe rifiutato (POST /v1/documents/upload/check → `refused`, la stessa regola dell'invio); e il primo 402
//  `storage_full` ferma il lotto: gli altri file non ancora arrivati al server si annullano e restano falliti con lo
//  stesso motivo (avrebbero lo stesso rifiuto); quelli già caricati restano come sono.
//

import Foundation
import Observation
import UIKit

@MainActor
@Observable
final class AdminDocumentUploadCenter {
    let backend: AriaBackend
    private let session: any AdminDocumentUploading
    private let store: AdminDocumentUploadStore

    /// Un documento è arrivato al server: chi tiene la lista la ricarica.
    @ObservationIgnored var onUploaded: () -> Void = {}

    private(set) var jobs: [AdminDocumentUploadJob] = []
    /// Frazione inviata (0…1) dei job in corso.
    private(set) var progress: [UUID: Double] = [:]
    /// Il foglio per scegliere il piano, aperto da [Choose a plan] su un file fallito per lo spazio pieno.
    var showsPlanPicker = false
    @ObservationIgnored private var didStart = false
    /// Il motivo del primo "spazio pieno" del lotto: i file che `enqueue` non ha ancora affidato non partono.
    @ObservationIgnored private var storageFullStop: (message: String, code: String)?

    init(backend: AriaBackend, session: any AdminDocumentUploading = AdminDocumentUploadSession.shared, store: AdminDocumentUploadStore = .shared) {
        self.backend = backend
        self.session = session
        self.store = store
    }

    var isEmpty: Bool { jobs.isEmpty }
    var activeCount: Int { jobs.count { !$0.isFailed } }

    /// Avanzamento complessivo dei job in corso, pesato sui byte.
    var overallProgress: Double {
        let active = jobs.filter { !$0.isFailed }
        let total = active.reduce(0) { $0 + max($1.size, 1) }
        guard total > 0 else { return 0 }
        let sent = active.reduce(0.0) { $0 + Double(max($1.size, 1)) * (progress[$1.id] ?? 0) }
        return sent / Double(total)
    }

    func progress(of job: AdminDocumentUploadJob) -> Double { progress[job.id] ?? 0 }

    /// Mostrare [Choose a plan] sulla riga: lo spazio pieno di un'azienda in prova, a chi può scegliere il piano
    /// (un piano dà più spazio; su un piano a pagamento si fa spazio togliendo documenti).
    func offersPlanChoice(for job: AdminDocumentUploadJob) -> Bool {
        job.isStorageFull && backend.canChoosePlan && backend.isOnTrial
    }

    // MARK: Avvio

    /// Ascolta la sessione e ritrova i job salvati: quelli che il sistema invia ancora riprendono la barra,
    /// gli altri (app chiusa prima di affidarli, o chiusa dall'utente) restano come interrotti.
    func start() async {
        guard !didStart else { return }
        didStart = true
        session.setListener { [weak self] event in
            Task { @MainActor [weak self] in self?.handle(event) }
        }
        store.sweepOrphans()
        let saved = store.jobs()
        guard !saved.isEmpty else { return }
        if saved.contains(where: { !$0.isFailed }) {
            let live = await session.liveJobs()
            for job in saved where !job.isFailed {
                if let fraction = live[job.id] {
                    progress[job.id] = fraction
                } else {
                    store.markFailed(job.id, message: String(localized: "The upload was interrupted."))
                }
            }
        }
        jobs = store.jobs()
    }

    // MARK: Invio

    /// Affida i file scelti alla sessione in background. `replacing`: i nomi che sostituiscono un documento esistente.
    /// Restituisce i file che non si sono potuti affidare (job non salvato): restano a chi li ha scelti.
    func enqueue(_ files: [AdminDocumentUploadFile], companyId: String, plantId: String,
                 pipelines: [String], replacing: Set<String>) async -> [AdminDocumentUploadFile] {
        await start()
        // Il token e le richieste si preparano anche se l'utente esce subito dall'app. Se il tempo finisce prima,
        // iOS chiama la scadenza: il task si chiude lì (altrimenti chiude l'app) e i job restano da riprovare.
        let box = BackgroundTaskBox()
        box.id = UIApplication.shared.beginBackgroundTask(withName: "aria.documents.enqueue") {
            UIApplication.shared.endBackgroundTask(box.id)
            box.id = .invalid
        }
        defer { if box.id != .invalid { UIApplication.shared.endBackgroundTask(box.id) } }
        var notSaved: [AdminDocumentUploadFile] = []
        // Un lotto nuovo riparte da zero: il piano scelto o lo spazio liberato dal server valgono da ora.
        storageFullStop = nil
        if await isRefusedUpFront(files.map(\.size)) {
            storageFullStop = (AriaStorageFull.sentence, AriaStorageFull.code)
        }
        for file in files {
            let job = AdminDocumentUploadJob(file: file, companyId: companyId, plantId: plantId, pipelines: pipelines,
                                             replaceExisting: replacing.contains(file.filename))
            do {
                try store.save(job)
            } catch {
                notSaved.append(file)
                continue
            }
            jobs.append(job)
            progress[job.id] = 0
            // Lo spazio si è riempito mentre si affidavano i file: questo resta in lista, fallito, senza partire.
            if let stop = storageFullStop {
                markFailed(job.id, message: stop.message, code: stop.code)
                continue
            }
            await send(job)
        }
        return notSaved
    }

    func retry(_ job: AdminDocumentUploadJob) async {
        guard var job = store.job(job.id) else { return dismiss(job) }
        job.failure = nil
        job.failureCode = nil
        job.authRetries = 0
        storageFullStop = nil
        try? store.save(job)
        replace(job)
        progress[job.id] = 0
        await send(job)
    }

    /// Toglie il job dalla lista e ferma l'invio, se c'è.
    func dismiss(_ job: AdminDocumentUploadJob) {
        store.remove(job.id)
        jobs.removeAll { $0.id == job.id }
        progress[job.id] = nil
        let session = session
        Task { await session.cancel(job.id) }
    }

    /// Butta le copie dei file scelti e mai affidati (foglio chiuso senza caricare).
    func discardUnsentFiles() {
        store.sweepOrphans()
    }

    private func send(_ job: AdminDocumentUploadJob) async {
        do {
            let request = try await AdminDocumentsUploadRequest.make(for: job, api: backend.api)
            // Nel frattempo il lotto è stato fermato (o il job tolto): non parte.
            guard jobs.contains(where: { $0.id == job.id && !$0.isFailed }) else { return }
            session.enqueue(request, jobId: job.id)
        } catch {
            fail(job.id, error)
        }
    }

    // MARK: Eventi

    func handle(_ event: AdminDocumentUploadSession.Event) {
        switch event {
        case .progress(let id, let fraction):
            guard jobs.contains(where: { $0.id == id && !$0.isFailed }) else { return }
            progress[id] = fraction
        case .finished(let id, .uploaded):
            jobs.removeAll { $0.id == id }
            progress[id] = nil
            onUploaded()
        case .finished(let id, .unauthorized):
            guard var job = store.job(id) else { return }
            guard job.authRetries == 0 else { return fail(id, AriaError.http(status: 401, detail: "")) }
            job.failure = nil
            job.failureCode = nil
            job.authRetries += 1
            try? store.save(job)
            replace(job)
            progress[id] = 0
            Task {
                await backend.api.auth.invalidate()
                await send(job)
            }
        case .finished(let id, .failed(let error)):
            fail(id, error)
        }
    }

    private func fail(_ id: UUID, _ error: any Error) {
        // Un job tolto dalla lista (invio annullato) non torna; uno già fallito tiene il suo motivo
        // (l'invio annullato dall'arresto del lotto risponde "cancelled": non lo sovrascrive).
        guard jobs.contains(where: { $0.id == id && !$0.isFailed }) else { return }
        let message = AdminDocumentsFailure.message(for: error, backend: backend) ?? error.localizedDescription
        let code = AdminDocumentUploadJob.failureCode(for: error)
        markFailed(id, message: message, code: code)
        if let code, code == AriaStorageFull.code { stopBatch(message: message, code: code) }
    }

    /// Chiede prima (contratto §6): `true` se già il primo file sarebbe rifiutato per lo spazio pieno, cioè se il
    /// lotto non può nemmeno cominciare. Con più file si chiede per tutti insieme e, solo se quelli non ci stanno,
    /// per il primo: se il primo ci sta il lotto parte e si ferma da solo dove lo spazio finisce. Al più due
    /// chiamate piccole al posto dei byte dei file. Se il controllo non risponde (rete, server precedente, più di
    /// 500 file) si invia come sempre: decide il server sull'invio.
    private func isRefusedUpFront(_ sizes: [Int]) async -> Bool {
        guard let first = sizes.first, sizes.count <= AdminDocumentsAPI.maxCheckedSizes else { return false }
        guard await isRefused(sizes) else { return false }
        return sizes.count == 1 ? true : await isRefused([first])
    }

    private func isRefused(_ sizes: [Int]) async -> Bool {
        (try? await backend.api.call(AdminDocumentsAPI.uploadCheck(sizes: sizes)))?.refused ?? false
    }

    private func markFailed(_ id: UUID, message: String, code: String?) {
        store.markFailed(id, message: message, code: code)
        progress[id] = nil
        if let job = store.job(id) { replace(job) }
    }

    /// Spazio pieno: gli altri file ancora in coda o in invio avrebbero lo stesso 402. Si annullano e restano falliti
    /// con lo stesso motivo (riprovabili dopo la scelta del piano); i già caricati non sono più in lista.
    private func stopBatch(message: String, code: String) {
        storageFullStop = (message, code)
        let session = session
        for job in jobs where !job.isFailed {
            markFailed(job.id, message: message, code: code)
            let id = job.id
            Task { await session.cancel(id) }
        }
    }

    private func replace(_ job: AdminDocumentUploadJob) {
        if let index = jobs.firstIndex(where: { $0.id == job.id }) { jobs[index] = job }
    }

    /// All'uscita dall'account: niente invii né copie dei file dell'azienda precedente.
    func reset() {
        // Senza job (il caso di quasi ogni uscita) la sessione in background non si apre nemmeno.
        let hadJobs = !jobs.isEmpty || !store.jobs().isEmpty
        jobs = []
        progress = [:]
        store.removeAll()
        guard hadJobs else { return }
        let session = session
        Task { await session.cancelAll() }
    }
}

private final class BackgroundTaskBox {
    var id: UIBackgroundTaskIdentifier = .invalid
}
