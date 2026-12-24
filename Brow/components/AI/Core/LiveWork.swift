import Foundation

/// What a session is doing right now, as far as its hooks tell.
struct LiveWork: Codable, Sendable, Equatable {
    /// When the current turn began, or the last one if none is running.
    var turnStartedAt: Date?
    /// The turn is over, yet the session runs on while its agents do.
    var turnEnded = false
    /// The turn ended while agents still ran. Claude Code goes on with a prompt of
    /// its own when they report back, and that is still the same work.
    var waitedForAgents = false
    /// How long the last finished turn took.
    var lastTurn: TimeInterval?
    /// "Editing auth.rb". Nil between tools and between turns.
    var activity: String?
    var agents: [RunningAgent] = []
    var tasks: [WorkItem] = []
    /// Background commands that were still running when the turn ended.
    var commands: [String] = []

    struct RunningAgent: Codable, Sendable, Equatable, Identifiable {
        var id: String
        /// "Explore", or the description the agent was started with.
        var name: String
        var activity: String?
    }

    struct WorkItem: Codable, Sendable, Equatable, Identifiable {
        enum Status: String, Codable, Sendable {
            case pending, completed
            case inProgress = "in_progress"
        }

        var id: String
        var subject: String
        var status: Status
    }

    /// "3 of 7", and nil when there is no list to speak of.
    var progress: (done: Int, total: Int)? {
        tasks.isEmpty ? nil : (tasks.count { $0.status == .completed }, tasks.count)
    }

    enum Change: Codable, Sendable, Equatable {
        case toolStarted(activity: String, agentID: String?, agentName: String?)
        case agentStarted(id: String, name: String)
        case agentStopped(id: String)
        case taskCreated(id: String, subject: String)
        /// `status` is nil for a deleted task.
        case taskChanged(id: String, status: WorkItem.Status?)
        case tasksReplaced([WorkItem])
    }

    mutating func apply(_ change: Change) {
        switch change {
        case let .toolStarted(activity, agentID, agentName):
            guard let agentID else {
                self.activity = activity
                return
            }
            if let index = agents.firstIndex(where: { $0.id == agentID }) {
                agents[index].activity = activity
            } else {
                agents.append(RunningAgent(id: agentID, name: agentName ?? "Agent", activity: activity))
            }
        case let .agentStarted(id, name):
            if !agents.contains(where: { $0.id == id }) { agents.append(RunningAgent(id: id, name: name)) }
        case let .agentStopped(id):
            agents.removeAll { $0.id == id }
        case let .taskCreated(id, subject):
            // A finished list is history: the next task opens a new one.
            if tasks.allSatisfy({ $0.status == .completed }) { tasks = [] }
            if !tasks.contains(where: { $0.id == id }) {
                tasks.append(WorkItem(id: id, subject: subject, status: .pending))
            }
        case let .taskChanged(id, status):
            guard let index = tasks.firstIndex(where: { $0.id == id }) else { return }
            if let status { tasks[index].status = status } else { tasks.remove(at: index) }
        case let .tasksReplaced(items):
            tasks = items
        }
    }
}
