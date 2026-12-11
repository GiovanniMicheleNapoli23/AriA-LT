//
//  AriaBackend.swift
//  AriaLite
//
//  Created by Giovanni Michele on 25/09/26.
//
//  Stato della connessione al backend Aria: login, azienda e stabilimento attivi.
//  La chat e i lavori usano il backend solo quando `isReady`.
//  Si entra con un link via email, senza password (AriaAuth): l'app chiede insieme il link
//  dell'operatore e il magic link della web, e completa l'accesso con quello che arriva.
//  Poi l'azienda arriva da GET /v1/companies.
//
import Foundation
import Observation

/// Il link di accesso non corrisponde alla richiesta fatta da questo dispositivo.
nonisolated enum AriaSignInError: LocalizedError, Sendable {
    /// Nessun link chiesto da qui (negli ultimi 15'): un link altrui aprirebbe l'account di chi lo manda.
    case noPendingRequest
    /// Il link è di un account diverso da quello a cui è stato chiesto.
    case accountMismatch

    var errorDescription: String? {
        switch self {
        case .noPendingRequest:
            String(localized: "Request a sign-in link from this device first, then open the link from that email.")
        case .accountMismatch:
            String(localized: "This link belongs to a different account than the one you requested. Request a new link.")
        }
    }
}

@Observable
final class AriaBackend {
    private(set) var api: AriaAPIClient
    private(set) var isSignedIn: Bool
    private(set) var companies: [AriaCompany] = []
    private(set) var plants: [AriaPlant] = []
    private(set) var activeCompanyId: String?
    private(set) var activePlantId: String?
    private(set) var isLoading = false
    var lastError: String?
    /// L'operatore collegato; `nil` da scollegati.
    private(set) var mobileAccount: AriaMobileAccount?
    /// `membership` di GET /v1/me per l'azienda attiva: `restricted == false` è un owner o un admin con i diritti
    /// pieni, `true` la sessione dell'app di un membro. `nil`: non ancora letta, o un backend senza il campo.
    private(set) var membership: AriaMeMembership?
    /// `access` di GET /v1/me per l'azienda attiva: ruolo, sezioni e azioni. `nil`: non ancora letto, o un backend
    /// precedente ai ruoli (vale tutto come prima).
    private(set) var access: AriaAccess?
    /// `trialEnded` di GET /v1/me per l'azienda attiva: la prova è finita e l'azienda è bloccata (AriaTrialEnded).
    /// `nil` se non è bloccata, o non ancora letta. Una lettura fallita non lo cambia: il blocco non si toglie per un
    /// errore di rete.
    private(set) var trialEnded: AriaTrialEnded?
    /// Un 402 `trial_ended` arrivato prima che GET /v1/me lo confermi: blocca subito l'app (con `can_choose_plan` e
    /// `owner_name` del rifiuto), finché una lettura di GET /v1/me partita dopo non dice che non è bloccata.
    private(set) var trialEndedRefusal: AriaTrialEnded?
    /// Quando il 402 `trial_ended` è arrivato: una lettura di GET /v1/me partita prima non lo cancella.
    @ObservationIgnored private var lastTrialRefusalAt: ContinuousClock.Instant?
    /// Quando l'app ha visto il blocco togliersi: per qualche secondo altri processi del server rispondono ancora
    /// 402 `trial_ended` (contratto §3), e quei 402 non devono ribloccare (si rilegge solo GET /v1/me).
    @ObservationIgnored private var unlockedAt: ContinuousClock.Instant?
    /// L'ultima lettura riuscita di GET /v1/me e una lettura dei tocchi della shell in corso (refreshMembershipIfStale).
    @ObservationIgnored private var lastMembershipRead: ContinuousClock.Instant?
    @ObservationIgnored private var isRefreshingMembership = false
    /// Email a cui è stato mandato il link di accesso, finché il link è valido (15').
    /// Sta qui e non nello sheet: l'utente chiude lo sheet per andare a copiare il link.
    private(set) var pendingLinkEmail: String?
    /// La persona si è appena iscritta e non ha finito Profilo, Azienda e Piano: ContentView mostra l'iscrizione
    /// al posto della shell. Resta salvato, così un riavvio a metà non mostra la shell nemmeno per un istante.
    private(set) var isSigningUp = false

    /// Funzioni a cui il backend ha risposto 403 `operation_forbidden` (release senza la rotta per l'operatore):
    /// si nascondono fino al prossimo avvio, senza riprovare, o finché la sessione non comincia a seguire il ruolo.
    private(set) var unavailableFeatures: Set<AriaServerFeature> = []
    /// Capacità della dettatura e vocabolario dell'azienda: si chiedono una volta per sessione.
    @ObservationIgnored private var dictationSupport: Task<AriaDictationSupport, Never>?
    /// Crediti: config, saldo e stime dell'azienda attiva, condivisi da chat, composer e profilo.
    @ObservationIgnored private(set) lazy var usage = AriaUsageStore(backend: self)

    @ObservationIgnored private var didBootstrap = false
    /// Rilegge i diritti quando il client li segnala vecchi (AriaContext.observe).
    @ObservationIgnored private var accessListener: Task<Void, Never>?
    /// Applica i 402 `trial_ended` visti dal client (AriaContext.trialEndedSignals).
    @ObservationIgnored private var trialEndedListener: Task<Void, Never>?

    init() {
        let api = Self.makeClient(.current)
        self.api = api
        activeCompanyId = UserDefaults.standard.string(forKey: "aria.company_id")
        activePlantId = UserDefaults.standard.string(forKey: "aria.plant_id")
        Self.forgetKeychainIfReinstalled(api.auth)
        Self.moveMobileAccountToKeychain()
        let saved = AriaKeychain.get(Self.mobileAccountKey)
            .flatMap { try? JSONDecoder().decode(AriaMobileAccount.self, from: Data($0.utf8)) }
        // Una sessione (dell'operatore o della web) senza il suo profilo è di una versione precedente
        // o di un accesso non completato: non vale, si rifà l'accesso col link.
        // Il Keychain si interroga una volta: dopo `forgetStoredSession` il login salvato non c'è più.
        var hasStoredLogin = api.auth.hasStoredLogin
        if hasStoredLogin, saved == nil {
            api.auth.forgetStoredSession()
            hasStoredLogin = false
        }
        isSignedIn = api.auth.hasStoredSession(knowingLogin: hasStoredLogin)
        mobileAccount = isSignedIn ? saved : nil
        if let sentAt = UserDefaults.standard.object(forKey: Self.linkSentAtKey) as? Date,
           sentAt.timeIntervalSinceNow > -Self.linkLifetime {
            pendingLinkEmail = UserDefaults.standard.string(forKey: Self.linkEmailKey)
        } else {
            // Richiesta scaduta o mai conclusa: l'email non resta salvata.
            UserDefaults.standard.removeObject(forKey: Self.linkEmailKey)
            UserDefaults.standard.removeObject(forKey: Self.linkSentAtKey)
        }
        isSigningUp = isSignedIn && UserDefaults.standard.bool(forKey: Self.signingUpKey)
        listenForAccessChanges()
    }

    private static let linkEmailKey = "aria.magic_link_email"
    private static let linkSentAtKey = "aria.magic_link_sent_at"
    private static let linkLifetime: TimeInterval = 15 * 60
    private static let signingUpKey = "aria.signing_up"

    /// Chiave nuova: il profilo salvato dalle versioni con l'username ha un'altra forma.
    /// Sta nel Keychain (nome ed email non vanno nei backup), senza Face ID: serve all'avvio.
    private static let mobileAccountKey = "aria.operator_account"

    private static let installMarkerKey = "aria.install_marker"

    /// Il Keychain sopravvive alla disinstallazione, UserDefaults no: senza il marcatore è una prima
    /// installazione o una reinstallazione, e le credenziali rimaste non sono di chi usa il telefono ora.
    /// Un profilo ancora in UserDefaults è invece un aggiornamento: la sessione resta.
    private static func forgetKeychainIfReinstalled(_ auth: AriaAuth) {
        guard !UserDefaults.standard.bool(forKey: installMarkerKey) else { return }
        if UserDefaults.standard.data(forKey: mobileAccountKey) == nil {
            auth.forgetStoredSession()
            auth.forgetDeveloperToken()
            AriaKeychain.delete(mobileAccountKey)
        }
        UserDefaults.standard.set(true, forKey: installMarkerKey)
    }

    /// Le versioni precedenti tenevano il profilo in UserDefaults: lo si sposta nel Keychain.
    private static func moveMobileAccountToKeychain() {
        guard let data = UserDefaults.standard.data(forKey: mobileAccountKey) else { return }
        AriaKeychain.set(String(decoding: data, as: UTF8.self), for: mobileAccountKey)
        UserDefaults.standard.removeObject(forKey: mobileAccountKey)
    }

    private static func normalized(_ email: String) -> String {
        email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    /// La chat può parlare col backend: serve una sessione e uno stabilimento (`plant_id` è obbligatorio).
    var isReady: Bool { isSignedIn && activePlantId != nil }

    /// Operatore (task e calendario) o account della piattaforma (le sezioni della web).
    var accountKind: AriaAccountKind { mobileAccount?.kind ?? .operator }
    var isAdmin: Bool { accountKind == .admin }

    /// Il layout dell'operatore (Task, Calendario, Chat): un operatore, o la sessione dell'app di un membro
    /// (`membership.restricted`, vero per ogni membro anche quando la sessione segue il ruolo).
    var usesOperatorLayout: Bool { accountKind == .operator || membership?.restricted == true }

    /// Cosa può fare nell'azienda attiva: senza blocco `access`, in un'azienda "legacy" e per owner e admin, tutto.
    var rights: AriaRights { AriaRights(access: access) }

    /// Chi ha fatto l'accesso, secondo il backend (GET /v1/me, aperta a tutti gli account).
    func me() async throws -> AriaMe {
        try await api.get("v1/me", companyScoped: false)
    }

    /// Host dei dati (/v1).
    var serverURL: URL { api.config.apiBaseURL }
    /// Host di accesso: solo login, token e logout.
    var authURL: URL { api.config.authBaseURL }
    /// Web app: solo per aprire i link relativi delle risposte.
    var webURL: URL { api.config.webBaseURL }

    var activePlantName: String? { plants.first { $0.id == activePlantId }?.name }

    private static func makeClient(_ config: AriaConfig) -> AriaAPIClient {
        AriaAPIClient(config: config, auth: AriaAuth(config: config), context: AriaContext())
    }

    // MARK: Login con il link

    private func setMobileAccount(_ account: AriaMobileAccount?) {
        mobileAccount = account
        if let json = account.flatMap({ try? JSONEncoder().encode($0) }) {
            AriaKeychain.set(String(decoding: json, as: UTF8.self), for: Self.mobileAccountKey)
        } else {
            AriaKeychain.delete(Self.mobileAccountKey)
        }
    }

    /// Passo 1 dalla schermata di login: un solo link, il magic link della web (l'email "Sign in" di sempre),
    /// dietro il captcha Turnstile come sul form del sito. Apre la sessione dell'account, operatore o account
    /// della piattaforma. Il link dell'operatore non parte insieme: a chi ha i due accessi arrivavano due email
    /// per la stessa sessione.
    func sendSignInLink(email: String, captcha: String) async throws {
        let email = Self.normalized(email)
        try await api.auth.requestWebLink(email: email, captcha: captcha)
        setPendingLink(email)
        AriaAuthTrace.step("link.sent", "web")
    }

    /// Il link dell'operatore (POST /api/auth/mobile/request-link), senza captcha: per il modulo di collegamento
    /// delle impostazioni. Risponde 202 a ogni indirizzo, quindi un esito positivo non dice niente sull'account.
    func sendOperatorLink(email: String) async throws {
        let email = Self.normalized(email)
        try await api.auth.requestLink(email: email)
        setPendingLink(email)
        AriaAuthTrace.step("link.sent", "operatore")
    }

    /// Iscrizione: il link dell'app all'email scritta qui, dietro il captcha (POST /api/auth/mobile/sign-up-link).
    /// Arriva anche a chi non ha ancora un account, e a chi si è fermato prima di creare l'azienda (request-link a
    /// loro non manda nulla). Poi è il passo 2 di sempre: il link vale solo per questa email.
    func sendSignUpLink(email: String, captcha: String) async throws {
        let email = Self.normalized(email)
        try await api.auth.requestSignUpLink(email: email, captcha: captcha)
        setPendingLink(email)
        AriaAuthTrace.step("signUpLink.sent")
    }

    /// Torna al passo dell'email (per chiedere un nuovo link).
    func cancelPendingLink() {
        setPendingLink(nil)
    }

    private func setSigningUp(_ value: Bool) {
        guard isSigningUp != value else { return }
        isSigningUp = value
        UserDefaults.standard.set(value, forKey: Self.signingUpKey)
    }

    private func setPendingLink(_ email: String?) {
        pendingLinkEmail = email
        UserDefaults.standard.set(email, forKey: Self.linkEmailKey)
        UserDefaults.standard.set(email == nil ? nil : Date.now, forKey: Self.linkSentAtKey)
    }

    /// Il link di accesso contenuto in un testo incollato, se c'è.
    func magicLink(in text: String) -> AriaSignInLink? {
        api.auth.magicLink(in: text)
    }

    /// Il link di accesso in un URL aperto dal sistema.
    func signInLink(from url: URL) -> AriaSignInLink? {
        api.auth.signInLink(from: url)
    }

    /// Passo 2: il link contro una sessione, poi l'azienda. Link dell'operatore: la verifica restituisce
    /// l'operatore. Magic link della web: chi è (e se è un operatore o un account della piattaforma)
    /// lo dice GET /v1/me.
    /// Il link vale solo per l'email a cui l'accesso è stato chiesto da questo dispositivo: senza
    /// questo vincolo un link con il token di un altro account (`aria://` lo apre chiunque) farebbe
    /// entrare l'utente nell'account di chi lo manda. Vale anche per il link d'iscrizione (`sendSignUpLink`).
    func completeSignIn(with link: AriaSignInLink) async throws {
        // Nessuna richiesta da qui: si rifiuta senza chiamare il server, il token non si consuma.
        guard pendingLinkEmail != nil else { throw AriaSignInError.noPendingRequest }
        let account: AriaMobileAccount
        switch link {
        case .mobile:
            account = try await api.auth.completeSignIn(with: link)
        case .web(let url):
            try await api.auth.completeWebSignIn(with: url)
            do {
                account = try await me().account
            } catch {
                // Sessione aperta ma account sconosciuto: non resta nel Keychain senza profilo.
                AriaAuthTrace.failure("webLink.me.failed", error)
                await api.auth.discardSession()
                throw error
            }
        }
        let requested = pendingLinkEmail.map(Self.normalized)
        guard requested == Self.normalized(account.email) else {
            // Account diverso: la sessione appena aperta si chiude sul server e la richiesta resta in attesa.
            await api.auth.signOut()
            throw AriaSignInError.accountMismatch
        }
        setPendingLink(nil)
        setMobileAccount(account)
        isSignedIn = true
        await bootstrap()
    }

    // MARK: Face ID

    /// Va aperta con Face ID prima di usarla: una sessione di 7 giorni salvata, su un telefono con un codice.
    var needsUnlock: Bool {
        isSignedIn && api.auth.hasStoredLogin && AriaBiometrics.isAvailable
    }

    /// Face ID, poi la sessione salvata in memoria. Se nel frattempo è sparita dal Keychain si torna al login.
    /// Annullare lancia l'errore di LocalAuthentication (vedi `AriaBiometrics.isCancellation`).
    func unlock(reason: String) async throws {
        guard try await api.auth.unlock(reason: reason) else {
            handle(AriaError.signedOut)
            return
        }
    }

    #if DEBUG
    /// Solo sviluppo: token copiato dall'host di accesso (GET /api/aria/token).
    func useDeveloperToken(_ token: String) async throws {
        try await api.auth.useDeveloperToken(token.trimmingCharacters(in: .whitespacesAndNewlines))
        // Il token è di un account qualsiasi: chi è (operatore o admin) lo dice GET /v1/me.
        setMobileAccount(try await me().account)
        isSignedIn = true
        await bootstrap()
    }

    /// Solo UI test: parte da zero, senza la sessione che un test precedente ha lasciato nel Keychain
    /// (che all'avvio chiederebbe Face ID).
    func discardSavedSessionForUITests() {
        api.auth.forgetStoredSession()
        api.auth.forgetDeveloperToken()
        setMobileAccount(nil)
        isSignedIn = false
    }

    /// Solo UI test: entra come operatore con una sessione già emessa; il profilo è `operatorProfile` di GET /v1/me.
    func useSessionToken(_ token: String) async throws {
        try await api.auth.useSessionToken(token.trimmingCharacters(in: .whitespacesAndNewlines))
        let account = try await me().account
        guard account.kind == .operator else { throw AriaError.signedOut }
        setMobileAccount(account)
        isSignedIn = true
        await bootstrap()
    }
    #endif

    /// Prima si dimentica tutto qui (il profilo subito, senza attese), per ultima la chiamata al server: se
    /// l'app si chiude o la rete non risponde, sul telefono non resta l'accesso di chi è uscito.
    func signOut() async {
        isSignedIn = false
        didBootstrap = false
        setMobileAccount(nil)
        setSigningUp(false)
        membership = nil
        access = nil
        clearTrialLock()
        lastMembershipRead = nil
        companies = []
        plants = []
        activeCompanyId = nil
        activePlantId = nil
        lastError = nil
        unavailableFeatures = []
        usage.resetAvailability()
        dictationSupport = nil
        await api.context.setCompany(nil)
        await api.context.setPlant(nil)
        await api.context.setAccess(version: nil, followsRole: false)
        await api.auth.signOut()
    }

    // MARK: Funzioni che il server può non avere ancora

    func isAvailable(_ feature: AriaServerFeature) -> Bool { !unavailableFeatures.contains(feature) }

    /// Da chiamare con l'errore di una funzione: se è `operation_forbidden` la funzione sparisce.
    /// Restituisce `true` in quel caso, così chi chiama non mostra un errore.
    @discardableResult
    func markUnavailable(_ feature: AriaServerFeature, ifRefused error: any Error) -> Bool {
        guard case .notOnPhone? = error as? AriaError else { return false }
        unavailableFeatures.insert(feature)
        return true
    }

    /// Cambia server (DEBUG). Da scollegati: i token di un server non valgono sull'altro.
    /// Il link dell'email porta l'host di accesso: va riconosciuto con quello in uso.
    #if DEBUG
    func setServers(api apiURL: URL?, auth authURL: URL?) {
        guard !isSignedIn else { return }
        AriaConfig.saveServers(api: apiURL, auth: authURL)
        api = Self.makeClient(.current)
        listenForAccessChanges()
    }
    #endif

    // MARK: Azienda / stabilimento

    func bootstrapIfNeeded() async {
        guard isSignedIn, !didBootstrap, !isLoading else { return }
        await bootstrap()
    }

    /// GET /v1/companies dà l'azienda, il cui `id` è il Company-Id di tutte le altre
    /// chiamate. Un operatore ne ha esattamente una (`myRole` "member"); se ce ne fossero
    /// più di una si tiene quella salvata, altrimenti la prima di cui è owner, altrimenti la prima.
    func bootstrap() async {
        isLoading = true
        defer { isLoading = false }
        do {
            let listed: [AriaCompany] = try await api.get("v1/companies", companyScoped: false)
            // Solo quelle aperte all'app; un backend senza `appAccess` le lascia tutte.
            companies = listed.filter { $0.appAccess != false }
            // Iscrizione a metà: niente stabilimenti né diritti finché l'azienda non ha il suo piano.
            let signingUp = try await needsSignUpSteps(listed)
            setSigningUp(signingUp)
            if signingUp {
                didBootstrap = true
                lastError = nil
                AriaAuthTrace.step("bootstrap.signUp", "aziende=\(listed.count)")
                return
            }
            // Operatore senza aziende: la membership non è più attiva, è come essere scollegati.
            if companies.isEmpty, api.auth.isMobileSession {
                await api.auth.discardSession()
                throw AriaError.signedOut
            }
            let pick = companies.first { $0.id == activeCompanyId }
                ?? companies.first { $0.myRole == "owner" }
                ?? companies.first
            // Stabilimenti e diritti dell'azienda scelta non dipendono l'uno dall'altro: partono insieme.
            try await loadCompanyData(for: pick?.id)
            didBootstrap = true
            lastError = nil
            AriaAuthTrace.step("bootstrap.ok", "aziende=\(companies.count) stabilimenti=\(plants.count)")
        } catch {
            AriaAuthTrace.failure("bootstrap.failed", error)
            handle(error)
        }
    }

    /// Chi deve ancora fare Profilo, Azienda o Piano (contratto "Onboarding in the app", §3; handover 18/11/26 §1.2).
    /// Lo stato si legge solo quando può servire: nessuna azienda attiva (chi si è appena iscritto ne ha zero),
    /// un'azienda con l'onboarding a metà di cui si è owner o admin, o un account senza nome (un membro che non ha
    /// ancora il profilo). Un membro col profilo fatto entra comunque, come sulla web: l'azienda non è sua.
    /// Nessuna azienda e onboarding finito: si esce come prima (il chiamante). 404: l'account non c'è più.
    /// Senza risposta, con aziende si va avanti; senza aziende si resta collegati e la schermata dell'iscrizione
    /// riprova da sé: una rete che cade non deve buttare fuori chi si è appena iscritto.
    private func needsSignUpSteps(_ listed: [AriaCompany]) async throws -> Bool {
        let runsUnfinished = listed.contains {
            ($0.myRole == "owner" || $0.myRole == "admin") && $0.onboardingCompleted == false
        }
        let unnamed = mobileAccount?.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? false
        guard listed.isEmpty || runsUnfinished || unnamed else { return false }
        do {
            let status = try await AriaSignUpAPI(api: api).status()
            // Solo con aziende in elenco: senza, l'azienda appena creata può non esserci ancora (è la propria).
            let memberOnly = !listed.isEmpty && status.companyCreated && !runsUnfinished
            return !status.onboardingComplete && !(memberOnly && status.profileComplete)
        } catch AriaError.http(let status, _) where status == 404 {
            await api.auth.discardSession()
            throw AriaError.signedOut
        } catch AriaError.signedOut {
            throw AriaError.signedOut
        } catch {
            AriaAuthTrace.failure("bootstrap.signUpStatus.failed", error)
            return listed.isEmpty
        }
    }

    /// Il passo Profilo ha salvato (PATCH /v1/me): il nome nuovo vale da subito, anche nella shell dopo.
    func profileSaved(_ me: AriaMe) {
        guard let current = mobileAccount else { return }
        let updated = me.account
        setMobileAccount(AriaMobileAccount(id: current.id, name: updated.name.isEmpty ? current.name : updated.name,
                                           email: current.email, kind: updated.kind))
    }

    func selectCompany(_ id: String?) async {
        do {
            try await loadCompanyData(for: id)
        } catch {
            handle(error)
            // Gli stabilimenti non sono arrivati, i diritti dell'azienda nuova servono lo stesso.
            await refreshMembership()
        }
    }

    /// 403 `session_ended`: un titolare ha chiuso questa sessione per l'azienda attiva (le altre funzionano ancora).
    /// Si lascia l'azienda e si passa alla prossima; senza altre aziende si esce (guida "roles and rights for clients").
    func leaveEndedWorkspace() async {
        guard isSignedIn, let ended = activeCompanyId else { return }
        if let next = companies.first(where: { $0.id != ended }) {
            await selectCompany(next.id)
        } else {
            await signOut()
        }
    }

    /// 403 `operation_forbidden`: l'accesso a quest'azienda è cambiato (guida "one account", §11). Si rileggono
    /// le aziende, quella persa sparisce e se ne sceglie un'altra, poi `membership`; un operatore senza aziende
    /// esce come in `bootstrap`.
    func reloadCompanies() async {
        guard isSignedIn, !isLoading else { return }
        await bootstrap()
    }

    /// Rilegge `membership` e `access` per l'azienda attiva (all'avvio, al cambio di azienda, al ritorno in primo
    /// piano e quando il client segnala diritti vecchi): chi ha perso un diritto lo vede subito, senza rifare
    /// l'accesso. Senza rete restano gli ultimi letti; un rifiuto li toglie.
    func refreshMembership() async {
        guard isSignedIn, let companyId = activeCompanyId else {
            await clearMembership()
            return
        }
        let started = ContinuousClock.now
        await applyMembership(await readMe(), for: companyId, startedAt: started)
    }

    /// GET /v1/me per l'azienda attiva, senza toccare lo stato: l'esito si applica con `applyMembership`.
    private func readMe() async -> Result<AriaMe, any Error> {
        do {
            return .success(try await api.get("v1/me"))
        } catch {
            return .failure(error)
        }
    }

    private func clearMembership() async {
        membership = nil
        access = nil
        clearTrialLock()
        await api.context.setAccess(version: nil, followsRole: false)
    }

    /// L'esito di una lettura di GET /v1/me fatta per `companyId`: se nel frattempo l'azienda è cambiata non vale.
    private func applyMembership(_ result: Result<AriaMe, any Error>, for companyId: String,
                                 startedAt: ContinuousClock.Instant) async {
        switch result {
        case .success(let me):
            guard companyId == activeCompanyId else { return }
            applyTrialEnded(me.trialEnded, startedAt: startedAt)
            let followed = rights.followsRole
            // Operatore o no lo dice GET /v1/me, non il link usato: chi entra col link dell'app (un owner, o chi si è
            // appena iscritto) parte da `.operator`. Un membro ristretto senza profilo operatore resta com'è: il suo
            // layout è comunque quello dell'operatore.
            let kind: AriaAccountKind? = me.operatorProfile != nil ? .operator
                : me.membership?.restricted == false ? .admin : nil
            if let kind, let account = mobileAccount, account.kind != kind {
                setMobileAccount(AriaMobileAccount(id: account.id, name: account.name, email: account.email, kind: kind))
                AriaAuthTrace.step("me.kind", "\(kind)")
            }
            // Solo se qualcosa cambia: ogni assegnazione ridisegna la shell e la sezione aperta (che leggono i
            // diritti), e queste letture partono proprio mentre la sidebar si apre o si chiude.
            if me.membership != membership { membership = me.membership }
            if me.access != access {
                access = me.access
                traceRights()
            }
            lastMembershipRead = .now
            // La sessione ha cominciato (o smesso) a seguire il ruolo: le funzioni nascoste per un
            // `operation_forbidden` dell'operatore si riprovano con i limiti nuovi.
            if rights.followsRole != followed {
                unavailableFeatures = []
                usage.resetAvailability()
            }
            await api.context.setAccess(version: me.access?.version, followsRole: rights.followsRole)
        case .failure(let error):
            guard companyId == activeCompanyId, !(error is CancellationError), !AriaHTTP.isOffline(error) else { return }
            AriaAuthTrace.failure("me.membership.failed", error)
            if membership != nil { membership = nil }
            if access != nil { access = nil }
            // Il client non si riarma: la stessa versione nuova non fa ripartire una lettura che fallisce.
        }
    }

    /// Per i tocchi della shell (sidebar aperta, sezione scelta): una lettura sola se ne è appena finita una o ne è
    /// già in corso una. Aprire la sidebar e scegliere una sezione ne facevano due in mezzo secondo, durante le
    /// animazioni. Ritorno in primo piano, 403 e segnali del client usano `refreshMembership()` e leggono sempre.
    func refreshMembershipIfStale(maxAge: Duration = .seconds(5)) async {
        guard !isRefreshingMembership else { return }
        if let last = lastMembershipRead, ContinuousClock.now - last < maxAge { return }
        isRefreshingMembership = true
        defer { isRefreshingMembership = false }
        await refreshMembership()
    }

    /// Solo DEBUG: sezioni, switch e pulsanti nella console (categoria "rights").
    private func traceRights() {
        #if DEBUG
        let sidebar = AriaSidebarSections.groups(operatorLayout: usesOperatorLayout, rights: rights)
            .flatMap { $0.items.map { String(localized: $0.title) } }
        AriaRightsTrace.dump(rights, operatorLayout: usesOperatorLayout, sidebar: sidebar)
        #endif
    }

    /// Un segnale da fuori del client (l'ultimo evento `permission_denied` di uno stream, un errore della chat che
    /// comincia con `permission_denied:`): i diritti si rileggono come dopo un 403.
    func accessMayHaveChanged() {
        api.context.accessMayHaveChanged()
    }

    private func listenForAccessChanges() {
        listenForTrialEnded()
        accessListener?.cancel()
        let signals = api.context.accessSignals
        accessListener = Task { [weak self] in
            for await _ in signals {
                guard let self else { return }
                await self.refreshMembership()
            }
        }
    }

    // MARK: Blocco di fine prova

    private func listenForTrialEnded() {
        trialEndedListener?.cancel()
        let signals = api.context.trialEndedSignals
        trialEndedListener = Task { [weak self] in
            for await lock in signals {
                guard let self else { return }
                self.noteTrialEnded(lock)
            }
        }
    }

    /// Un 402 `trial_ended` (da una risposta, da un errore passato a `handle`, dall'ultima riga di uno stream):
    /// l'app si blocca subito, poi il blocco si rilegge da GET /v1/me. Una schermata sola, quanti che siano i rifiuti.
    func noteTrialEnded(_ lock: AriaTrialEnded) {
        guard isSignedIn else { return }
        // Appena sbloccata (piano scelto): un altro processo del server può non saperlo ancora.
        if let unlockedAt, ContinuousClock.now - unlockedAt < Self.unlockGrace {
            Task { await refreshMembershipIfStale(maxAge: .seconds(2)) }
            return
        }
        let wasLocked = isTrialLocked
        lastTrialRefusalAt = .now
        if trialEndedRefusal != lock { trialEndedRefusal = lock }
        if !wasLocked { AriaAuthTrace.step("trial.locked", "402") }
        Task { await refreshMembershipIfStale(maxAge: .seconds(2)) }
    }

    /// Quanto a lungo, dopo lo sblocco, un 402 `trial_ended` fa solo rileggere GET /v1/me (10 s, come la web).
    static let unlockGrace: Duration = .seconds(10)
    /// Dopo quanto si richiedono gli stabilimenti che un 402 in ritardo ha rifiutato allo sblocco: a tolleranza
    /// scaduta. I test lo accorciano.
    @ObservationIgnored var unlockRetryDelay: Duration = AriaBackend.unlockGrace

    /// Il blocco letto da GET /v1/me. Quello visto in un rifiuto resta finché una lettura partita dopo il rifiuto non
    /// dice che non c'è più.
    private func applyTrialEnded(_ lock: AriaTrialEnded?, startedAt: ContinuousClock.Instant) {
        let wasLocked = isTrialLocked
        if lock != trialEnded { trialEnded = lock }
        let readAfterRefusal = lastTrialRefusalAt.map { startedAt >= $0 } ?? true
        if readAfterRefusal, trialEndedRefusal != nil { trialEndedRefusal = nil }
        if wasLocked, !isTrialLocked {
            unlockedAt = .now
            AriaAuthTrace.step("trial.unlocked")
            Task { await reloadAfterUnlock() }
        } else if !wasLocked, isTrialLocked {
            AriaAuthTrace.step("trial.locked", "me")
        }
    }

    /// Sbloccata: stabilimenti e crediti si rileggono (durante il blocco rispondevano 402).
    /// Per qualche secondo un altro processo del server può rispondere ancora 402 (contratto §3): se gli stabilimenti
    /// sono stati rifiutati così, si richiedono una volta sola a tolleranza scaduta, o un'app aperta da bloccata
    /// resterebbe senza stabilimenti.
    private func reloadAfterUnlock() async {
        let companyId = activeCompanyId
        var loaded = await reloadPlantsAfterUnlock()
        usage.companyChanged()
        guard !loaded else { return }
        try? await Task.sleep(for: unlockRetryDelay)
        guard isSignedIn, !isTrialLocked, companyId == activeCompanyId else { return }
        loaded = await reloadPlantsAfterUnlock()
        if loaded { usage.companyChanged() }
    }

    /// `false` solo se il blocco ha rifiutato l'elenco: ogni altro esito (anche un errore di rete) non si riprova qui.
    private func reloadPlantsAfterUnlock() async -> Bool {
        do {
            await prepareCompany(activeCompanyId)
            return try await fetchPlants()
        } catch {
            AriaAuthTrace.failure("trial.unlock.plants", error)
            return true
        }
    }

    /// Azienda lasciata, o uscita: il blocco di fine prova non passa alla prossima.
    private func clearTrialLock() {
        if trialEnded != nil { trialEnded = nil }
        if trialEndedRefusal != nil { trialEndedRefusal = nil }
        lastTrialRefusalAt = nil
        unlockedAt = nil
    }

    /// La scelta del piano è andata (200): il server ha già sbloccato l'azienda. Il blocco si rilegge da GET /v1/me e
    /// la schermata si toglie quando `trialEnded` torna `null` (contratto §4): se un altro processo del server non lo
    /// sa ancora, ci pensa la rilettura della schermata del blocco. Per `unlockGrace` un 402 in ritardo non riblocca.
    func planChosen() async {
        unlockedAt = .now
        await refreshMembership()
    }

    func selectPlant(_ id: String?) async {
        await api.context.setPlant(id)
        activePlantId = id
    }

    /// Dopo una modifica agli stabilimenti (sezione Plants): l'elenco condiviso si richiede al server.
    func reloadPlants() async throws {
        try await loadPlants(for: activeCompanyId)
    }

    private func loadPlants(for companyId: String?) async throws {
        await prepareCompany(companyId)
        try await fetchPlants()
    }

    /// Azienda scelta: stabilimenti (GET /v1/plants) e diritti (GET /v1/me) si leggono insieme, dopo che l'azienda è
    /// attiva nel contesto. Lo stato finale è quello di prima: gli stabilimenti si applicano per primi e, se la loro
    /// lettura fallisce, l'errore esce senza toccare i diritti.
    private func loadCompanyData(for companyId: String?) async throws {
        await prepareCompany(companyId)
        guard isSignedIn, let readFor = activeCompanyId else {
            try await fetchPlants()
            await refreshMembership()
            return
        }
        let started = ContinuousClock.now
        async let me = readMe()
        do {
            try await fetchPlants()
        } catch {
            _ = await me
            throw error
        }
        await applyMembership(await me, for: readFor, startedAt: started)
    }

    /// La parte che va prima di ogni lettura dell'azienda: contesto, diritti e vocabolario dell'altra azienda spariscono.
    private func prepareCompany(_ companyId: String?) async {
        // Il vocabolario della dettatura è dell'azienda: con un'altra si richiede.
        if companyId != activeCompanyId {
            dictationSupport = nil
            membership = nil
            access = nil
            clearTrialLock()
            await api.context.setAccess(version: nil, followsRole: false)
        }
        let companyChanged = companyId != activeCompanyId
        await api.context.setCompany(companyId)
        activeCompanyId = companyId
        // Un'altra azienda (o il primo avvio dopo l'accesso): i crediti dell'altra non valgono, si rileggono (contratto 3.6).
        if companyChanged || !didBootstrap { usage.companyChanged() }
    }

    /// `false` se il blocco di fine prova ha rifiutato l'elenco (gli stabilimenti restano quelli di prima).
    @discardableResult
    private func fetchPlants() async throws -> Bool {
        if activeCompanyId == nil {
            plants = []
        } else {
            do {
                plants = try await api.get("v1/plants")
            } catch AriaError.trialEnded {
                // Azienda bloccata: l'avvio finisce lo stesso (GET /v1/me dice il blocco) e lo stabilimento scelto
                // resta, per quando un piano la riapre.
                return false
            } catch AriaError.http where api.auth.isMobileSession {
                // Elenco non disponibile: i lavori non hanno bisogno dello stabilimento, la chat sì.
                plants = []
            }
        }
        await selectPlant(plants.first { $0.id == activePlantId }?.id ?? plants.first?.id)
        return true
    }

    // MARK: Chat

    /// I chip di una chat vuota (GET /v1/chat/suggestions, nella lingua dell'app). Vuoto da scollegati, se il
    /// server non ne ha o non risponde: i chip semplicemente non ci sono. Un 403 `operation_forbidden` li
    /// nasconde per il resto della sessione.
    func suggestions() async -> [String] {
        guard isSignedIn, isAvailable(.suggestions) else { return [] }
        do {
            return try await AriaChatAPI(api: api).suggestions()
        } catch {
            markUnavailable(.suggestions, ifRefused: error)
            return []
        }
    }

    /// Dettatura sul server e vocabolario dell'azienda, chiesti una volta (all'apertura del composer).
    /// Senza risposta vale `.unavailable`: resta il riconoscimento sul telefono, e si richiede la volta dopo.
    func dictation() async -> AriaDictationSupport {
        if let dictationSupport { return await dictationSupport.value }
        let audio = AriaAudioAPI(api: api)
        let task = Task<AriaDictationSupport, Never> {
            async let capabilities = audio.capabilities()
            async let vocabulary = audio.vocabulary()
            // Il vocabolario aiuta il riconoscitore sul telefono anche senza la dettatura sul server.
            let terms = (try? await vocabulary) ?? []
            guard let capabilities = try? await capabilities else {
                return AriaDictationSupport(capabilities: .unavailable, vocabulary: terms, fetched: false)
            }
            return AriaDictationSupport(capabilities: capabilities, vocabulary: terms)
        }
        dictationSupport = task
        let support = await task.value
        // Solo una risposta mancata si richiede la volta dopo; "dettatura spenta" detto dal server vale.
        if !support.fetched, dictationSupport == task { dictationSupport = nil }
        return support
    }

    func handle(_ error: any Error) {
        // Sessione ancora chiusa da Face ID: la schermata di sblocco è già davanti, niente da mostrare.
        if case .locked? = error as? AriaError { return }
        // Fine prova: il blocco è la sua schermata. Mai un errore globale, mai un'uscita.
        if case .trialEnded(let lock)? = error as? AriaError {
            noteTrialEnded(lock)
            return
        }
        if case .signedOut? = error as? AriaError {
            isSignedIn = false
            didBootstrap = false
            setMobileAccount(nil)
            setSigningUp(false)
        }
        lastError = error.localizedDescription
    }
}

/// Le funzioni della guida "operator member parity" (20/10/2026): su un backend precedente rispondono
/// 403 `operation_forbidden` e si nascondono.
nonisolated enum AriaServerFeature: Hashable, Sendable {
    case suggestions
    case contextMeter
    case dictation
    case memoryConfirm
    case factTranslation
    case closeout
    case report
}

/// Cosa sa fare la dettatura su questo server.
nonisolated struct AriaDictationSupport: Sendable, Equatable {
    let capabilities: AriaDictationCapabilities
    /// Codici e termini dell'azienda per il riconoscitore sul telefono.
    let vocabulary: [String]
    /// `false` se le capacità non sono arrivate (rete, backend senza la rotta): si richiedono la volta dopo.
    var fetched = true

    static let none = AriaDictationSupport(capabilities: .unavailable, vocabulary: [], fetched: false)

    var transcribes: Bool { capabilities.available }
    var polishes: Bool { capabilities.polish == true }
    /// La registrazione più grande che si manda (in byte); oltre resta il testo del telefono.
    var maxAudioBytes: Int? { capabilities.maxAudioMb.map { Int($0 * 1_000_000) } }
}
