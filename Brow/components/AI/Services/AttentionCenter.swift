import AppKit
import Combine
import Defaults
import KeyboardShortcuts

/// How a finished turn is announced.
enum FinishedStyle: String, CaseIterable, Defaults.Serializable {
    case pill, panel, off
}

/// Decides what may interrupt the user, and how much.
///
/// Only a request opens the panel, on one display. A finished turn is a glance in
/// the closed island. Neither happens for a session the user is looking at.
@MainActor
final class AttentionCenter: ObservableObject {
    static let shared = AttentionCenter()

    /// The panel should be open without the user having opened it.
    @Published private(set) var wantsPanel = false
    /// Goes up with each request worth opening for, so that a panel the user
    /// closed opens again for the next one.
    @Published private(set) var alerts = 0
    /// What just ended. The closed island shows it for a moment.
    @Published private(set) var finished: FinishedPeek?
    /// The display that was in use at the last alert.
    private(set) var screenUUID: String?

    /// The request on each card that is on screen, one card per open panel.
    private var cards: [UUID: UUID] = [:]
    private weak var store: ClaudeCodeStore?
    private let enableShortcuts: (Bool) -> Void

    private var known: Set<UUID> = []
    private var requestWantsPanel = false { didSet { updatePanel() } }
    private var finishedWantsPanel = false { didSet { updatePanel() } }
    private var finishedTask: Task<Void, Never>?
    private let peekTime: Duration
    /// A limit that was reached while something else is shown.
    private var nextLimit: FinishedPeek?
    private var subscriptions: Set<AnyCancellable> = []

    init(
        enableShortcuts: @escaping (Bool) -> Void = AttentionCenter.registerShortcuts,
        peekTime: Duration = .seconds(6)
    ) {
        self.enableShortcuts = enableShortcuts
        self.peekTime = peekTime
    }

    func start(store: ClaudeCodeStore = .shared) {
        guard subscriptions.isEmpty else { return }
        self.store = store
        enableShortcuts(false)
        store.$pending
            .sink { [weak self] pending in self?.requestsChanged(pending) }
            .store(in: &subscriptions)
        NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didActivateApplicationNotification)
            .sink { [weak self] _ in
                Task { @MainActor in await self?.appChanged(store: store) }
            }
            .store(in: &subscriptions)
        // Recording a new shortcut in Settings registers it at once.
        NotificationCenter.default.publisher(for: Notification.Name("KeyboardShortcuts_shortcutByNameDidChange"))
            .filter { ($0.userInfo?["name"] as? KeyboardShortcuts.Name)?.rawValue.hasPrefix("aiApproval") == true }
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.updateShortcuts() }
            .store(in: &subscriptions)
    }

    // MARK: - Requests

    /// A card can be read and clicked from now on.
    func cardAppeared(_ card: UUID, request: UUID) {
        cards[card] = request
        updateShortcuts()
    }

    func cardDisappeared(_ card: UUID) {
        cards[card] = nil
        updateShortcuts()
    }

    /// Shortcuts answer what the user can see, and nothing else.
    func answerByShortcut(_ answer: (ClaudeCodeStore, UUID) -> Void) {
        guard let store, let request = store.pending.first(where: { cards.values.contains($0.id) }) else { return }
        answer(store, request.id)
    }

    /// Global shortcuts take their keys from every other app, so these exist only
    /// while there is a card to answer.
    private func updateShortcuts() {
        guard store != nil else { return }
        enableShortcuts(!cards.isEmpty)
    }

    private nonisolated static func registerShortcuts(_ isOn: Bool) {
        let shortcuts: [KeyboardShortcuts.Name] = [.aiApprovalAllow, .aiApprovalAllowAlways, .aiApprovalDeny]
        if isOn { KeyboardShortcuts.enable(shortcuts) } else { KeyboardShortcuts.disable(shortcuts) }
    }

    private func requestsChanged(_ pending: [PendingApproval]) {
        let new = pending.filter { !known.contains($0.id) }
        known = Set(pending.map(\.id))
        if pending.isEmpty { requestWantsPanel = false }
        for request in new {
            Task { await alert(for: request, sound: true) }
        }
    }

    private func alert(for request: PendingApproval, sound: Bool) async {
        let target = request.sessionID.flatMap { AIAppModel.shared.state.sessionsByID[$0]?.jumpTarget }
        let isInFront = await SessionVisibility.isInFront(target)
        guard !isInFront, known.contains(request.id) else { return }
        if sound { AISoundEffects.play(.approvalArrived) }
        screenUUID = Self.screenInUse
        requestWantsPanel = true
        alerts += 1
    }

    /// A request that kept quiet because its terminal was in front is due once
    /// the user turns to something else.
    private func appChanged(store: ClaudeCodeStore) async {
        guard !requestWantsPanel, let request = store.pending.first else { return }
        await alert(for: request, sound: false)
    }

    // MARK: - Finished turns

    func turnFinished(_ sessionID: String) {
        Task {
            guard let session = AIAppModel.shared.state.sessionsByID[sessionID], session.phase == .completed,
                  !(await SessionVisibility.isInFront(session.jumpTarget)) else { return }
            let time = session.work.lastTurn.map { AgentSession.shortDuration($0) }
            announce(FinishedPeek(
                sessionID: sessionID,
                title: session.spotlightWorkspaceName,
                detail: session.failure.map { String(localized: "stopped: \($0)") }
                    ?? time.map { String(localized: "is done after \($0)") } ?? String(localized: "is done"),
                kind: session.failure == nil ? .done : .failed
            ))
        }
    }

    func activityFinished(_ activity: ExternalActivity) {
        announce(FinishedPeek(
            title: activity.title,
            detail: activity.detail ?? (activity.state == .failed ? String(localized: "failed") : String(localized: "is done")),
            kind: activity.state == .failed ? .failed : .done
        ))
    }

    private func announce(_ peek: FinishedPeek) {
        guard Defaults[.aiFinishedStyle] != .off else { return }
        AISoundEffects.play(.notification)
        show(peek, asPanel: Defaults[.aiFinishedStyle] == .panel)
    }

    /// Good to know, but nothing to do about it right now: no panel and no sound.
    func limitReached(_ warning: UsageWarning) {
        let peek = FinishedPeek(title: warning.title, detail: warning.detail, kind: .limit)
        if finished == nil, !finishedWantsPanel { show(peek, asPanel: false) } else { nextLimit = peek }
    }

    private func show(_ peek: FinishedPeek, asPanel: Bool) {
        if let finished, finished.kind == .limit { nextLimit = finished }
        screenUUID = Self.screenInUse
        finishedTask?.cancel()
        finished = asPanel ? nil : peek
        finishedWantsPanel = asPanel
        if asPanel { alerts += 1 }
        finishedTask = Task { [weak self, peekTime] in
            try? await Task.sleep(for: peekTime)
            guard !Task.isCancelled, let self else { return }
            let next = nextLimit
            dismissFinished()
            if let next { show(next, asPanel: false) }
        }
    }

    func dismissFinished() {
        finishedTask?.cancel()
        finished = nil
        nextLimit = nil
        finishedWantsPanel = false
    }

    // MARK: -

    private func updatePanel() {
        let wanted = requestWantsPanel || finishedWantsPanel
        if wantsPanel != wanted { wantsPanel = wanted }
    }

    private static var screenInUse: String? {
        let pointer = NSEvent.mouseLocation
        return display(
            withPointer: NSScreen.screens.first { NSMouseInRect(pointer, $0.frame, false) }?.displayUUID,
            main: NSScreen.main?.displayUUID,
            all: NSScreen.screens.compactMap(\.displayUUID),
            enabled: BrowViewCoordinator.shared.enabledScreenUUIDs
        )
    }

    /// The display with the pointer, or the next best one that shows an island.
    static func display(withPointer: String?, main: String?, all: [String], enabled: Set<String>) -> String? {
        ([withPointer, main] + all).compactMap { $0 }.first { enabled.contains($0) && all.contains($0) }
    }
}
