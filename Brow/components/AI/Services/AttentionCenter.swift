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

    private var known: Set<UUID> = []
    private var requestWantsPanel = false { didSet { updatePanel() } }
    private var finishedWantsPanel = false { didSet { updatePanel() } }
    private var finishedTask: Task<Void, Never>?
    private var subscriptions: Set<AnyCancellable> = []

    func start(store: ClaudeCodeStore = .shared) {
        guard subscriptions.isEmpty else { return }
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
            .sink { [weak self, weak store] _ in
                self?.updateShortcuts(isWaiting: store?.pending.isEmpty == false)
            }
            .store(in: &subscriptions)
    }

    // MARK: - Requests

    /// Global shortcuts take their keys from every other app, so these exist only
    /// while there is something to answer.
    private func updateShortcuts(isWaiting: Bool) {
        let shortcuts: [KeyboardShortcuts.Name] = [.aiApprovalAllow, .aiApprovalAllowAlways, .aiApprovalDeny]
        if isWaiting { KeyboardShortcuts.enable(shortcuts) } else { KeyboardShortcuts.disable(shortcuts) }
    }

    private func requestsChanged(_ pending: [PendingApproval]) {
        updateShortcuts(isWaiting: !pending.isEmpty)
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
                failed: session.failure != nil
            ))
        }
    }

    func activityFinished(_ activity: ExternalActivity) {
        announce(FinishedPeek(
            title: activity.title,
            detail: activity.detail ?? (activity.state == .failed ? String(localized: "failed") : String(localized: "is done")),
            failed: activity.state == .failed
        ))
    }

    private func announce(_ peek: FinishedPeek) {
        guard Defaults[.aiFinishedStyle] != .off else { return }
        AISoundEffects.play(.notification)
        screenUUID = Self.screenInUse
        finishedTask?.cancel()
        let asPanel = Defaults[.aiFinishedStyle] == .panel
        finished = asPanel ? nil : peek
        finishedWantsPanel = asPanel
        if asPanel { alerts += 1 }
        finishedTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(6))
            guard !Task.isCancelled else { return }
            self?.dismissFinished()
        }
    }

    func dismissFinished() {
        finishedTask?.cancel()
        finished = nil
        finishedWantsPanel = false
    }

    // MARK: -

    private func updatePanel() {
        let wanted = requestWantsPanel || finishedWantsPanel
        if wantsPanel != wanted { wantsPanel = wanted }
    }

    private static var screenInUse: String? {
        let pointer = NSEvent.mouseLocation
        return NSScreen.screens.first { NSMouseInRect(pointer, $0.frame, false) }?.displayUUID
    }
}
