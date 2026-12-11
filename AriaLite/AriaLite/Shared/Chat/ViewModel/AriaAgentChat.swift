//
//  AriaAgentChat.swift
//  AriaLite
//
//  Created by Giovanni Michele on 25/09/26.
//
//  Una conversazione con Aria, come la chat della web app: turni in streaming,
//  chiamate dirette ai tool, pause di approvazione, domande guidate,
//  checklist di procedura, feedback, storico e closeout.
//

import Foundation
import Observation

@Observable
final class AriaAgentChat {
    private(set) var sessionId: String
    private(set) var messages: [AriaAgentMessage] = [] {
        didSet { refreshMessageSummary() }
    }
    /// Quanti messaggi ci sono, e se ce n'è almeno uno. Valori propri (non letti da `messages`): chi li legge non si
    /// ridisegna a ogni pezzo di una risposta in streaming, ma solo quando cambiano. Li scrive solo `refreshMessageSummary`.
    private(set) var messageCount = 0
    private(set) var hasMessages = false
    /// La pausa ancora da decidere: blocca il composer finché l'operatore non risponde. Ricalcolata quando cambia
    /// `messages`, e riassegnata solo se è cambiata.
    private(set) var pendingInterrupt: AriaInterrupt?
    private(set) var isStreaming = false
    private(set) var isLoadingHistory = false
    var lastError: String? {
        didSet { lastErrorIsOffline = false }
    }
    /// `lastError` è "il sistema è offline": il banner lo dice a parte e propone di riprovare.
    private(set) var lastErrorIsOffline = false
    /// Messaggio di esito (es. "Grazie, Aria ha imparato qualcosa").
    var notice: String?
    /// Un avviso che non è una conferma né un errore (es. "Couldn't save this setting"): grigio, senza il suono di successo.
    var warning: String?

    var style: AriaChatStyle {
        didSet { UserDefaults.standard.set(style.rawValue, forKey: Self.styleKey) }
    }
    var webSearch = false
    /// Foto e file aggiunti dal "+" del composer (solo interfaccia, come sulla web: vedi AriaContextItem).
    var contextItems: [AriaContextItem] = []

    /// Task spuntati, per step e task (vedi `taskKey`): sopravvivono a chiusura e riapertura della chat.
    private(set) var checkedTasks: Set<String> = [] {
        didSet {
            guard checkedTasks != oldValue else { return }
            saveTaskProgress()
            scheduleChecklistSync()
        }
    }
    /// Segnalazioni sui task (unclear / modify / failed), per step e task.
    private(set) var taskMarks: [String: String] = [:] {
        didSet { if taskMarks != oldValue { saveTaskProgress() } }
    }
    private(set) var answeredElicitations: Set<String> = []
    /// Closeout proposto dalla review di fine sessione, da mostrare in un foglio.
    var pendingCloseout: AriaCloseoutChoice?
    /// Cosa ha imparato Aria dall'ultima risposta al Real-time Learning (o il salvataggio in corso).
    private(set) var learningOutcome: AriaLearningOutcome?
    /// Domanda di Real-time Learning riaperta a mano dal chip di un messaggio.
    private(set) var openedLearningId: String?
    /// Domande di Real-time Learning rimandate dalla Dynamic Island: non si propongono più da sole,
    /// restano sotto la risposta (chip "Aria non è sicura").
    private(set) var declinedLearning: Set<String> = []
    /// Cresce a ogni tocco sul chip: la vista riapre il pannello anche se era ridotto a pillola.
    private(set) var learningReveal = 0
    /// Quanto della finestra di contesto usa la sessione (nil finché non si è chiesto, o se il server non lo dice).
    private(set) var contextUsage: AriaContextUsage?
    /// La sessione che si sta compattando: un'altra conversazione aperta nel frattempo non la vede.
    private var compactingSession: String?
    var isCompacting: Bool { compactingSession == sessionId }
    /// Il server non ha una procedura da chiudere per questa chat (404): niente closeout né report.
    private(set) var closeoutUnavailable = false
    /// Fatti imparati nella lingua dell'operatore, per chiave (`factTranslationKey`). Manca = l'originale.
    private(set) var factTranslations: [String: String] = [:]

    /// Il livello di sforzo scelto dalla persona in questa visita (vedi AriaAgentChat+Effort). Lo scrive solo quel file.
    var effortChoice: AriaEffortLevel?
    /// Il livello salvato sul server per la conversazione, letto riaprendola. Lo scrive solo AriaAgentChat+Effort.
    var savedEffort: AriaEffortLevel?

    @ObservationIgnored private var streamTask: Task<Void, Never>?
    /// I salvataggi del livello vanno uno dopo l'altro: due scelte ravvicinate non si scavalcano.
    @ObservationIgnored var effortSave: Task<Void, Never>?
    /// Il server ha già questa conversazione (aperta dallo storico, o il primo turno è stato accettato): la scelta del
    /// livello si salva subito. Falso per una conversazione nuova.
    @ObservationIgnored var serverHoldsSession = false
    /// Il livello salvato sul server non è uno che l'app sa nominare: non si manda niente finché la persona non sceglie,
    /// per non sovrascriverlo col predefinito.
    @ObservationIgnored var savedEffortIsUnreadable = false
    /// Una conversazione aperta dallo storico di cui non si è ancora letto il livello salvato (o la lettura è fallita):
    /// finché la persona non sceglie non si manda niente, per non sovrascrivere quello del server col predefinito.
    @ObservationIgnored var awaitingSavedEffort = false
    /// Lo stato dei piani di riassegnazione, per messaggio e artifact: la lista pigra ricrea le viste, loro restano.
    @ObservationIgnored private var reassignmentPlans: [String: AriaReassignmentPlanViewModel] = [:]
    @ObservationIgnored let backend: AriaBackend
    /// Contesto locale (work order / step in manutenzione): viaggia col primo turno.
    @ObservationIgnored private let context: String?
    @ObservationIgnored private var didSendContext = false
    /// Tiene la sessione tra un avvio e l'altro (solo la chat principale).
    @ObservationIgnored private let remembersSession: Bool
    /// Dove si salvano le spunte dei task (SwiftData): quello passato dai test, altrimenti quello condiviso, che si apre
    /// (con il suo file SwiftData) solo alla prima lettura o scrittura, non alla nascita della chat.
    @ObservationIgnored private let injectedProgressStore: AriaTaskProgressStore?
    private var progressStore: AriaTaskProgressStore { injectedProgressStore ?? .shared }
    /// La conversazione di cui si sono già lette le spunte salvate (vedi `ensureProgressLoaded`).
    @ObservationIgnored private var progressLoadedSession: String?
    /// Durante lo svuotamento/caricamento delle spunte non si riscrive il salvataggio.
    @ObservationIgnored private var isRestoringProgress = false
    /// Il turno in corso sul server: serve allo Stop e per riagganciarsi. L'id della risposta lo dà il server
    /// (`X-Response-ID` o `response.created`), quindi manca finché il messaggio non è stato accettato.
    @ObservationIgnored private var liveTurn: (responseId: String?, messageId: String)?
    /// Le spunte partono per il server poco dopo l'ultimo tocco, tutte insieme.
    @ObservationIgnored private var checklistSync: Task<Void, Never>?
    /// Testi da tradurre raccolti per un attimo e mandati insieme (una card alla volta farebbe una richiesta ciascuna).
    @ObservationIgnored private var pendingTranslations: [String: String] = [:]
    @ObservationIgnored private var requestedTranslations: Set<String> = []
    @ObservationIgnored private var translationFlush: Task<Void, Never>?
    /// L'`Idempotency-Key` di un invio nuovo (seam per i test).
    @ObservationIgnored var makeRequestID: () -> String = { UUID().uuidString.lowercased() }

    /// Ogni quanto si chiede lo stato di un turno che va avanti senza stream (seam per i test).
    static var turnPollInterval: Duration = .seconds(2)
    /// Tentativi senza rete prima di dire che Aria non si raggiunge (~1 minuto con l'intervallo normale).
    static var turnPollPatience = 30
    static var checklistDebounce: Duration = .milliseconds(600)
    static var translationDebounce: Duration = .milliseconds(250)

    private static let styleKey = "aria.chat.style"
    private static let currentSessionKey = "aria.chat.current_session"

    init(backend: AriaBackend, context: String? = nil, remembersSession: Bool = false,
         progressStore: AriaTaskProgressStore? = nil) {
        self.backend = backend
        self.context = context
        self.remembersSession = remembersSession
        injectedProgressStore = progressStore
        style = UserDefaults.standard.string(forKey: Self.styleKey).flatMap(AriaChatStyle.init(rawValue:)) ?? .auto
        sessionId = (remembersSession ? UserDefaults.standard.string(forKey: Self.currentSessionKey) : nil) ?? AriaNanoID.make()
    }

    private var api: AriaChatAPI { AriaChatAPI(api: backend.api) }
    /// Le risposte dell'operatore vanno avanti sul server anche senza stream: Stop, riaggancio, spunte salvate.
    private var hasServerTurns: Bool { api.isOperator }

    /// Riprende la conversazione salvata all'avvio (se c'era).
    var hasRememberedSession: Bool {
        remembersSession && UserDefaults.standard.string(forKey: Self.currentSessionKey) == sessionId
    }

    /// Aggiorna conteggio, presenza e pausa in attesa dopo una modifica di `messages`. Ogni valore si riscrive solo se
    /// è cambiato: durante lo streaming cambia il testo dell'ultimo messaggio, non questi, e le viste che li leggono
    /// non vengono invalidate a ogni pezzo.
    private func refreshMessageSummary() {
        let count = messages.count
        if messageCount != count { messageCount = count }
        let nonEmpty = count > 0
        if hasMessages != nonEmpty { hasMessages = nonEmpty }
        let pause = messages.last(where: { $0.role == .assistant })?.interrupt
        if pendingInterrupt != pause { pendingInterrupt = pause }
    }

    /// Domanda guidata attiva: la più recente, a turno finito e non ancora risposta.
    var activeElicitation: (messageId: String, elicitation: AriaElicitation)? {
        guard !isStreaming, let last = messages.last, last.role == .assistant, last.finished,
              last.interrupt == nil, let question = last.elicitation,
              !answeredElicitations.contains(question.id) else { return nil }
        // Senza `work_orders` non si offre "report e ordine di lavoro" (il server lo rifiuterebbe).
        return (last.id, canFileWorkOrder ? question : question.withoutWorkOrderCloseout())
    }

    /// Domanda del Real-time Learning da porre (resolveActiveValidationRequest della web): quella riaperta
    /// dal chip, altrimenti quella dell'ultima risposta, finita e non ancora risposta. Una risposta ricaricata
    /// dallo storico non la ripropone da sola: resta a un tocco dal suo chip.
    var activeLearning: (messageId: String, request: AriaValidationRequest, manual: Bool)? {
        guard !isStreaming, learningOutcome == nil else { return nil }
        if let id = openedLearningId, let message = messages.first(where: { $0.id == id }),
           let request = message.validationRequest, canAnswerLearning(message) {
            return (id, request, true)
        }
        guard let last = messages.last(where: { $0.role == .assistant }), last.finished, last.interrupt == nil,
              !last.isHydrated, !declinedLearning.contains(last.id),
              let request = last.validationRequest, canAnswerLearning(last) else { return nil }
        return (last.id, request, false)
    }

    /// Il chip "Aria non è sicura" sotto una risposta: finché la domanda non ha avuto risposta.
    func canAnswerLearning(_ message: AriaAgentMessage) -> Bool {
        message.finished && message.validationRequest != nil
            && !answeredElicitations.contains("validation-\(message.id)")
            && learningOutcome?.id != "validation-\(message.id)"
    }

    /// La checklist che arriva nella stessa risposta della domanda: finché non è tutta spuntata
    /// la domanda (di solito "hai fatto tutto?") non si può ancora rispondere.
    var blockingTaskList: (messageId: String, list: AriaTaskList)? {
        guard let (messageId, _) = activeElicitation, let latest = latestTaskList, latest.messageId == messageId,
              latest.list.tasks.contains(where: { !isTaskChecked($0, in: messageId) }) else { return nil }
        return latest
    }

    /// Gli step di procedura della sessione, dal più recente (il "Task & Event Rail" della web):
    /// per ogni step solo l'ultima revisione, che è quella su cui si spunta.
    var sessionTaskLists: [(messageId: String, list: AriaTaskList)] {
        var seen = Set<String>()
        var result: [(messageId: String, list: AriaTaskList)] = []
        for message in messages.reversed() {
            guard let list = message.taskList, seen.insert("\(list.agent ?? ""):\(list.stepNumber)").inserted else { continue }
            result.append((message.id, list))
        }
        return result
    }

    /// Checklist più recente (per il contesto nelle istruzioni e il pulsante "Fine procedura").
    var latestTaskList: (messageId: String, list: AriaTaskList)? {
        for message in messages.reversed() {
            if let list = message.taskList { return (message.id, list) }
        }
        return nil
    }

    // MARK: - Invio

    /// Nuovo turno. `label` è il testo mostrato quando si chiama un tool diretto.
    /// `requestId`: la chiave di un messaggio che non era partito, per rimandarlo uguale (vedi `regenerate`).
    func send(_ text: String, toolCall: AriaToolCallRequest? = nil, requestId reused: String? = nil) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !isStreaming, pendingInterrupt == nil, !trimmed.isEmpty || toolCall != nil else { return }
        ensureProgressLoaded()
        // Un turno nuovo chiude la card "Aria ha imparato": la prossima risposta può avere la sua domanda.
        dismissLearningOutcome()
        openedLearningId = nil
        warmUsageConfig()

        let input = if let context, !didSendContext, toolCall == nil { "\(context)\n---\n\(trimmed)" } else { trimmed }
        messages.append(.user(trimmed))
        var reply = AriaAgentMessage.pendingAssistant()
        let requestId = reused ?? makeRequestID()
        reply.requestId = requestId
        messages.append(reply)
        rememberSession()

        let sessionId = self.sessionId
        let model = backend.api.config.model
        // Una chiamata diretta a un tool non porta modello, stile o istruzioni (sendQuick della web).
        let style = toolCall == nil ? self.style.rawValue : AriaChatStyle.auto.rawValue
        let instructions = toolCall == nil
            ? AriaInstructions.build(webSearch: webSearch, taskContext: taskContextSummary())
            : nil
        // Una chiamata diretta a un tool non può andare in background: resta legata alla richiesta.
        let background: Bool? = hasServerTurns && toolCall == nil ? true : nil
        // Il livello di sforzo parte solo coi messaggi normali (come la web): non con i tool diretti né con `resume`.
        let effort = toolCall == nil ? effortForTurn : nil
        run(into: reply.id, requestId: requestId, onSent: { [weak self] in
            if toolCall == nil { self?.didSendContext = true }
        }) { plantId, ctx in
            AriaResponsesRequest(input: input, plantId: plantId, sessionId: sessionId, companyId: ctx.companyId,
                                 background: background,
                                 model: toolCall == nil ? model : nil, style: style, locale: ctx.locale,
                                 instructions: instructions, toolCall: toolCall, effort: effort)
        }
    }

    /// Chiamata diretta a un tool "safe" (es. /diag). Quelli rischiosi passano da interrupt.
    func sendQuick(label: String, tool: String, args: [String: AriaJSON]) {
        send(label, toolCall: AriaToolCallRequest(toolName: tool, args: args))
    }

    /// Risponde alla pausa: la continuazione arriva nello stesso messaggio.
    func resume(_ decision: AriaResumeDecision) {
        guard !isStreaming,
              let index = messages.lastIndex(where: { $0.role == .assistant }),
              let interrupt = messages[index].interrupt else { return }
        messages[index].prepareForResume(decision.outcome)

        let messageId = messages[index].id
        let payload = decision.payload(for: interrupt)
        let sessionId = self.sessionId
        // Una ripresa è un turno nuovo: chiave nuova, e in background come l'invio.
        let background: Bool? = hasServerTurns ? true : nil
        run(into: messageId, requestId: makeRequestID(), restoreOnFailure: interrupt, onSent: {}) { plantId, ctx in
            AriaResponsesRequest(input: "", plantId: plantId, sessionId: sessionId, companyId: ctx.companyId,
                                 background: background, resume: payload)
        }
    }

    /// Ferma la risposta. Non è un errore: il messaggio resta com'è, finito.
    /// Per l'operatore chiudere lo stream non basta (la risposta va avanti sul server): si chiede lo Stop e si
    /// segue il turno finché non è più `running`. Di solito finisce `cancelled`; se aveva già finito si mostra com'è finito.
    func stop() {
        let turn = liveTurn
        streamTask?.cancel()
        guard hasServerTurns, let turn else { return }
        let api = self.api
        let sessionId = self.sessionId
        let known = turn.responseId
        Task {
            // Stop prima che il server abbia detto l'id: il turno, se è partito, lo dice la sessione.
            var found = known
            if found == nil { found = await runningTurnId() }
            guard let responseId = found else { return }
            try? await api.cancelTurn(responseId, sessionId: sessionId)
            // Nel frattempo si è cambiata conversazione o è partito un altro messaggio: quello che si vede resta.
            if case .ended(let status) = await follow(responseId), status != .cancelled,
               sessionId == self.sessionId, !isStreaming {
                await refreshTranscript(endedAs: status)
            }
        }
    }

    /// Si lascia la conversazione: lo stream si chiude qui, la risposta sul server no (finisce e resta salvata).
    /// Il turno vecchio smette subito di toccare lo stato della chat.
    private func detach() {
        streamTask?.cancel()
        streamTask = nil
        turnToken = nil
        liveTurn = nil
        isStreaming = false
    }

    /// Rigenera: rimanda la domanda precedente come nuovo turno (come la web).
    /// Una risposta che non è partita per la rete si rimanda con la stessa Idempotency-Key: se il server l'aveva
    /// accettata risponde `turn_already_started` e ci si riaggancia, invece di farla rispondere due volte.
    func regenerate(_ messageId: String) {
        guard let index = messages.firstIndex(where: { $0.id == messageId }),
              let question = messages[..<index].last(where: { $0.role == .user })?.text else { return }
        send(question, requestId: messages[index].errorIsOffline ? messages[index].requestId : nil)
    }

    // MARK: - Piani di riassegnazione

    func reassignmentPlan(messageId: String, artifact: AriaArtifact) -> AriaReassignmentPlanViewModel {
        let key = "\(messageId)#\(artifact.id)"
        if let model = reassignmentPlans[key] { return model }
        let model = AriaReassignmentPlanViewModel(plan: AriaReassignmentPlan(data: artifact.data), backend: backend)
        reassignmentPlans[key] = model
        return model
    }

    // MARK: - Nuova conversazione / storico

    func newConversation() {
        detach()
        sessionId = AriaNanoID.make()
        messages = []
        reassignmentPlans = [:]
        contextItems = []
        resetTaskProgress()
        // Una conversazione nuova non ha niente di salvato da leggere.
        progressLoadedSession = sessionId
        answeredElicitations = []
        learningOutcome = nil
        openedLearningId = nil
        declinedLearning = []
        didSendContext = false
        lastError = nil
        resetSessionTools()
        resetEffort()
        serverHoldsSession = false
        if remembersSession { UserDefaults.standard.removeObject(forKey: Self.currentSessionKey) }
    }

    /// Contatore del contesto e closeout valgono per una sessione: con un'altra si richiedono.
    private func resetSessionTools() {
        contextUsage = nil
        closeoutUnavailable = false
    }

    /// Apre una conversazione salvata: messaggi e, se c'è, la pausa in attesa.
    /// `forgetIfMissing`: una sessione che il server non conosce più (404) si dimentica senza errore.
    func open(sessionId: String, forgetIfMissing: Bool = false) async {
        detach()
        self.sessionId = sessionId
        messages = []
        reassignmentPlans = [:]
        contextItems = []
        resetSessionTools()
        resetTaskProgress()
        loadTaskProgress()
        answeredElicitations = []
        learningOutcome = nil
        openedLearningId = nil
        declinedLearning = []
        didSendContext = true
        lastError = nil
        resetEffort()
        serverHoldsSession = true
        awaitingSavedEffort = true
        warmUsageConfig()
        isLoadingHistory = true
        defer { isLoadingHistory = false }
        // Lo stato della sessione non dipende dal transcript: parte insieme e si applica dopo, a transcript a schermo.
        async let sessionState = fetchSessionState(of: sessionId)
        do {
            try await loadTranscript()
            rememberSession()
        } catch AriaError.http(status: 404, _) where forgetIfMissing {
            newConversation()
            return
        } catch {
            handle(error)
            return
        }
        if hasServerTurns {
            await applySessionState(await sessionState, requested: sessionId)
        } else {
            // Gli altri account hanno solo il livello da leggere: non si aspetta, il transcript è già a schermo.
            let opened = sessionId
            Task { [weak self] in await self?.loadSavedEffort(of: opened) }
        }
    }

    /// Messaggi della sessione e, se c'è, la pausa in attesa.
    private func loadTranscript() async throws {
        let api = self.api
        let sessionId = self.sessionId
        // La pausa in attesa non dipende dai messaggi: le due richieste partono insieme.
        async let pending = api.pendingInterrupt(sessionId: sessionId)
        var restored = try await api.messages(sessionId: sessionId).map(AriaAgentMessage.init(persisted:))
        // Le domande già superate da un turno successivo non vanno riproposte.
        for (i, message) in restored.enumerated() where i < restored.count - 1 {
            if let id = message.elicitation?.id { answeredElicitations.insert(id) }
        }
        if let pause = await pending {
            if let i = restored.lastIndex(where: { $0.role == .assistant }) {
                restored[i].interrupt = pause
                restored[i].finished = true
            } else {
                var synthetic = AriaAgentMessage(id: "pending-\(pause.interruptId)", role: .assistant)
                synthetic.interrupt = pause
                restored.append(synthetic)
            }
        }
        messages = restored
        restoreTaskLists()
    }

    /// Spunte salvate sul server e turno ancora aperto: l'app chiusa a metà risposta la ritrova, e la sessione
    /// aperta su un altro telefono ha le stesse spunte. Una sessione mai partita (404) non ha niente da dire.
    /// Solo l'operatore (gli altri account leggono il livello salvato a parte, senza aspettare: `loadSavedEffort`).
    private func applySessionState(_ state: AriaChatSessionState?, requested: String) async {
        guard let state, requested == sessionId else { return }
        restoreEffort(state.effort)
        guard hasServerTurns else { return }
        if let checked = state.checklist?.checked { applyServerChecklist(checked) }
        // `paused` lo ha già mostrato la pausa in attesa del transcript.
        guard let active = state.activeTurn, active.status == .running, !isStreaming else { return }
        let reply = AriaAgentMessage.pendingAssistant()
        messages.append(reply)
        isStreaming = true
        liveTurn = (active.responseId, reply.id)
        let token = UUID()
        turnToken = token
        streamTask = Task(name: "aria.chat.reattach") {
            await settle(await follow(active.responseId), messageId: reply.id, fallback: AriaError.serverOffline)
            endTurn(reply.id, token: token)
        }
    }

    /// La lettura dello stato (spunte e turno aperto): fallita o vuota (404, sessione mai partita) non è un errore.
    /// Solo l'operatore (gli altri leggono il livello a parte, vedi `loadSavedEffort`): per loro non parte nessuna richiesta.
    private func fetchSessionState(of sessionId: String) async -> AriaChatSessionState? {
        guard hasServerTurns else { return nil }
        return try? await api.sessionState(sessionId: sessionId)
    }

    /// Riprende l'ultima conversazione all'avvio, se l'app ne ricorda una.
    func restoreIfNeeded() async {
        guard hasRememberedSession, messages.isEmpty, !isLoadingHistory else { return }
        await open(sessionId: sessionId, forgetIfMissing: true)
    }

    private func rememberSession() {
        guard remembersSession else { return }
        UserDefaults.standard.set(sessionId, forKey: Self.currentSessionKey)
    }

    // MARK: - Feedback

    func vote(_ messageId: String, _ vote: AriaAgentMessage.Vote, note: String? = nil) {
        guard let index = messages.firstIndex(where: { $0.id == messageId }) else { return }
        let previous = messages[index].vote
        // Stesso pollice di nuovo = ritiro (aggiornamento ottimistico, poi decide il server).
        messages[index].vote = previous == vote && note == nil ? nil : vote
        let answer = messages[index].displayText
        let question = messages[..<index].last(where: { $0.role == .user })?.text
        let sessionId = self.sessionId
        Task {
            do {
                let result = try await api.answerFeedback(sessionId: sessionId, vote: vote.rawValue, messageId: messageId,
                                                          note: note, answer: answer, question: question)
                update(messageId) { $0.vote = result.vote.flatMap(AriaAgentMessage.Vote.init(rawValue:)) }
                if result.learned == true { notice = String(localized: "Thanks — Aria learned from your feedback.") }
            } catch {
                update(messageId) { $0.vote = previous }
                handle(error)
            }
        }
    }

    /// La scelta sulla card "Aria dovrebbe ricordarlo?". `accept` non salva: manda il fatto (con l'eventuale
    /// `content` riscritto) agli amministratori, e resta in attesa. `reject` lo scarta.
    func confirmMemory(_ proposal: AriaMemoryProposal, in messageId: String, accept: Bool, content: String? = nil) {
        guard let companyId = backend.activeCompanyId else { return }
        update(messageId) { $0.memoryProposals.removeAll { $0.factId == proposal.factId } }
        let content = content == proposal.content ? nil : content
        Task {
            do {
                try await api.confirmMemory(companyId: companyId, factId: proposal.factId, accept: accept, content: content)
                // `accept` lascia il fatto in attesa di un amministratore: "inviato", mai "salvato".
                notice = accept ? String(localized: "Sent for review — an admin will check it.") : nil
            } catch AriaError.http(let status, _) where status == 404 {
                // Il fatto non c'è più: la card resta tolta.
            } catch AriaError.http(let status, let message) where status == 409 {
                // Già deciso, cambiato nel frattempo o in contrasto con quello che Aria sa per certo.
                lastError = message
            } catch {
                if backend.markUnavailable(.memoryConfirm, ifRefused: error) { return }
                update(messageId) { $0.memoryProposals.append(proposal) }
                handle(error)
            }
        }
    }

    // MARK: - Fatti nella lingua dell'operatore

    /// La chiave di un fatto mostrato: il suo id, altrimenti il testo.
    static func factTranslationKey(id: String?, text: String) -> String { id ?? "text:\(text)" }

    /// Il testo da mostrare: la traduzione se c'è, altrimenti l'originale.
    func translated(_ text: String, id: String?) -> String {
        factTranslations[Self.factTranslationKey(id: id, text: text)] ?? text
    }

    /// Le card chiedono la traduzione quando compaiono (`.task`): si raccolgono per un attimo e partono
    /// in un solo lotto. Ogni testo si chiede una volta.
    func requestTranslations(_ facts: [(id: String?, text: String)]) {
        guard backend.isAvailable(.factTranslation), let companyId = backend.activeCompanyId else { return }
        for fact in facts {
            let key = Self.factTranslationKey(id: fact.id, text: fact.text)
            guard requestedTranslations.insert(key).inserted else { continue }
            pendingTranslations[key] = fact.text
        }
        guard !pendingTranslations.isEmpty, translationFlush == nil else { return }
        let api = self.api
        let locale = backend.api.context.locale
        translationFlush = Task {
            try? await Task.sleep(for: Self.translationDebounce)
            let batch = pendingTranslations
            pendingTranslations = [:]
            translationFlush = nil
            do {
                let translations = try await api.translateFacts(companyId: companyId, locale: locale, batch)
                factTranslations.merge(translations) { _, new in new }
            } catch {
                backend.markUnavailable(.factTranslation, ifRefused: error)
            }
        }
    }

    // MARK: - Contesto della sessione

    /// Il contatore del menu "···". Una chat ancora vuota non ha niente da contare.
    func loadContextUsage() async {
        guard backend.isAvailable(.contextMeter), !messages.isEmpty else { return }
        let sessionId = self.sessionId
        do {
            let usage = try await api.contextUsage(sessionId: sessionId)
            if sessionId == self.sessionId { contextUsage = usage }
        } catch {
            if backend.markUnavailable(.contextMeter, ifRefused: error), sessionId == self.sessionId { contextUsage = nil }
        }
    }

    /// "Fai spazio": i turni più vecchi diventano un riassunto per il modello; la conversazione resta intera.
    func compactContext() async {
        guard contextUsage?.canCompact == true, compactingSession == nil else { return }
        let sessionId = self.sessionId
        compactingSession = sessionId
        defer { compactingSession = nil }
        do {
            let usage = try await api.compactContext(sessionId: sessionId)
            guard sessionId == self.sessionId else { return }
            contextUsage = usage
            // 404: la sessione non è (più) dell'operatore, niente è stato compattato.
            if usage != nil { notice = String(localized: "Made room — older messages are now summarized for Aria.") }
        } catch {
            // L'esito di un'altra conversazione non si mostra in questa.
            guard sessionId == self.sessionId else { return }
            if backend.markUnavailable(.contextMeter, ifRefused: error) { contextUsage = nil; return }
            handle(error)
        }
    }

    // MARK: - Procedura

    func isTaskChecked(_ task: AriaTaskList.Task, in messageId: String) -> Bool {
        checkedTasks.contains(taskKey(task, in: messageId))
    }

    func toggleTask(_ task: AriaTaskList.Task, in messageId: String) {
        ensureProgressLoaded()
        let key = taskKey(task, in: messageId)
        if checkedTasks.contains(key) { checkedTasks.remove(key) } else { checkedTasks.insert(key) }
    }

    func taskMark(_ task: AriaTaskList.Task, in messageId: String) -> String? {
        taskMarks[taskKey(task, in: messageId)]
    }

    /// Chiave del task che non dipende dall'id del messaggio: in streaming è un UUID, ricaricato dal
    /// server diventa "db-…", e la spunta deve ritrovarsi. È quella del server, `{response_id}:{task id}`,
    /// quando si sa quale risposta ha portato la checklist; altrimenti step e revisione (solo sul telefono).
    private func taskKey(_ task: AriaTaskList.Task, in messageId: String) -> String {
        guard let message = messages.last(where: { $0.id == messageId }), let list = message.taskList else {
            return "\(messageId):\(task.id)"
        }
        if let responseId = message.taskListResponseId { return "\(responseId):\(task.id)" }
        return "\(list.agent ?? ""):\(list.stepNumber):r\(list.revision ?? 0):\(task.id)"
    }

    // MARK: Spunte salvate

    /// Svuota la memoria senza toccare il salvataggio: la conversazione resta riapribile dallo storico.
    private func resetTaskProgress() {
        isRestoringProgress = true
        checkedTasks = []
        taskMarks = [:]
        isRestoringProgress = false
    }

    /// Le spunte salvate si leggono alla prima necessità (primo messaggio, spunta, conversazione aperta), non quando
    /// nasce la chat: all'avvio non si apre l'archivio SwiftData.
    private func ensureProgressLoaded() {
        guard progressLoadedSession != sessionId else { return }
        loadTaskProgress()
    }

    private func loadTaskProgress() {
        progressLoadedSession = sessionId
        guard remembersSession, let saved = progressStore.load(sessionId: sessionId) else { return }
        isRestoringProgress = true
        checkedTasks = saved.checked
        taskMarks = saved.marks
        isRestoringProgress = false
    }

    private func saveTaskProgress() {
        guard remembersSession, !isRestoringProgress else { return }
        progressStore.save(.init(checked: checkedTasks, marks: taskMarks), sessionId: sessionId)
    }

    /// Le spunte della sessione sul server (PUT …/checklist sostituisce tutta la mappa): solo quelle spuntate
    /// e nella forma del server. Se non parte (rete) restano sul telefono e ripartono alla prossima spunta.
    private func scheduleChecklistSync() {
        guard hasServerTurns, !isRestoringProgress else { return }
        checklistSync?.cancel()
        let keys = checkedTasks.filter(AriaChecklist.isServerKey).sorted().prefix(AriaChecklist.maxKeys)
        let api = self.api
        let sessionId = self.sessionId
        checklistSync = Task {
            do { try await Task.sleep(for: Self.checklistDebounce) } catch { return }
            try? await api.saveChecklist(keys, sessionId: sessionId)
        }
    }

    /// Le spunte del server vincono; quelle che il server non tiene (chiavi del solo telefono) restano.
    private func applyServerChecklist(_ checked: Set<String>) {
        isRestoringProgress = true
        checkedTasks = checked.union(checkedTasks.filter { !AriaChecklist.isServerKey($0) })
        isRestoringProgress = false
        saveTaskProgress()
    }

    // MARK: Checklist salvate

    /// La checklist arrivata in un turno si tiene sul dispositivo: lo storico del server non la riporta.
    private func saveTaskList(of messageId: String) {
        guard remembersSession, let message = messages.first(where: { $0.id == messageId }),
              let list = message.taskList, let index = assistantIndex(of: messageId) else { return }
        progressStore.saveTaskList(list, sessionId: sessionId, responseId: message.responseId, assistantIndex: index)
    }

    /// Rimette le checklist salvate sulle risposte ricaricate dal server: per id della risposta, altrimenti
    /// per posizione. Una checklist che il server rimandasse da sé ha la precedenza.
    private func restoreTaskLists() {
        guard remembersSession else { return }
        let saved = progressStore.taskLists(sessionId: sessionId)
        guard !saved.isEmpty else { return }
        let assistants = messages.indices.filter { messages[$0].role == .assistant }
        for entry in saved {
            let byResponse = entry.responseId.flatMap { id in assistants.first { messages[$0].responseId == id } }
            // Per posizione solo se un id non c'è: due id diversi sono due risposte diverse.
            let byPosition = assistants.indices.contains(entry.assistantIndex) ? assistants[entry.assistantIndex] : nil
            let positional = byPosition.flatMap { entry.responseId == nil || messages[$0].responseId == nil ? $0 : nil }
            guard let i = byResponse ?? positional, messages[i].taskList == nil else { continue }
            messages[i].taskList = entry.list
            messages[i].taskListResponseId = messages[i].responseId
        }
    }

    /// Posizione del messaggio tra le risposte di Aria della conversazione.
    private func assistantIndex(of messageId: String) -> Int? {
        messages.filter { $0.role == .assistant }.firstIndex { $0.id == messageId }
    }

    /// Chiede aiuto su un task: messaggio in inglese esatto (lo riconosce il backend) + segnale di feedback.
    func assist(_ action: AriaStepAssist, task: AriaTaskList.Task, list: AriaTaskList, in messageId: String, custom: String? = nil) {
        let head = "\(list.label), task \(task.index) (\"\(task.text)\")"
        let message = switch action {
        case .unclear: "\(head): I don't understand this step. Explain it in more detail before we continue."
        case .modify: "\(head): I need to change how this is done. Propose an adjusted version of this step."
        case .failed: "\(head): this step FAILED. Do not move on to the next step — help me work out what went wrong and give me a corrected version of this step."
        case .ask: "\(head): \(custom ?? "")"
        }
        if action != .ask {
            ensureProgressLoaded()
            let key = taskKey(task, in: messageId)
            checkedTasks.remove(key)
            taskMarks[key] = action.rawValue
        }
        let sessionId = self.sessionId
        let api = self.api
        Task { await api.stepFeedback(sessionId: sessionId, action: action == .ask ? "custom" : action.rawValue,
                                      taskList: list, task: task.text) }
        send(message)
    }

    func endProcedure() {
        send("End the procedure")
    }

    /// `Step 2 "Title": completed [1,3], pending [2].` (buildTaskContextSummary della web).
    private func taskContextSummary() -> String? {
        guard let (messageId, list) = latestTaskList else { return nil }
        var completed: [Int] = []
        var pending: [Int] = []
        for task in list.tasks {
            if isTaskChecked(task, in: messageId) { completed.append(task.index) } else { pending.append(task.index) }
        }
        func format(_ indices: [Int]) -> String { indices.isEmpty ? "none" : indices.map(String.init).joined(separator: ",") }
        let title = list.stepTitle.replacingOccurrences(of: "\"", with: "'")
        return "\(list.label) \"\(title)\": completed [\(format(completed))], pending [\(format(pending))]."
    }

    // MARK: - Domande guidate

    /// Invio delle risposte: turno di chat, oppure review + closeout per quella di fine sessione.
    func answer(_ elicitation: AriaElicitation, text: String, details: [AriaElicitationAnswer]) {
        answeredElicitations.insert(elicitation.id)
        let sessionId = self.sessionId
        let api = self.api

        if elicitation.submit == "review" {
            Task {
                if let review = AriaReviewPayload(details) {
                    do {
                        try await api.review(sessionId: sessionId, outcome: review.outcome, rating: review.rating, issues: review.issues)
                        notice = String(localized: "Review saved.")
                    } catch {
                        // Un rifiuto con le sue parole (stop al tetto di spesa, blocco): le dice lui, non "non salvata".
                        if backend.refusalText(for: error) != nil {
                            handle(error)
                        } else {
                            lastError = String(localized: "Could not save the review.")
                        }
                    }
                }
                if canCloseOut, let choice = AriaCloseoutChoice(details) { pendingCloseout = choice }
            }
            return
        }

        let learning = details.filter { $0.file == "learning" }
        Task {
            if !learning.isEmpty { await api.learning(sessionId: sessionId, answers: learning) }
            if !text.isEmpty { send(text) }
        }
    }

    // MARK: - Real-time Learning

    /// "Non ora" dalla Dynamic Island: la domanda non si apre, resta a un tocco dal chip della risposta.
    func declineLearning(_ messageId: String) {
        declinedLearning.insert(messageId)
    }

    /// Riapre dal chip la domanda di una risposta precedente.
    func openLearning(_ messageId: String) {
        guard let message = messages.first(where: { $0.id == messageId }), canAnswerLearning(message) else { return }
        dismissLearningOutcome()
        openedLearningId = messageId
        learningReveal += 1
    }

    /// Risposta al Real-time Learning: chiarisce un dubbio e diventa conoscenza dello stabilimento.
    /// Non entra nella conversazione (niente turno, niente risposta), così la procedura non si interrompe.
    /// Segnata come risposta solo a salvataggio riuscito: se fallisce, la domanda torna per riprovare.
    func answerLearning(messageId: String, request: AriaValidationRequest, feedback: String) {
        let id = "validation-\(messageId)"
        guard let message = messages.first(where: { $0.id == messageId }) else { return }
        guard let companyId = backend.activeCompanyId, let plantId = backend.activePlantId else {
            lastError = String(localized: "Select a site before answering — this is saved to the site's knowledge.")
            return
        }
        let feedback = feedback.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !feedback.isEmpty else { return }
        let outcome = AriaLearningOutcome(id: id, question: request.question, answer: message.text)
        learningOutcome = outcome
        let sessionId = self.sessionId
        let api = self.api
        Task {
            do {
                let response = try await api.submitValidation(companyId: companyId, plantId: plantId, sessionId: sessionId,
                                                              question: request.question, answer: message.text,
                                                              feedback: feedback)
                answeredElicitations.insert(id)
                if openedLearningId == messageId { openedLearningId = nil }
                // Nel frattempo è partito un turno nuovo: la card non serve più.
                guard learningOutcome?.id == id else { return }
                learningOutcome?.response = response
            } catch {
                if learningOutcome?.id == id { learningOutcome = nil }
                if backend.refusalText(for: error) != nil {
                    handle(error)
                } else {
                    lastError = String(localized: "Could not save to Aria's learned knowledge.")
                    backend.handle(error)
                }
            }
        }
    }

    func dismissLearningOutcome() {
        guard learningOutcome?.isSaving != true else { return }
        learningOutcome = nil
    }

    /// "Notifica": manda i fatti ancora in proposta agli amministratori perché li validino.
    /// Restano in attesa: li approva solo un amministratore.
    func notifyLearning(_ factIds: [String]) async -> Bool {
        guard let companyId = backend.activeCompanyId, !factIds.isEmpty else { return false }
        do {
            for factId in factIds {
                try await api.confirmMemory(companyId: companyId, factId: factId, accept: true)
            }
            notice = String(localized: "Sent for validation — an admin will review it.")
            return true
        } catch AriaError.http(let status, let message) where status == 409 {
            // Già deciso o cambiato nel frattempo: lo dice il server.
            lastError = message
            return false
        } catch {
            // Backend senza la rotta per l'operatore: "Notify" sparisce, riprovare non servirebbe.
            if backend.markUnavailable(.memoryConfirm, ifRefused: error) { return false }
            if backend.refusalText(for: error) != nil {
                handle(error)
                return false
            }
            lastError = String(localized: "Could not send it for validation.")
            return false
        }
    }

    // MARK: - Closeout e report

    /// Closeout, report e .docx si offrono solo se il server li ha e questa chat ha una procedura da chiudere.
    var canCloseOut: Bool { backend.isAvailable(.closeout) && !closeoutUnavailable }
    var canDownloadReport: Bool { backend.isAvailable(.report) && !closeoutUnavailable && hasMessages }

    /// Le card dei fatti da imparare si mostrano finché il server accetta la decisione.
    var canConfirmMemory: Bool { backend.isAvailable(.memoryConfirm) }
    /// Accesso col link: closeout con i limiti dell'operatore.
    var isOperator: Bool { api.isOperator }
    /// I limiti dell'operatore nella chiusura (solo sé stesso come assegnatario, niente conflitti da spostare):
    /// valgono finché la sessione non segue il ruolo, poi la chiusura è quella della web.
    var hasOperatorLimits: Bool { isOperator && !backend.rights.followsRole }
    /// Il ruolo ha la sezione `work_orders`: solo allora la chiusura può aprire un ordine di lavoro.
    var canFileWorkOrder: Bool { backend.rights.has(.workOrders) }
    /// L'operatore collegato: l'unico assegnatario che può scegliere nel closeout.
    var operatorId: String? { backend.mobileAccount?.id }

    func closeout(_ request: AriaCloseoutRequest) async throws -> AriaCloseoutResult {
        guard let companyId = backend.activeCompanyId else { throw AriaError.missingCompany }
        do {
            return try await api.closeout(companyId: companyId, sessionId: sessionId, request, operatorId: operatorId,
                                          followsRole: backend.rights.followsRole)
        } catch {
            noteSessionToolFailure(error, feature: .closeout)
            throw error
        }
    }

    /// Solo il report, senza ordine: va sulla sessione di chat.
    func archiveReport() async throws -> AriaReportArchive {
        guard let companyId = backend.activeCompanyId else { throw AriaError.missingCompany }
        do {
            return try await api.archiveReport(companyId: companyId, sessionId: sessionId)
        } catch {
            noteSessionToolFailure(error, feature: .report)
            throw error
        }
    }

    /// Il report in Word, nella lingua dell'app, pronto da condividere.
    func reportDocument() async throws -> AriaReportFile {
        guard let companyId = backend.activeCompanyId else { throw AriaError.missingCompany }
        do {
            return try await api.reportDocument(companyId: companyId, sessionId: sessionId,
                                                locale: backend.api.context.locale)
        } catch {
            noteSessionToolFailure(error, feature: .report)
            throw error
        }
    }

    /// 404 = la chat non ha una procedura da chiudere (`No session record`) o non è dell'operatore
    /// (`Session not found`): l'azione sparisce per questa chat. 403 `operation_forbidden`: per tutte.
    private func noteSessionToolFailure(_ error: any Error, feature: AriaServerFeature) {
        if backend.markUnavailable(feature, ifRefused: error) { return }
        if case AriaError.http(404, _)? = error as? AriaError { closeoutUnavailable = true }
    }

    /// Dopo l'archiviazione, un messaggio locale con l'esito (come la web).
    func appendCloseoutSummary(_ result: AriaCloseoutResult) {
        var lines: [String] = []
        if let title = result.workOrderTitle ?? result.aria?.title { lines.append("**\(title)**") }
        if let aria = result.aria, aria.status == "created" {
            let id = aria.id?.value ?? result.workOrderId ?? ""
            lines.append("ARIA: [WO \(id)](/work-orders?selected=\(id))" + (result.workOrderStatus.map { " · `\($0)`" } ?? ""))
        }
        if let mx = result.maintainx {
            switch mx.status {
            case "created": lines.append("MaintainX: " + (mx.url.map { "[\(String(localized: "Open in MaintainX"))](\($0))" } ?? "✓"))
            case "failed": lines.append("MaintainX: \(mx.error ?? String(localized: "not written"))")
            default: break
            }
        }
        guard !lines.isEmpty else { return }
        messages.append(AriaAgentMessage(id: UUID().uuidString, role: .assistant, text: lines.joined(separator: "\n")))
    }

    // MARK: - Stream

    private func run(into messageId: String, requestId: String, restoreOnFailure interrupt: AriaInterrupt? = nil,
                     onSent: @escaping () -> Void,
                     makeRequest: @escaping @Sendable (_ plantId: String, _ ctx: AriaContext.Snapshot) -> AriaResponsesRequest) {
        isStreaming = true
        lastError = nil
        let token = UUID()
        turnToken = token
        streamTask = Task(name: "aria.chat.turn") {
            let endedEarly = await turn(into: messageId, requestId: requestId, restoreOnFailure: interrupt,
                                        onSent: onSent, makeRequest: makeRequest)
            endTurn(messageId, token: token, endedEarly: endedEarly)
        }
    }

    /// Il turno di prima, chiuso da una conversazione cambiata nel frattempo, non tocca quello nuovo.
    @ObservationIgnored private var turnToken: UUID?

    /// `endedEarly`: il turno non è finito con il suo evento di fine (Stop, stream chiuso prima): il costo della risposta
    /// può non essere arrivato, e si va a leggerlo dal messaggio salvato.
    private func endTurn(_ messageId: String, token: UUID, endedEarly: Bool = false) {
        // Il saldo si rilegge dopo ogni risposta, comunque sia finita (anche 402, Stop, conversazione cambiata).
        backend.usage.replyEnded()
        guard turnToken == token else { return }
        isStreaming = false
        streamTask = nil
        liveTurn = nil
        turnToken = nil
        saveTaskList(of: messageId)
        if endedEarly { backfillTurnUsage(of: messageId) }
    }

    /// Lo stream di un turno. Per l'operatore anche quello che serve quando non basta: lo stream che cade
    /// (la risposta va avanti sul server e la si segue) e i 409 del server sui turni.
    /// `requestId` è l'`Idempotency-Key` dell'invio; l'id della risposta lo dice il server (`.created`).
    private func turn(into messageId: String, requestId first: String, restoreOnFailure interrupt: AriaInterrupt?,
                      onSent: @escaping () -> Void,
                      makeRequest: @escaping @Sendable (_ plantId: String, _ ctx: AriaContext.Snapshot) -> AriaResponsesRequest) async -> Bool {
        let api = backend.api
        var requestId = first
        for attempt in 0..<3 {
            if hasServerTurns { liveTurn = (nil, messageId) }
            let playback = StreamPlayback()
            let player = Task { await playback.play { show($0, in: messageId) } }
            defer {
                player.cancel()
                playback.stop()
            }
            // Il turno ha un'Idempotency-Key e va avanti sul server: solo allora c'è qualcosa da seguire.
            var background = false
            var streamStarted = false
            do {
                let ctx = await api.context.snapshot()
                guard let plantId = ctx.plantId, !plantId.isEmpty else { throw AriaError.missingPlant }
                onSent()
                var ended = false
                let request = makeRequest(plantId, ctx)
                background = request.background == true
                for try await event in api.stream(request, idempotencyKey: background ? requestId : nil) {
                    if event.endsTurn { ended = true }
                    // Il server ha accettato il messaggio: ha la conversazione, e il livello si salva subito.
                    streamStarted = true
                    serverHoldsSession = true
                    // Il turno è accettato: da qui lo si può seguire o fermare anche se lo stream cade.
                    if background, case .created(let id) = event, !id.isEmpty { liveTurn = (id, messageId) }
                    show(playback.push(event), in: messageId)
                }
                // La rete ha finito, ma un pezzo lungo può essere ancora a metà: esce fino in fondo.
                player.cancel()
                while !playback.isEmpty {
                    show(playback.tick(), in: messageId)
                    if !playback.isEmpty { try await Task.sleep(for: StreamPlayback.tick) }
                }
                if background, !ended {
                    // Lo stream si è chiuso prima della fine (un proxy, la rete): la risposta va avanti sul server.
                    await settle(await followAccepted(liveTurn?.responseId), messageId: messageId,
                                 fallback: AriaError.serverOffline)
                } else {
                    update(messageId) { $0.finished = true }
                }
                return !ended
            } catch AriaError.turnConflict(let conflict) where hasServerTurns && attempt < 2 {
                switch conflict.code {
                case .responseIdTaken, .idempotencyConflict:
                    requestId = makeRequestID()
                case .turnAlreadyStarted:
                    // Già accettato (rimandato dopo una caduta di rete): ci si riaggancia, non lo si rimanda.
                    if let responseId = conflict.responseId { liveTurn = (responseId, messageId) }
                    let outcome = await followAccepted(conflict.responseId)
                    // Finito senza una risposta intera: si chiede di nuovo, con una Idempotency-Key nuova.
                    guard case .ended(let status) = outcome, status.isOver else {
                        await settle(outcome, messageId: messageId, fallback: AriaError.turnConflict(conflict))
                        return false
                    }
                    requestId = makeRequestID()
                case .turnInProgress:
                    // Risponde ancora un altro messaggio (un altro telefono, o l'app chiusa a metà): si aspetta che
                    // finisca e lo si mostra, poi si manda questo con lo stesso id (il server non l'aveva accettato).
                    if let other = conflict.responseId, case .cancelled = await follow(other) {
                        update(messageId) { $0.finished = true }
                        return false
                    }
                    await refreshTranscript(keepingTail: messageId)
                case .turnNotRunning:
                    fail(messageId, error: AriaError.turnConflict(conflict), restoring: interrupt)
                    return false
                }
                update(messageId) { $0.requestId = requestId; $0.responseId = nil }
            } catch {
                // Fermata o errore: quello che è già arrivato si mostra subito, tutto.
                show(playback.drain(), in: messageId)
                var endedEarly = true
                if Task.isCancelled || error is CancellationError || (error as? URLError)?.code == .cancelled {
                    update(messageId) { $0.finished = true }
                } else if background, Self.isConnectionDrop(error), let live = liveTurn {
                    // Lo stream è caduto (rete, app in background): la risposta va avanti sul server e la si segue.
                    // Se il server non aveva detto l'id, lo dice la sessione (`active_turn`); se non c'è, il messaggio
                    // non era arrivato (o era già finito): l'errore resta e "riprova" rimanda con la stessa chiave.
                    await settle(await followAccepted(live.responseId), messageId: messageId, fallback: error,
                                 restoring: interrupt)
                } else {
                    fail(messageId, error: error, restoring: interrupt)
                    // Un errore prima di ogni evento (402, HTTP) non ha niente da recuperare; dopo uno stream partito sì.
                    endedEarly = streamStarted
                }
                return endedEarly
            }
        }
        return false
    }

    /// La risposta finisce con un errore (la pausa di una ripresa fallita torna, così si può riprovare).
    private func fail(_ messageId: String, error: any Error, restoring interrupt: AriaInterrupt?) {
        // Stop al tetto di spesa, blocco di fine prova, spazio pieno: il testo lo dà il backend con quello che sa di
        // crediti e prova, e riprovare subito darebbe lo stesso rifiuto.
        let refusalText = backend.refusalText(for: error)
        update(messageId) { m in
            m.finished = true
            m.errorIsOffline = AriaHTTP.isOffline(error)
            if refusalText != nil { m.errorIsFinal = true }
            m.error = m.errorIsOffline ? AriaError.serverOffline.localizedDescription
                                       : (refusalText ?? error.localizedDescription)
            if let interrupt {
                m.interrupt = interrupt
                m.interruptOutcome = nil
            }
        }
        // Il rifiuto sta già sulla risposta: nessun avviso in più, e mai l'errore globale.
        if refusalText != nil {
            noteRefusal(error)
            return
        }
        handle(error)
    }

    // MARK: - Turni sul server (operatore)

    private enum TurnOutcome {
        case ended(AriaTurn.Status)
        /// Il server non conosce il turno: il messaggio non era arrivato.
        case notFound
        case unreachable(any Error)
        /// Fermato qui (Stop, conversazione cambiata).
        case cancelled
    }

    /// Il turno che sta rispondendo nella sessione (`active_turn`), se c'è: lo si cerca quando il server non ha
    /// fatto in tempo a dire l'id della risposta.
    private func runningTurnId() async -> String? {
        guard let state = try? await api.sessionState(sessionId: sessionId),
              let active = state.activeTurn, active.status == .running else { return nil }
        return active.responseId
    }

    /// Come `follow`, per un turno di cui si può non sapere ancora l'id.
    private func followAccepted(_ responseId: String?) async -> TurnOutcome {
        if let responseId { return await follow(responseId) }
        do {
            let state = try await api.sessionState(sessionId: sessionId)
            guard let active = state.activeTurn, active.status == .running else { return .notFound }
            if let live = liveTurn { liveTurn = (active.responseId, live.messageId) }
            return await follow(active.responseId)
        } catch AriaError.http(status: 404, _) {
            return .notFound
        } catch {
            // Stop (o conversazione cambiata) a metà lettura: non è un errore.
            if Task.isCancelled || error is CancellationError || (error as? URLError)?.code == .cancelled { return .cancelled }
            return .unreachable(error)
        }
    }

    /// Segue un turno che va avanti senza stream: ne chiede lo stato finché resta `running`.
    /// Senza rete riprova per un po' (`turnPollPatience`) prima di arrendersi.
    private func follow(_ responseId: String) async -> TurnOutcome {
        let api = self.api
        let sessionId = self.sessionId
        var failures = 0
        while !Task.isCancelled {
            do {
                let turn = try await api.turn(responseId, sessionId: sessionId)
                guard turn.status == .running else { return .ended(turn.status) }
                failures = 0
            } catch AriaError.http(status: 404, _) {
                return .notFound
            } catch {
                if Task.isCancelled { break }
                failures += 1
                guard Self.isConnectionDrop(error), failures < Self.turnPollPatience else { return .unreachable(error) }
            }
            do { try await Task.sleep(for: Self.turnPollInterval) } catch { break }
        }
        return .cancelled
    }

    /// Mostra com'è finito un turno seguito senza stream: il transcript del server ha la risposta salvata
    /// (o la pausa da decidere). `fallback`: l'errore da mostrare se il messaggio non era arrivato.
    private func settle(_ outcome: TurnOutcome, messageId: String, fallback: any Error,
                        restoring interrupt: AriaInterrupt? = nil) async {
        switch outcome {
        case .ended(.cancelled), .cancelled:
            update(messageId) { $0.finished = true }
        case .ended(let status):
            update(messageId) { $0.finished = true }
            await refreshTranscript(endedAs: status)
        case .notFound:
            fail(messageId, error: fallback, restoring: interrupt)
        case .unreachable(let error):
            fail(messageId, error: error, restoring: interrupt)
        }
    }

    /// Ricarica il transcript dal server. `endedAs`: com'è finito l'ultimo turno (failed / interrupted: si dice
    /// sulla risposta, così si può chiedere di nuovo). `keepingTail`: la risposta in attesa, con la domanda prima
    /// di lei, resta in fondo (il server non l'ha ancora: si rimanda dopo un `turn_in_progress`).
    private func refreshTranscript(endedAs status: AriaTurn.Status? = nil, keepingTail messageId: String? = nil) async {
        let tail = messageId.flatMap { id in messages.firstIndex { $0.id == id } }.map { Array(messages[max(0, $0 - 1)...]) } ?? []
        do {
            try await loadTranscript()
        } catch {
            handle(error)
            return
        }
        messages += tail
        guard let status, status == .failed || status == .interrupted else { return }
        let text = status == .interrupted ? String(localized: "The answer was interrupted. Ask again.")
                                          : String(localized: "The response failed.")
        if let i = messages.indices.last, messages[i].role == .assistant {
            messages[i].error = text
        } else {
            var failed = AriaAgentMessage(id: UUID().uuidString, role: .assistant)
            failed.error = text
            messages.append(failed)
        }
    }

    /// La rete è caduta o il server non si raggiunge: la risposta può essere ancora viva sul server.
    private static func isConnectionDrop(_ error: any Error) -> Bool {
        if AriaHTTP.isOffline(error) { return true }
        guard let urlError = error as? URLError else { return false }
        return urlError.code != .cancelled
    }

    /// Quello che esce in un tick si applica insieme: un solo ridisegno.
    private func show(_ events: [AriaStreamEvent], in messageId: String) {
        guard !events.isEmpty else { return }
        // Uno strumento rifiutato dal ruolo: i diritti possono essere cambiati, si rileggono.
        if events.contains(where: \.isRoleRefusal) { backend.accessMayHaveChanged() }
        update(messageId) { m in
            for event in events { m.apply(event) }
        }
        // Solo in DEBUG: `String(describing:)` di un evento (anche un pezzo lungo di testo) costa, e in release la traccia non esiste.
        #if DEBUG
        for event in events {
            if case .textDelta(let text) = event {
                AriaStreamTrace.event("apply", "textDelta", bytes: text.utf8.count)
            } else {
                AriaStreamTrace.event("apply", String(describing: event).prefix(while: { $0 != "(" }).description)
            }
        }
        #endif
    }

    func update(_ id: String, _ mutate: (inout AriaAgentMessage) -> Void) {
        guard let i = messages.firstIndex(where: { $0.id == id }) else { return }
        mutate(&messages[i])
    }

    private func handle(_ error: any Error) {
        // Lo stop al tetto di spesa non è un guasto: un avviso grigio con le sue parole (feedback, revisione,
        // memoria). Mai l'errore globale dell'app.
        if let text = backend.refusalText(for: error) {
            warning = text
            noteRefusal(error)
            return
        }
        if AriaHTTP.isOffline(error) {
            lastError = AriaError.serverOffline.localizedDescription
            lastErrorIsOffline = true
        } else {
            lastError = error.localizedDescription
        }
        backend.handle(error)
    }

    /// Un rifiuto che ha già le sue parole a schermo: il blocco di fine prova si segnala al backend (che mostra la
    /// sua schermata), il resto finisce lì; il saldo si rilegge, così l'anello dei crediti dice lo stesso stop.
    private func noteRefusal(_ error: any Error) {
        switch error as? AriaError {
        case .trialEnded?: backend.handle(error)
        case .spendCapReached?: backend.usage.refreshAllowanceLater()
        default: break
        }
    }
}

/// Lo stream tra la rete e lo schermo. Il testo esce a ogni tick da 50 ms (in una chat lunga ridisegnare
/// a ogni token faceva restare indietro il testo anche di mezzo secondo) e ogni altro evento esce dopo
/// il testo arrivato prima di lui.
///
/// Un pezzo lungo arrivato in un colpo solo esce a fette, una per tick, e si vede scrivere come il resto.
/// È il gate di sicurezza: il backend non lo manda token per token (la parola "SAFE" del verdetto non deve
/// arrivare all'operatore) ma tutto insieme, quando il modello ha finito. Lo stesso per le tabelle di chiusura.
private final class StreamPlayback {
    static let tick: Duration = .milliseconds(50)
    /// Un pezzo più lungo di così non è un token dello stream.
    private static let longPiece = 120
    /// Caratteri per fetta: circa 400 al secondo, come uno stream vero...
    private static let sliceSize = 20
    /// ...ma un pezzo lungo non ci mette più di 2 secondi.
    private static let maxSlices = 40

    private enum Item {
        /// Esce al prossimo tick, con tutto quello che è pronto.
        case ready(AriaStreamEvent)
        /// Una fetta di un pezzo lungo: una per tick.
        case slice(String)
    }

    private var queue: [Item] = []
    private var pendingSlices = 0

    /// Sveglia il ticker quando in coda arriva qualcosa: finché la coda è vuota il ticker dorme invece di girare a 50 ms.
    private let signal: AsyncStream<Void>
    private let wake: AsyncStream<Void>.Continuation

    init() {
        let pair = AsyncStream.makeStream(of: Void.self, bufferingPolicy: .bufferingNewest(1))
        signal = pair.stream
        wake = pair.continuation
    }

    var isEmpty: Bool { queue.isEmpty }

    /// Il ticker: a coda vuota aspetta il prossimo evento; con qualcosa in coda esce una fetta ogni `tick`.
    /// Non chiama `show` se un tick non ha prodotto niente. Finisce se il task è annullato o dopo `stop()`.
    func play(_ show: ([AriaStreamEvent]) -> Void) async {
        var signals = signal.makeAsyncIterator()
        while !Task.isCancelled {
            if queue.isEmpty {
                guard await signals.next() != nil else { return }
                continue
            }
            try? await Task.sleep(for: Self.tick)
            guard !Task.isCancelled else { return }
            let events = tick()
            if !events.isEmpty { show(events) }
        }
    }

    /// Chiude il ticker: se dormiva in attesa di eventi, si sveglia e finisce.
    func stop() { wake.finish() }

    /// Mette in coda un evento e restituisce quelli da mostrare subito.
    func push(_ event: AriaStreamEvent) -> [AriaStreamEvent] {
        // Se è rimasto qualcosa in coda il ticker (che dorme a coda vuota) si sveglia.
        defer { if !queue.isEmpty { wake.yield() } }
        // Il ragionamento arriva token per token come il testo: si unisce e esce al tick (stesso ordine di coda).
        if case .reasoningDelta(let text) = event {
            if case .ready(.reasoningDelta(let previous))? = queue.last {
                queue[queue.count - 1] = .ready(.reasoningDelta(previous + text))
            } else {
                queue.append(.ready(event))
            }
            return []
        }
        guard case .textDelta(let text) = event else {
            // Tool, card, testo finale: senza un pezzo lungo in uscita si mostrano subito, dopo il testo già ricevuto.
            guard pendingSlices > 0 else { return drain() + [event] }
            queue.append(.ready(event))
            return []
        }
        if text.count > Self.longPiece {
            enqueueSlices(of: text)
        } else if case .ready(.textDelta(let previous))? = queue.last {
            queue[queue.count - 1] = .ready(.textDelta(previous + text))
        } else {
            queue.append(.ready(event))
        }
        return []
    }

    /// Quello che è pronto, fino alla prossima fetta compresa.
    func tick() -> [AriaStreamEvent] {
        var out: [AriaStreamEvent] = []
        while !queue.isEmpty {
            switch queue.removeFirst() {
            case .ready(let event):
                out.append(event)
            case .slice(let text):
                pendingSlices -= 1
                out.append(.textDelta(text))
                return out
            }
        }
        return out
    }

    /// Tutto quello che resta, subito.
    func drain() -> [AriaStreamEvent] {
        defer {
            queue = []
            pendingSlices = 0
        }
        return queue.map {
            switch $0 {
            case .ready(let event): event
            case .slice(let text): .textDelta(text)
            }
        }
    }

    /// Fette che finiscono a fine parola (al massimo una fetta più in là, per "intercettazione" e simili),
    /// così non si spezzano le parole e non superano mai `maxSlices`. Il blocco ```elicit in fondo non si vede
    /// (diventa il pannello di domande) ed esce in una volta: a fette la risposta sembrerebbe già finita
    /// e il pannello tarderebbe.
    private func enqueueSlices(of text: String) {
        let hidden = text.range(of: #"```[ \t]*elicit"#, options: [.regularExpression, .caseInsensitive])?.lowerBound
            ?? text.endIndex
        let visible = text[..<hidden]
        let size = max(Self.sliceSize, (visible.count + Self.maxSlices - 1) / Self.maxSlices)
        var start = visible.startIndex
        while start < visible.endIndex {
            var end = visible.index(start, offsetBy: size, limitedBy: visible.endIndex) ?? visible.endIndex
            if end < visible.endIndex, !visible[visible.index(before: end)].isWhitespace {
                let limit = visible.index(end, offsetBy: size, limitedBy: visible.endIndex) ?? visible.endIndex
                if let space = visible[end..<limit].firstIndex(where: \.isWhitespace) {
                    end = visible.index(after: space)
                }
            }
            queue.append(.slice(String(visible[start..<end])))
            pendingSlices += 1
            start = end
        }
        if hidden < text.endIndex {
            queue.append(.ready(.textDelta(String(text[hidden...]))))
        }
    }
}

private extension AriaStreamEvent {
    /// L'ultimo evento di un turno: dopo, lo stream può chiudersi senza che manchi niente.
    var endsTurn: Bool {
        switch self {
        case .completed, .failed, .interrupt: true
        default: false
        }
    }
}

enum AriaStepAssist: String, CaseIterable {
    case unclear, modify, failed, ask
}

/// Review di fine sessione (toReviewPayload della web).
struct AriaReviewPayload {
    let outcome: String
    let rating: Int?
    let issues: String?

    init?(_ answers: [AriaElicitationAnswer]) {
        func byKey(_ key: String) -> AriaElicitationAnswer? { answers.first { $0.key == key } }
        guard let value = byKey("outcome")?.value, ["resolved", "partial", "unresolved"].contains(value) else { return nil }
        outcome = value
        let rating = byKey("rating")?.value.flatMap { Int($0) }
        self.rating = rating.flatMap { (1...5).contains($0) ? $0 : nil }
        if let issues = byKey("issues") {
            let text = issues.text.trimmingCharacters(in: .whitespacesAndNewlines)
            self.issues = !text.isEmpty && issues.value != "none" ? text : issues.value
        } else {
            issues = nil
        }
    }
}

/// Come archiviare l'intervento (toCloseoutChoice della web).
struct AriaCloseoutChoice: Identifiable {
    let id = UUID()
    var workOrder: Bool
    var report: Bool
    var assigneeId: String?
    var priority: String?
    var dueDate: String?

    init(workOrder: Bool, report: Bool) {
        self.workOrder = workOrder
        self.report = report
    }

    init?(_ answers: [AriaElicitationAnswer]) {
        let value = answers.first { $0.key == "closeout" }?.value
        guard value == "report_wo" || value == "report" else { return nil }
        workOrder = value == "report_wo"
        report = true
        if let assignee = answers.first(where: { $0.key == "assignee" })?.value, assignee != "none" { assigneeId = assignee }
        if let urgency = answers.first(where: { $0.key == "priority_due" })?.value {
            let parts = urgency.split(separator: "|", omittingEmptySubsequences: false).map(String.init)
            if let first = parts.first, !first.isEmpty { priority = first }
            if parts.count > 1, let days = Int(parts[1]),
               let due = Calendar.current.date(byAdding: .day, value: days, to: .now) {
                dueDate = due.formatted(.iso8601)
            }
        }
    }
}

/// La card che prende il posto della domanda di Real-time Learning appena risposta (LearningResult della web).
struct AriaLearningOutcome: Identifiable, Equatable {
    /// `validation-<messageId>`.
    let id: String
    let question: String
    /// La risposta di Aria che l'operatore ha validato.
    let answer: String
    /// nil finché il salvataggio è in corso.
    var response: AriaMemoryValidationResponse? = nil

    var isSaving: Bool { response == nil }
    var items: [AriaMemoryValidationResponse.Item] { response?.items ?? [] }
    var learnedSomething: Bool { items.contains { !$0.isProposed } }
}
