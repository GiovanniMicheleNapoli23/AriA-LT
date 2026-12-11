//
//  AdminWorkOrdersViewModel.swift
//  AriaLite
//
//  Created by Giovanni Michele on 22/10/26.
//
//  Gli ordini di lavoro dell'azienda, come la pagina /work-orders della web: lista, dettaglio, creazione e modifica.
//  Vive in AppViewModel: i dati restano fra un cambio di sezione e l'altro.
//  La lista è dello stabilimento attivo (`plant_id`), si filtra sul server per gruppo di stato, stato, priorità,
//  tipo e assegnatario ("Assigned to me" compreso) e si cerca per titolo, tag e zona sulle pagine già scaricate,
//  che si possono anche ordinare. Le pagine arrivano a 50 alla volta, scorrendo. Dalle righe si cambia lo stato
//  (swipe e menu contestuale) con AdminWorkOrderQuickActions.
//

import Foundation
import Observation

@MainActor
@Observable
final class AdminWorkOrdersViewModel {
    let backend: AriaBackend
    /// Persone, squadre e asset: nomi per la lista, scelte per il form.
    let directory: AdminWorkOrderDirectory

    private(set) var orders: [AdminWorkOrder] = [] {
        didSet { invalidateRows() }
    }
    private(set) var filters = AdminWorkOrderFilters()
    /// Solo sulle pagine scaricate: la rotta non ordina.
    var sort: AdminWorkOrderSort = .newest {
        didSet { if sort != oldValue { invalidateRows() } }
    }
    /// Il testo del campo di ricerca: la lista si rifiltra solo quando `appliedQuery` lo raggiunge.
    var searchText = "" {
        didSet { searchTextChanged() }
    }
    /// La ricerca applicata (senza spazi ai bordi): segue `searchText` dopo una breve pausa, subito se si svuota.
    private(set) var appliedQuery = "" {
        didSet { if appliedQuery != oldValue { invalidateRows() } }
    }
    /// Cambio di stato, completamento e assegnazione automatica dalle righe.
    let actions: AdminWorkOrderQuickActions

    private(set) var hasLoaded = false
    private(set) var isLoading = false
    private(set) var isLoadingMore = false
    private(set) var canLoadMore = false
    /// Errore dell'ultimo caricamento (o del caricamento di altre pagine).
    private(set) var errorMessage: String?
    /// Il ruolo non può leggere gli ordini: niente "riprova", si spiega.
    private(set) var isForbidden = false

    /// Il form di creazione aperto (sheet).
    var createForm: AdminWorkOrderFormViewModel?
    /// Ordine toccato in una notifica push, in attesa che la lista lo apra (AriaPushTapRouter).
    var openRequest: String?

    static let pageSize = 50

    /// Ogni nuovo caricamento da capo invalida le risposte dei precedenti ancora in volo.
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var loadTask: Task<Void, Never>?
    /// Lo stabilimento della lista mostrata: se cambia, si ricarica.
    @ObservationIgnored private var loadedPlantId: String?
    @ObservationIgnored private let searchDebouncer = AriaDebouncer()
    /// Cambia a ogni modifica di ordini, ordinamento o ricerca: invalida le righe in cache.
    private(set) var rowsVersion = 0
    @ObservationIgnored private var rowsCache: RowsCache?

    init(backend: AriaBackend) {
        self.backend = backend
        directory = AdminWorkOrderDirectory(backend: backend)
        actions = AdminWorkOrderQuickActions(backend: backend)
        actions.onUpdated = { [weak self] order in self?.didUpdate(order) }
        actions.onReload = { [weak self] id in await self?.refreshOrder(id) }
    }

    private var api: AdminWorkOrdersAPI { AdminWorkOrdersAPI(api: backend.api) }

    /// All'uscita dall'account: non resta niente dell'azienda precedente.
    func reset() {
        loadTask?.cancel()
        generation += 1
        searchDebouncer.cancel()
        orders = []
        filters = AdminWorkOrderFilters()
        sort = .newest
        searchText = ""
        appliedQuery = ""
        actions.reset()
        hasLoaded = false
        isLoading = false
        isLoadingMore = false
        canLoadMore = false
        errorMessage = nil
        isForbidden = false
        createForm = nil
        openRequest = nil
        loadedPlantId = nil
        directory.reset()
    }

    // MARK: Righe

    /// Le righe a schermo: filtrate, ordinate e pronte, ricalcolate solo se cambiano dati, ordinamento, ricerca o anagrafica.
    var rows: [AdminWorkOrderRowItem] {
        let base = rowsSnapshot.rows
        // Le righe con un cambio di stato in volo si segnano al momento: la cache non le conosce.
        let busy = actions.busyIds
        guard !busy.isEmpty else { return base }
        return base.map { item in
            guard busy.contains(item.id) else { return item }
            var busyItem = item
            busyItem.isBusy = true
            return busyItem
        }
    }

    private struct RowsKey: Equatable {
        let version: Int
        let directory: Int
    }

    private final class RowsCache {
        let key: RowsKey
        let rows: [AdminWorkOrderRowItem]
        /// L'id dell'ultima riga, per capire quando caricare la pagina dopo.
        let lastId: String?

        init(key: RowsKey, rows: [AdminWorkOrderRowItem]) {
            self.key = key
            self.rows = rows
            lastId = rows.last?.id
        }
    }

    /// Letta dal body: registra ordini, ordinamento, ricerca (`rowsVersion`) e anagrafica (`revision`).
    private var rowsSnapshot: RowsCache {
        let key = RowsKey(version: rowsVersion, directory: directory.revision)
        if let rowsCache, rowsCache.key == key { return rowsCache }
        let built = RowsCache(key: key, rows: visibleOrders.map(row))
        rowsCache = built
        return built
    }

    private func invalidateRows() {
        rowsVersion += 1
    }

    /// La ricerca si applica dopo una pausa nella digitazione; svuotando il campo, subito.
    private func searchTextChanged() {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard query != appliedQuery else {
            searchDebouncer.cancel()
            return
        }
        if query.isEmpty {
            searchDebouncer.flush { appliedQuery = "" }
        } else {
            searchDebouncer.schedule { [weak self] in self?.appliedQuery = query }
        }
    }

    /// Gli ordini scaricati che corrispondono alla ricerca (titolo, tag dell'asset, zona), nell'ordine scelto.
    private var visibleOrders: [AdminWorkOrder] {
        let query = appliedQuery
        let matching = query.isEmpty ? orders
            : orders.filter { [$0.title, $0.assetTag, $0.zone].contains { $0?.localizedStandardContains(query) == true } }
        return sort.sorted(matching)
    }

    private func row(_ order: AdminWorkOrder) -> AdminWorkOrderRowItem {
        let steps = order.stepProgress.flatMap { $0.total > 0 ? $0 : nil }
        return AdminWorkOrderRowItem(
            order: order,
            status: order.status,
            priority: order.priority == .unknown ? nil : order.priority,
            place: AdminWorkOrderFormat.joined([order.assetTag, order.zone]),
            assignee: directory.assigneeName(for: order),
            due: order.isClosed ? nil : order.dueDate.map(AdminWorkOrderFormat.shortDate),
            isOverdue: order.isOverdue(),
            progress: steps?.fraction,
            progressText: steps.map { "\($0.reported)/\($0.total)" },
            isBusy: false
        )
    }

    var isSearching: Bool { !appliedQuery.isEmpty }

    /// Senza stabilimento la lista sarebbe di tutta l'azienda, e il form non saprebbe dove creare.
    var plantName: String? { backend.activePlantName }

    // MARK: Filtri

    var statusGroup: AdminWorkOrderStatusGroup { filters.statusGroup }
    var priority: AdminWorkOrderPriority? { filters.priority }

    /// L'id dell'account collegato, per "Assigned to me"; senza, il filtro non si offre.
    var myUserId: String? { backend.mobileAccount?.id }

    /// I filtri cambiano: la lista riparte da capo.
    func apply(_ filters: AdminWorkOrderFilters) {
        guard filters != self.filters else { return }
        self.filters = filters
        reload()
    }

    /// Un gruppo di stato toglie lo stato preciso, che lo renderebbe inutile.
    func select(_ group: AdminWorkOrderStatusGroup) {
        var next = filters
        next.statusGroup = group
        next.status = nil
        apply(next)
    }

    /// Tocca di nuovo la priorità scelta per toglierla.
    func toggle(_ level: AdminWorkOrderPriority) {
        var next = filters
        next.priority = filters.priority == level ? nil : level
        apply(next)
    }

    /// "Mine": gli ordini assegnati all'account collegato, o di nuovo tutti.
    func toggleMine() {
        var next = filters
        next.assignee = filters.assignee == .me ? .anyone : .me
        apply(next)
    }

    func clearFilters() {
        apply(AdminWorkOrderFilters(statusGroup: filters.statusGroup))
    }

    /// Le persone fra cui filtrare, senza l'account collegato (c'è "Assigned to me").
    var assigneeChoices: [AdminWorkOrderUser] {
        directory.activeUsers.filter { $0.id != myUserId }
    }

    /// Il nome sul chip "Filters" quando si filtra per una persona.
    var assigneeFilterName: String? {
        switch filters.assignee {
        case .anyone: nil
        case .me: String(localized: "Me")
        case .user(let id): directory.user(id)?.displayName ?? id
        }
    }

    private func query(offset: Int) -> AdminWorkOrderQuery {
        filters.query(plantId: backend.activePlantId, me: myUserId, limit: Self.pageSize, offset: offset)
    }

    // MARK: Caricamento

    /// All'apertura della sezione e al cambio di stabilimento; altrimenti resta quello che c'è.
    func loadIfNeeded() async {
        guard !hasLoaded || loadedPlantId != backend.activePlantId else { return }
        await load()
    }

    /// Pull-to-refresh: lista da capo e anagrafiche.
    func refresh() async {
        async let directory: Void = directory.load()
        await load()
        await directory
    }

    /// Un filtro è cambiato: la lista riparte da capo, la richiesta precedente si scarta.
    func reload() {
        loadTask?.cancel()
        loadTask = Task { await load() }
    }

    func load() async {
        generation += 1
        let current = generation
        let plantId = backend.activePlantId
        isLoading = true
        isLoadingMore = false
        errorMessage = nil
        Task { await directory.loadIfNeeded() }
        do {
            let page = try await api.list(query(offset: 0))
            guard current == generation else { return }
            orders = page
            canLoadMore = page.count >= Self.pageSize
            hasLoaded = true
            isForbidden = false
            loadedPlantId = plantId
        } catch {
            guard current == generation else { return }
            fail(error)
        }
        isLoading = false
    }

    /// Scorrendo fino all'ultima riga visibile arriva la pagina dopo.
    func loadMoreIfNeeded(after item: AdminWorkOrderRowItem) {
        guard item.id == rowsSnapshot.lastId else { return }
        loadMore()
    }

    func loadMore() {
        guard canLoadMore, !isLoading, !isLoadingMore else { return }
        let current = generation
        isLoadingMore = true
        Task {
            do {
                let page = try await api.list(query(offset: orders.count))
                guard current == generation else { return }
                // Fra una pagina e l'altra un ordine può spostarsi: niente doppioni.
                let known = Set(orders.map(\.id))
                orders += page.filter { !known.contains($0.id) }
                canLoadMore = page.count >= Self.pageSize
            } catch {
                guard current == generation else { return }
                fail(error)
            }
            isLoadingMore = false
        }
    }

    private func fail(_ error: any Error) {
        guard let message = AdminWorkOrderFailure.message(for: error, backend: backend) else { return }
        errorMessage = message
        isForbidden = AdminWorkOrderFailure.isForbidden(error)
        canLoadMore = false
    }

    // MARK: Modifiche dal dettaglio e dal form

    /// Un ordine salvato: si aggiorna la sua riga, o si toglie se non è più del gruppo mostrato.
    func didUpdate(_ order: AdminWorkOrder) {
        guard let index = orders.firstIndex(where: { $0.id == order.id }) else { return }
        if belongsToList(order) { orders[index] = order } else { orders.remove(at: index) }
    }

    func didCreate(_ order: AdminWorkOrder) {
        guard belongsToList(order), !orders.contains(where: { $0.id == order.id }) else { return }
        orders.insert(order, at: 0)
    }

    func didDelete(_ id: String) {
        orders.removeAll { $0.id == id }
    }

    /// Lo stesso filtro del server, applicato a un ordine appena salvato.
    private func belongsToList(_ order: AdminWorkOrder) -> Bool {
        if let plant = backend.activePlantId, let orderPlant = order.plantId, orderPlant != plant { return false }
        return filters.matches(order, me: myUserId)
    }

    /// Dopo l'assegnazione automatica: l'ordine si rilegge e la sua riga si aggiorna.
    private func refreshOrder(_ id: String) async {
        do {
            didUpdate(try await api.detail(id))
        } catch {
            if let message = AdminWorkOrderFailure.message(for: error, backend: backend) { errorMessage = message }
        }
    }

    // MARK: Azioni rapide

    func statusChoices(for item: AdminWorkOrderRowItem) -> [AdminWorkOrderStatus] { actions.statusChoices(for: item.order) }
    func leadingSwipe(for item: AdminWorkOrderRowItem) -> AdminWorkOrderStatus? { actions.leadingSwipe(for: item.order) }
    func canComplete(_ item: AdminWorkOrderRowItem) -> Bool { actions.canComplete(item.order) }
    func changeStatus(_ item: AdminWorkOrderRowItem, to status: AdminWorkOrderStatus) { actions.change(item.order, to: status) }
    var canAutoAssign: Bool { actions.canAutoAssign }
    func autoAssign(_ item: AdminWorkOrderRowItem) { Task { await actions.autoAssign(item.order) } }

    // MARK: Schermate figlie

    func startCreating() {
        createForm = AdminWorkOrderFormViewModel(mode: .create, backend: backend, directory: directory) { [weak self] order in
            self?.didCreate(order)
        }
    }

    func detailModel(for order: AdminWorkOrder) -> AdminWorkOrderDetailViewModel {
        AdminWorkOrderDetailViewModel(order: order, list: self)
    }

    /// Ordine toccato in una notifica: si legge, e la lista apre il suo dettaglio. `nil` se non c'è più, il ruolo
    /// non lo concede o la rete manca: resta la lista.
    func requestedRoute() async -> AdminWorkOrderRoute? {
        guard let id = openRequest else { return nil }
        // Si azzera a lettura finita: azzerarlo prima cambia l'id del task, e SwiftUI annulla la lettura in corso.
        defer { if openRequest == id { openRequest = nil } }
        guard let order = try? await api.detail(id) else { return nil }
        return AdminWorkOrderRoute(order: order)
    }
}
