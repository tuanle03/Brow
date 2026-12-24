//
//  IslandSurfaceView.swift
//  Brow
//
//  The content of the opened AI tab: the session list, or the card of one
//  session. Cards show the first request of the session and hand the decision
//  to `ClaudeCodeStore` under that request's id.
//
//  Surface transitions animate with the reference's open/close springs — a
//  snappy spring when opening into a card/list, a smooth ease when
//  collapsing back to `.closed`.
//
//  Draws no background/shape of its own — mirrors the pre-v8 `AIPanel`
//  (see `git show 78cbf6f~1:Brow/components/AI/Views/AIPanel.swift`), which
//  filled the space it was given and let the surrounding `NotchLayout`
//  container own the shape and fill. `ContentView`'s outer
//  `.background(V6Palette.ink).clipShape(currentNotchShape)` is that single
//  fill+shape for the whole island; a second nested `NotchShape` fill here,
//  sized only to this view's own intrinsic content, drifts out of sync with
//  the outer one and shows up as a mismatched inset panel with clipped
//  content.
//

import SwiftUI

/// Measures its content's natural height so `AutoHeightScrollView` can pin
/// its frame to `min(measured, cap)`.
private struct IslandContentHeightKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

/// Auto-height container ported from Open Island's `AutoHeightScrollView`.
/// Content is *always* wrapped in a ScrollView so it gets unconstrained
/// vertical space to report its natural height (a tight parent window would
/// otherwise cap the measurement and make long content look truncated
/// instead of scrollable). The frame is then pinned to `min(measured, cap)`,
/// so the panel hugs short content and the ScrollView only actually scrolls
/// once content exceeds the cap. A 2pt tolerance breaks the
/// measure → resize → measure feedback loop.
struct AutoHeightScrollView<Content: View>: View {
    let maxHeight: CGFloat
    @ViewBuilder let content: () -> Content
    @State private var contentHeight: CGFloat = 0

    private var isScrollable: Bool { contentHeight > maxHeight }

    var body: some View {
        ScrollView(.vertical) {
            content()
                .background(
                    GeometryReader { geo in
                        Color.clear.preference(key: IslandContentHeightKey.self, value: geo.size.height)
                    }
                )
                .onPreferenceChange(IslandContentHeightKey.self) { height in
                    if height > 0, abs(height - contentHeight) > 2 { contentHeight = height }
                }
        }
        .scrollBounceBehavior(.basedOnSize)
        .scrollIndicators(isScrollable ? .automatic : .hidden)
        .frame(height: openIslandContentHeight(measured: contentHeight, cap: maxHeight))
    }
}

struct IslandSurfaceView: View {
    var surface: IslandSurface
    var model: AIAppModel = .shared
    var store: ClaudeCodeStore = .shared
    var onJump: (AgentSession) -> Void = { _ in }
    /// Cap the panel content grows to before it scrolls. Defaults to the
    /// full window cap; `ContentView` passes the header-adjusted value.
    var maxContentHeight: CGFloat = maxOpenNotchHeight

    @State private var hooksAreOutdated = false

    var body: some View {
        AutoHeightScrollView(maxHeight: maxContentHeight) {
            VStack(spacing: 0) {
                if let notice = model.notice { noticeRow(notice) }
                switch surface {
                case .closed:
                    EmptyView()
                case .sessionList:
                    shell {
                        VStack(spacing: 0) {
                            if hooksAreOutdated { updateHooksRow }
                            SessionListView(model: model, onJump: onJump)
                        }
                    }
                    .task { hooksAreOutdated = ClaudeCodeHookInstaller.currentState() == .outdated }
                case let .approvalCard(sessionID), let .questionCard(sessionID):
                    card(for: sessionID) { session in
                        if let ask = session.asks.first, let id = UUID(uuidString: ask.id) {
                            requestCard(ask, id: id, in: session)
                                // A new request starts with a clean card.
                                .id(id)
                                .modifier(CardOnScreen(request: id))
                        }
                    }
                case let .completionCard(sessionID):
                    card(for: sessionID) { session in
                        CompletionCardView(session: session, model: model) { text in
                            guard await TerminalReply.send(text, to: session) else { return false }
                            model.dismissCompletion(session)
                            return true
                        }
                    }
                }
            }
            // Breathing room below the notch/header so the first line of
            // content doesn't sit flush at the panel's top edge.
            .padding(.top, 6)
            .animation(surfaceAnimation, value: surface)
            .animation(.smooth(duration: 0.2), value: model.notice)
        }
    }

    /// Ported from the reference's open/close timing: a snappy spring when
    /// a card/list opens, a smoother ease when collapsing to `.closed`.
    private var surfaceAnimation: Animation {
        surface == .closed ? .smooth(duration: 0.3) : .spring(response: 0.42, dampingFraction: 0.8)
    }

    /// Nothing if the session is gone by the time this renders.
    @ViewBuilder
    private func card<Content: View>(
        for sessionID: String, @ViewBuilder content: (AgentSession) -> Content
    ) -> some View {
        if let session = model.state.sessionsByID[sessionID] {
            shell {
                VStack(spacing: 0) {
                    cardHeader(session)
                    content(session)
                }
            }
        }
    }

    @ViewBuilder
    private func requestCard(_ ask: PendingAsk, id: UUID, in session: AgentSession) -> some View {
        switch ask.content {
        case let .permission(request):
            ApprovalCardView(
                request: request,
                agentName: ask.agentID.map { agentID in
                    session.work.agents.first { $0.id == agentID }?.name ?? String(localized: "Agent")
                },
                model: model
            ) { store.decide(id, as: $0) }
        case let .question(prompt):
            QuestionCardView(prompt: prompt, model: model) { store.answerQuestion(id, answers: $0) }
        }
    }

    /// Which session a card belongs to, how many more wait, and the ways out.
    private func cardHeader(_ session: AgentSession) -> some View {
        HStack(spacing: 14) {
            HStack(spacing: 6) {
                Text(session.spotlightWorkspaceName)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(V6Palette.paper)
                if session.rowTitle != session.spotlightWorkspaceName {
                    Text(session.rowTitle)
                        .font(.system(size: 11.5))
                        .foregroundStyle(V6Palette.paper.opacity(0.6))
                }
            }
            .lineLimit(1)
            Spacer(minLength: 0)
            if session.phase.requiresAttention {
                if model.waitingCount > 1 {
                    Text("1 of \(model.waitingCount)")
                        .font(.system(size: 11).monospacedDigit())
                        .foregroundStyle(V6Palette.paper.opacity(0.6))
                        .fixedSize()
                        .accessibilityLabel("\(model.waitingCount) requests are waiting")
                }
            } else {
                headerButton("All sessions", symbol: "list.bullet") { model.dismissCompletion(session) }
            }
            headerButton("Open terminal", symbol: "arrow.up.forward") { onJump(session) }
        }
        .padding(.horizontal, 14)
        .padding(.top, 6)
    }

    private func headerButton(_ title: LocalizedStringKey, symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: symbol)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(V6Palette.paper.opacity(0.7))
                .padding(.vertical, 4)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .fixedSize()
    }

    /// After an app update. Claude Code's settings are the user's, so Brow only
    /// changes them when asked to.
    private var updateHooksRow: some View {
        HStack(spacing: 10) {
            Text("Brow can now show what Claude is doing, once its hooks are updated.")
                .font(.system(size: 12))
                .foregroundStyle(V6Palette.paper.opacity(0.88))
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            Button("Update hooks") {
                do {
                    try ClaudeCodeHookInstaller.install()
                    hooksAreOutdated = false
                } catch {
                    model.showNotice(error.localizedDescription)
                }
            }
            .buttonStyle(IslandActionButtonStyle(kind: .secondary))
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 8)
    }

    private func noticeRow(_ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(IslandStatus.waitingForApproval)
            Text(text)
                .foregroundStyle(V6Palette.paper.opacity(0.88))
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .font(.system(size: 12))
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private func shell<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        // Fill width but size to intrinsic HEIGHT — `AutoHeightScrollView`
        // measures that natural height to drive the auto-height + cap + scroll
        // model. A `maxHeight: .infinity` here would collapse the measurement
        // (content would always report the container height, never its own),
        // reintroducing the fixed-height clipping this replaced.
        content()
            .frame(maxWidth: .infinity, alignment: .top)
    }
}

/// Takes answers only after a moment. When one request follows another the buttons
/// stay where they are, and a second click or key press meant for the first must
/// not answer both.
private struct CardOnScreen: ViewModifier {
    let request: UUID

    @State private var card = UUID()
    @State private var isReady = false

    func body(content: Content) -> some View {
        content
            .allowsHitTesting(isReady)
            .task {
                try? await Task.sleep(for: .milliseconds(400))
                guard !Task.isCancelled else { return }
                isReady = true
                AttentionCenter.shared.cardAppeared(card, request: request)
            }
            .onDisappear { AttentionCenter.shared.cardDisappeared(card) }
    }
}

// MARK: - Previews

#Preview("IslandSurfaceView — session list") {
    let model = AIAppModel()
    model.state.sessionsByID["s1"] = AgentSession(
        id: "s1", title: "Brow · main", tool: .claudeCode, phase: .running, summary: "Running tests"
    )
    return IslandSurfaceView(surface: .sessionList, model: model)
        .frame(width: 340, height: 420)
        .padding(24)
        .background(Color.black)
}

#Preview("IslandSurfaceView — approval card") {
    let model = AIAppModel()
    model.state.sessionsByID["s1"] = AgentSession(
        id: "s1", title: "Brow · main", tool: .claudeCode,
        phase: .waitingForApproval,
        summary: "Wants to run rm -rf build/",
        permissionRequest: PermissionRequest(
            id: "p1", title: "Run command", summary: "rm -rf build/", affectedPath: "build/", toolName: "Bash"
        )
    )
    return IslandSurfaceView(surface: .approvalCard(sessionID: "s1"), model: model)
        .frame(width: 340)
        .fixedSize(horizontal: false, vertical: true)
        .padding(24)
        .background(Color.black)
}

#Preview("IslandSurfaceView — question card") {
    let model = AIAppModel()
    model.state.sessionsByID["s1"] = AgentSession(
        id: "s1", title: "Brow · main", tool: .claudeCode,
        phase: .waitingForAnswer,
        summary: "Which package manager?",
        questionPrompt: QuestionPrompt(
            title: "Which package manager?",
            questions: [
                QuestionPromptItem(
                    question: "Which package manager should I use?",
                    header: "Answer needed",
                    options: [QuestionOption(label: "npm"), QuestionOption(label: "pnpm")]
                ),
            ]
        )
    )
    return IslandSurfaceView(surface: .questionCard(sessionID: "s1"), model: model)
        .frame(width: 340)
        .fixedSize(horizontal: false, vertical: true)
        .padding(24)
        .background(Color.black)
}

#Preview("IslandSurfaceView — completion card") {
    let model = AIAppModel()
    model.state.sessionsByID["s1"] = AgentSession(
        id: "s1", title: "Brow · main", tool: .claudeCode,
        phase: .completed,
        summary: "Finished the refactor and pushed the branch."
    )
    return IslandSurfaceView(surface: .completionCard(sessionID: "s1"), model: model)
        .frame(width: 340)
        .fixedSize(horizontal: false, vertical: true)
        .padding(24)
        .background(Color.black)
}

#Preview("IslandSurfaceView — closed (renders nothing)") {
    IslandSurfaceView(surface: .closed, model: AIAppModel())
        .frame(width: 340, height: 40)
        .padding(24)
        .background(Color.black)
}
