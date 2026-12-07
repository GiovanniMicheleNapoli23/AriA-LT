//
//  AriaShellView.swift
//  AriaLite
//
//  Created by Giovanni Michele on 26/09/26.
//
//  Navigazione come Claude mobile: la chat è la schermata principale e tutte le
//  sezioni (Chat, Task, Calendario, conversazioni fissate e recenti)
//  stanno in una sidebar che si apre dal pulsante ☰ o trascinando dal bordo sinistro.
//  Un account della piattaforma (admin) vede le sezioni della web al posto di Task e Calendario; l'operatore
//  ha Task e Calendario più una parte di quelle sezioni (vedi AriaSidebarSections).
//  Il pannello principale scivola a destra con gli angoli arrotondati.
//

import SwiftUI

nonisolated enum AriaDestination: Hashable, Sendable {
    case chat
    case chats
    // Operatore
    case tasks
    case calendar
    // Sezioni della web (l'operatore ne vede una parte)
    case adminDocuments
    case adminAgentStudio
    case adminMarketplace
    case adminExtractionReview
    case adminLearnedKnowledge
    case adminScenarioAnalysis
    case adminCrafted
    case adminWorkOrders
    case adminMaintenance
    case adminInspections
    case adminTaskboard
    case assets
    case spareParts
    case adminAlarms
    case adminPurchaseOrders
    case adminVendors
    case adminReports
    case adminUsage
    case adminPlants
    case adminCategories
    case adminTeams
    /// Users: le persone e (vista Roles) i ruoli, l'ex sezione Roles & Rights.
    case adminUsers
}

/// Stato di apertura della sidebar: un modello osservabile al posto di una closure
/// nell'ambiente, così le viste che leggono il controller non invalidano a ogni render.
@MainActor
@Observable
final class AriaSidebarController {
    private(set) var isOpen = false

    func setOpen(_ open: Bool) {
        if open {
            UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        }
        withAnimation(.snappy(duration: 0.3)) { isOpen = open }
    }
}

extension EnvironmentValues {
    /// Apre la sidebar: il pulsante ☰ di ogni sezione lo legge da qui.
    @Entry var sidebarController: AriaSidebarController?
    /// Apre una conversazione nella chat principale (per id di sessione): le sezioni lo usano per "Apri la chat".
    @Entry var openChatSession: AriaOpenChatSessionAction?
    /// I connettori per il pulsante sotto il campo della chat; `nil` se il Marketplace non è offerto.
    @Entry var chatConnectors: AriaChatConnectorsAccess?
}

/// Cosa serve al pulsante dei connettori della chat: la lista (quella del Marketplace) e come aprire il Marketplace
/// già filtrato sui connettori. Due istanze con lo stesso Marketplace valgono come uguali (l'azione è sempre la stessa).
struct AriaChatConnectorsAccess: Equatable {
    let marketplace: AdminMarketplaceViewModel
    let open: @MainActor () -> Void

    static func == (lhs: Self, rhs: Self) -> Bool { lhs.marketplace === rhs.marketplace }
}

/// L'azione dietro `openChatSession`, come `OpenURLAction`: si chiama con l'id della sessione. Una closure
/// nell'environment non si confronta e invaliderebbe chi la legge a ogni aggiornamento; questa fa sempre
/// la stessa cosa (apre la sessione nella chat principale), quindi due istanze valgono come uguali.
struct AriaOpenChatSessionAction: Equatable {
    let open: @MainActor (String) -> Void

    func callAsFunction(_ sessionId: String) { open(sessionId) }

    static func == (lhs: Self, rhs: Self) -> Bool { true }
}

/// Pulsante ☰ da mettere in alto a sinistra nella toolbar di ogni sezione.
struct AriaSidebarButton: View {
    @Environment(\.sidebarController) private var sidebarController

    var body: some View {
        Button("Menu", systemImage: "line.3.horizontal") {
            sidebarController?.setOpen(true)
        }
    }
}

struct AriaShellView: View {
    let user: User
    @Environment(AppViewModel.self) private var viewModel
    @Environment(\.scenePhase) private var scenePhase

    @State private var destination: AriaDestination = .chat
    @State private var sidebar = AriaSidebarController()
    /// Cambia a ogni "Nuova chat" dalla sidebar: la chat riparte da capo (fonte, bozza, scroll).
    @State private var chatID = UUID()
    @State private var showSettings = false
    @State private var showConnection = false
    /// La ricerca della schermata Chat è attiva (la lente della sidebar la apre).
    @State private var searchingChats = false
    /// Ritorni in primo piano veri e notifiche a raffica: tempi e conteggi, che non ridisegnano la shell.
    @State private var lifecycle = AriaShellLifecycle()

    private var chat: AriaAgentChat { viewModel.mainChat }
    private var store: AriaSessionStore { viewModel.sessions }
    /// Task assegnati e disponibilità sono solo dell'operatore.
    private var isOperator: Bool { viewModel.backend.usesOperatorLayout }
    /// Una push toccata si apre ad app sbloccata e con le aziende lette (o da leggere: lo fa AriaPushTapRouter).
    private var pushTapReady: Bool {
        viewModel.notifications.pendingTap != nil && viewModel.lock == .none && !viewModel.backend.isLoading
    }
    /// Le sezioni che la sidebar offre ora: cambiano coi diritti letti da GET /v1/me.
    private var offered: Set<AriaDestination> {
        AriaSidebarSections.destinations(operatorLayout: isOperator, rights: viewModel.backend.rights,
                                         usageVisible: viewModel.backend.usageEntryVisible)
    }

    var body: some View {
        // Le sezioni offerte si calcolano una volta per ridisegno (connettori e giro guidato le leggono entrambi).
        let sections = self.offered
        AriaShellStage(
            controller: sidebar,
            side: AriaSidebar(
                user: user,
                destination: destination,
                actions: AriaSidebarActions(
                    select: select,
                    openSession: openSession,
                    searchChats: searchChats,
                    newChat: newChat,
                    showSettings: { showSettings = true },
                    showConnection: { showConnection = true }
                )
            ),
            panel: content
        )
        .background(Color.liteSidebar.ignoresSafeArea())
        .environment(\.sidebarController, sidebar)
        .environment(\.openChatSession, AriaOpenChatSessionAction(open: openSession(id:)))
        .environment(\.chatConnectors, sections.contains(.adminMarketplace)
                     ? AriaChatConnectorsAccess(marketplace: viewModel.adminMarketplace, open: openConnectors) : nil)
        .modifier(AriaSetupTourWiring(
            tour: viewModel.setupTour,
            account: user.username,
            isOperator: isOperator,
            membershipRead: viewModel.backend.membership != nil,
            access: AriaSetupTourAccess(backend: viewModel.backend, offered: sections),
            locked: viewModel.lock != .none,
            onStep: { step in
                // "Invita" indica "Add user", che sta nella vista Users della sezione.
                if step == .invite { viewModel.adminUsersSection.showUsers() }
                select(step.destination)
            },
            onFinish: { select(.chat) }
        ))
        .sensoryFeedback(.impact(weight: .light), trigger: sidebar.isOpen)
        .onAppear { AriaAuthTrace.step("shell.appear") }
        .task(id: viewModel.backend.isReady) { await store.load() }
        // Riaperta l'app con la sessione salvata, azienda e sito tornano da UserDefaults ma l'elenco delle aziende e
        // dei siti no: si legge subito (dopo Face ID), non solo quando lo chiede una schermata (Aria server, banner
        // della chat). Senza, il filtro "Site" dei Documenti e le scelte del sito nei moduli restano vuoti.
        .task(id: viewModel.lock == .none) {
            guard viewModel.lock == .none else { return }
            await viewModel.backend.bootstrapIfNeeded()
        }
        // Disponibilità e lavori all'apertura e a ogni ritorno in primo piano. Anche quando il layout dell'operatore
        // arriva dopo l'avvio (un membro entrato col link della web: `membership.restricted` letta dal bootstrap).
        .task(id: isOperator) {
            guard isOperator else { return }
            await viewModel.ariaWorkOrders.sync()
        }
        // Le push sono di tutti. Il permesso aspetta la risposta dell'utente (la prima volta): i lavori non lo aspettano.
        .task { await viewModel.enablePush() }
        // Il ruolo ridà `work_orders` (pausa finita): la coda rimasta sul telefono parte e le liste si rileggono.
        .onChange(of: viewModel.backend.rights.has(.workOrders)) { _, granted in
            guard isOperator, granted else { return }
            Task { await viewModel.ariaWorkOrders.sync() }
        }
        // Una sezione tolta dal ruolo mentre è aperta: si torna alla chat. Users resta aperta (in caricamento)
        // finché GET /v1/me non risponde: un `access` non letto non vuol dire "niente accesso".
        .onChange(of: sections) { _, offered in
            guard destination != .chat, destination != .chats, !offered.contains(destination) else { return }
            guard destination != .adminUsers || viewModel.backend.access != nil else { return }
            select(.chat)
        }
        // Users: l'elenco ha risposto 403 (o la sessione è finita per l'azienda). Se restano i ruoli la sezione
        // mostra quelli; altrimenti si chiude (§2).
        .onChange(of: viewModel.adminUsers.isClosed) { _, closed in
            if closed, destination == .adminUsers, !viewModel.adminUsersSection.rolesOpen { select(.chat) }
        }
        // Usage: 403 `operation_forbidden` o rotte assenti, la sezione si chiude (contratto Usage §7).
        .onChange(of: viewModel.adminUsage.isClosed) { _, closed in
            if closed, destination == .adminUsage { select(.chat) }
        }
        // I diritti non si rileggono a intervalli: solo quando succede qualcosa (sidebar aperta, sezione scelta,
        // ritorno in primo piano, `X-Access-Version` nuovo o 403 su una chiamata) o con il pull-to-refresh.
        // Aprendo la sidebar (le sezioni che il ruolo concede) o una sezione (i suoi pulsanti) non si aspetta il giro.
        .onChange(of: sidebar.isOpen) { _, open in
            guard open else { return }
            Task { await viewModel.backend.refreshMembershipIfStale() }
            // Le recenti si rileggono se hanno qualche decina di secondi, o se la chat aperta non ha ancora il suo
            // titolo (una chat appena iniziata lo prende qui); tirando la sidebar si rileggono sempre.
            let openChat = chat.messages.isEmpty ? nil : chat.sessionId
            Task { await store.loadIfNeeded(activeSessionId: openChat) }
        }
        .onChange(of: destination) { _, _ in
            Task { await viewModel.backend.refreshMembershipIfStale() }
        }
        .onChange(of: scenePhase) { _, phase in
            // Uscendo dall'app le modifiche ai lavori ancora sul telefono partono subito.
            if phase == .background, isOperator {
                Task { await viewModel.ariaWorkOrders.flushForBackground() }
            }
            // Control Center, Face ID e i fogli di sistema passano da `.inactive` e tornano `.active`: non è un ritorno.
            guard let foreground = lifecycle.phaseChanged(phase) else { return }
            // Ritorno in primo piano: membership e diritti si rileggono (non più di una volta ogni 30 s): niente
            // nuovo accesso per un ruolo cambiato.
            Task { await viewModel.backend.refreshMembershipIfStale(maxAge: AriaShellLifecycle.membershipMaxAge) }
            // Usage aperta: al ritorno in primo piano si rileggono cruscotto e saldo (contratto Usage §3.1).
            if destination == .adminUsage { Task { await viewModel.adminUsage.refresh() } }
            // Il permesso dato (o tolto) più tardi da Impostazioni, o un token cambiato da APNs: dopo un vero
            // background. Non aspetta il permesso (né i lavori aspettano lui).
            if foreground.fromBackground { Task { await viewModel.enablePush() } }
            Task { await viewModel.notifications.clearBadge() }
            guard isOperator else { return }
            Task { await viewModel.ariaWorkOrders.sync() }
        }
        // Notifica toccata (anche quella che ha aperto l'app): azienda, sezione e "letta" li decide AriaPushTapRouter.
        .onChange(of: pushTapReady, initial: true) { _, ready in
            guard ready, let tap = viewModel.notifications.takeTap() else { return }
            Task {
                guard let target = await viewModel.pushTaps.open(tap) else { return }
                // Un connettore: il Marketplace sui soli connettori.
                if target == .adminMarketplace, tap.subjectType == AriaPushSubject.connector.rawValue {
                    openConnectors()
                } else {
                    select(target)
                }
            }
        }
        // Lavoro arrivato con l'app aperta: la lista dell'operatore si aggiorna da sola.
        .onChange(of: viewModel.notifications.lastWorkOrderArrival) { _, arrival in
            guard arrival != nil, isOperator else { return }
            // Più notifiche a raffica fanno un solo aggiornamento.
            lifecycle.workOrderArrived { await viewModel.ariaWorkOrders.refresh() }
        }
        .sheet(isPresented: $showSettings) {
            SettingsSheet(user: user, viewModel: viewModel)
        }
        .sheet(isPresented: $showConnection) {
            AriaConnectionSheet(backend: viewModel.backend)
        }
    }

    // MARK: - Contenuto

    @ViewBuilder
    private var content: some View {
        switch destination {
        case .chat:
            AIChatView()
                .id(chatID)
                .safeAreaInset(edge: .top, spacing: 0) {
                    if isOperator, viewModel.backend.rights.isPaused {
                        AriaAccessPausedBanner()
                            .padding(.horizontal, 16)
                            .padding(.vertical, 8)
                    }
                }
        case .chats:
            AriaChatHistoryView(chat: chat, store: store, backend: viewModel.backend,
                                isSearching: $searchingChats, onOpen: openSession, onNewChat: newChat,
                                onConnect: { showConnection = true })
        case .calendar:
            AriaCalendarView(store: viewModel.ariaWorkOrders)
        case .tasks:
            AriaWorkOrdersView(store: viewModel.ariaWorkOrders)
        case .adminDocuments:
            AdminDocumentsView(viewModel: viewModel.adminDocuments)
        case .adminAgentStudio:
            AdminAgentStudioView(viewModel: viewModel.adminAgentStudio)
        case .adminMarketplace:
            AdminMarketplaceView(viewModel: viewModel.adminMarketplace)
        case .adminExtractionReview:
            AdminExtractionReviewView(viewModel: viewModel.adminExtractionReview)
        case .adminLearnedKnowledge:
            AdminLearnedKnowledgeView(viewModel: viewModel.adminLearnedKnowledge)
        case .adminScenarioAnalysis:
            AdminScenarioAnalysisView(viewModel: viewModel.adminScenarioAnalysis)
        case .adminCrafted:
            AdminCraftedView(viewModel: viewModel.adminCrafted)
        case .adminWorkOrders:
            AdminWorkOrdersView(viewModel: viewModel.adminWorkOrders)
        case .adminMaintenance:
            AdminMaintenanceView(viewModel: viewModel.adminMaintenance)
        case .adminInspections:
            AdminInspectionsView(viewModel: viewModel.adminInspections)
        case .adminTaskboard:
            AdminTaskboardView(viewModel: viewModel.adminTaskboard)
        case .assets:
            AdminAssetsView(viewModel: viewModel.adminAssets)
        case .spareParts:
            AdminSparePartsView(viewModel: viewModel.adminSpareParts)
        case .adminPurchaseOrders:
            AdminPurchaseOrdersView(viewModel: viewModel.adminPurchaseOrders)
        case .adminVendors:
            AdminVendorsView(viewModel: viewModel.adminVendors)
        case .adminAlarms:
            AdminAlarmsView(viewModel: viewModel.adminAlarms)
        case .adminReports:
            AdminReportsView(viewModel: viewModel.adminReports)
        case .adminUsage:
            AdminUsageView(viewModel: viewModel.adminUsage, billing: viewModel.adminUsageBilling)
        case .adminPlants:
            AdminPlantsView(viewModel: viewModel.adminPlants)
        case .adminCategories:
            AdminCategoriesView(viewModel: viewModel.adminCategories)
        case .adminTeams:
            AdminTeamsView(viewModel: viewModel.adminTeams)
        case .adminUsers:
            AdminUsersSectionView(section: viewModel.adminUsersSection, users: viewModel.adminUsers,
                                  roles: viewModel.adminRoles)
        }
    }

    // MARK: - Azioni

    private func select(_ target: AriaDestination) {
        destination = target
        searchingChats = false
        sidebar.setOpen(false)
    }

    /// Da "Manage connectors" nel popover della chat: il Marketplace sui soli connettori (una ricerca o un filtro rimasti
    /// da prima non devono nasconderli).
    private func openConnectors() {
        let marketplace = viewModel.adminMarketplace
        marketplace.searchText = ""
        marketplace.clearFilters()
        marketplace.select(kind: .connector)
        select(.adminMarketplace)
    }

    private func searchChats() {
        select(.chats)
        searchingChats = true
    }

    private func openSession(_ session: AriaSessionSummary) {
        openSession(id: session.sessionId)
    }

    private func openSession(id sessionId: String) {
        destination = .chat
        sidebar.setOpen(false)
        guard sessionId != chat.sessionId || chat.messages.isEmpty else { return }
        Task { await chat.open(sessionId: sessionId) }
    }

    private func newChat() {
        chat.newConversation()
        chatID = UUID()
        destination = .chat
        sidebar.setOpen(false)
    }
}

/// Il palcoscenico della shell: la sidebar sotto, il pannello sopra che scivola a destra. Solo qui si legge il
/// trascinamento (`dragX`) e lo stato di apertura: a ogni fotogramma si rivalutano offset, velo, ritaglio e ombra,
/// non la shell né le sezioni. Sidebar e pannello arrivano già costruiti dalla shell e sono valori memorizzati
/// (stesse closure a ogni fotogramma), quindi SwiftUI non ne rilancia il corpo.
private struct AriaShellStage<Side: View, Panel: View>: View {
    let controller: AriaSidebarController
    let side: Side
    let panel: Panel

    @Environment(AppViewModel.self) private var viewModel
    @State private var dragX: CGFloat = 0

    /// Da quanto vicino al bordo sinistro parte il trascinamento che apre la sidebar.
    private let edgeWidth: CGFloat = 30

    var body: some View {
        GeometryReader { geo in
            let width = min(geo.size.width * 0.82, 360)
            let offset = min(max((controller.isOpen ? width : 0) + dragX, 0), width)
            let progress = offset / width

            ZStack(alignment: .leading) {
                side
                    .frame(width: width)
                    .offset(x: (progress - 1) * 60)
                    .opacity(0.3 + 0.7 * progress)

                main(progress: progress, safeArea: geo.safeAreaInsets)
                    // Il pannello disegna anche nell'area sicura a sinistra (notch in orizzontale):
                    // scivola oltre anche quella, se no copre la sidebar.
                    .offset(x: offset + progress * geo.safeAreaInsets.leading)
            }
            .gesture(sidebarPan(width: width, leadingInset: geo.safeAreaInsets.leading))
        }
    }

    // MARK: - Pannello principale

    private func main(progress: CGFloat, safeArea: EdgeInsets) -> some View {
        let shape = RoundedRectangle(cornerRadius: 44 * progress, style: .continuous)
        return panel
            .overlay {
                // A sidebar chiusa niente velo: non c'è un livello in più da comporre.
                if progress > 0 {
                    Color.litePanelVeil
                        .opacity(0.45 * progress)
                        .ignoresSafeArea()
                        .allowsHitTesting(false)
                }
            }
            // Ritaglio fin sotto la status bar: il pannello è tutto lo schermo. `clipShape` al posto di `mask`
            // (niente passaggio offscreen sull'intera schermata); la forma esce dai bordi quanto l'area sicura.
            .clipShape(AriaPanelShape(cornerRadius: 44 * progress, outsets: safeArea))
            .background {
                // L'ombra solo mentre il pannello scorre: a riposo basta lo sfondo.
                if progress > 0 {
                    shape
                        .fill(Color.liteBackground)
                        .shadow(color: .black.opacity(0.12 * progress), radius: 24, x: -4)
                        .ignoresSafeArea()
                } else {
                    Color.liteBackground.ignoresSafeArea()
                }
            }
            .overlay {
                // Aperta la sidebar, il pannello non si usa: un tocco lo richiude.
                if controller.isOpen {
                    Color.clear
                        .contentShape(Rectangle())
                        .ignoresSafeArea()
                        .onTapGesture { controller.setOpen(false) }
                }
            }
    }

    // MARK: - Trascinamento

    /// Un pan di UIKit e non un `DragGesture` simultaneo: quando parte annulla il tocco sotto il dito, così una
    /// riga del contenuto o della sidebar non scatta al rilascio (AriaSidebarPan).
    private func sidebarPan(width: CGFloat, leadingInset: CGFloat) -> AriaSidebarPan {
        AriaSidebarPan(
            accepts: { point in isSidebarTouch(at: point.x - leadingInset) },
            isOpen: controller.isOpen,
            onChange: { dragX = $0 },
            onEnd: { landing in
                withAnimation(.snappy(duration: 0.3)) { dragX = 0 }
                guard let landing else { return }
                controller.setOpen((controller.isOpen ? width : 0) + landing > width / 2)
            }
        )
    }

    /// A sidebar aperta ovunque, a sidebar chiusa solo dal bordo sinistro (lo scroll resta dei contenuti).
    private func isSidebarTouch(at x: CGFloat) -> Bool {
        // Il giro guidato blocca la sidebar finché dura (la prima volta è obbligatorio).
        guard !viewModel.setupTour.isActive else { return false }
        return controller.isOpen || x < edgeWidth
    }
}

/// Il rettangolo arrotondato del pannello, allargato dell'area sicura: come `shape.ignoresSafeArea()` ma
/// utilizzabile in `clipShape`.
nonisolated private struct AriaPanelShape: Shape {
    var cornerRadius: CGFloat
    var outsets: EdgeInsets

    var animatableData: CGFloat {
        get { cornerRadius }
        set { cornerRadius = newValue }
    }

    func path(in rect: CGRect) -> Path {
        let full = CGRect(x: rect.minX - outsets.leading, y: rect.minY - outsets.top,
                          width: rect.width + outsets.leading + outsets.trailing,
                          height: rect.height + outsets.top + outsets.bottom)
        return Path(roundedRect: full, cornerRadius: cornerRadius, style: .continuous)
    }
}

#Preview {
    AriaShellView(user: User(id: UUID(), username: "operator@example.com", name: "Operator"))
        .environment(AppViewModel())
}
