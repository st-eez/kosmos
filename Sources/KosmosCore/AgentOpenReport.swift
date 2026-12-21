/// What `kosmos open` says became of what it opened, once `open` returns (docs/ipc.md).
public enum AgentOpenReport: Equatable, Sendable {
    public struct Landed: Equatable, Sendable {
        public let window: WindowID
        public let workspace: String

        public init(window: WindowID, workspace: String) {
            self.window = window
            self.workspace = workspace
        }
    }

    /// Windows its claim placed, each with the workspace it landed on.
    case new(app: String, windows: [Landed])
    /// No new window came, so the app most likely took it in a window it had: the one focused
    /// last, where a browser adds a tab, of the `count` Kosmos places, on its workspace. Most
    /// likely, as the app is the one the file's type names, and a file's own Open With choice
    /// goes unseen (docs/ipc.md).
    case existing(app: String, window: WindowID, count: Int, workspace: String)
    /// No new window came, and the app has none.
    case unknown(app: String, waited: Duration)

    private static func place(_ workspace: String) -> String {
        workspace == Session.agent ? "the agent workspace" : "workspace \(workspace)"
    }

    public var sentence: String {
        switch self {
        case .new(let app, let windows):
            let workspaces = Set(windows.map(\.workspace))
            if windows.count == 1, let only = windows.first {
                return "opened in a new \(app) window, \(only.window), on \(Self.place(only.workspace))"
            }
            if workspaces.count == 1, let shared = workspaces.first {
                return "opened in \(windows.count) new \(app) windows on \(Self.place(shared)): \(windows.map { String($0.window) }.joined(separator: ", "))"
            }
            let detail = windows.map { "\($0.window) (\(Self.place($0.workspace)))" }.joined(separator: ", ")
            return "opened in \(windows.count) new \(app) windows: \(detail)"
        case .existing(let app, let window, let count, let workspace):
            return "no new window came, so \(app) most likely took it into "
                + (count == 1 ? "its window \(window)" : "the last used of its \(count) windows, \(window),")
                + (workspace == Session.agent ? " on the agent workspace" : " on workspace \(workspace), not the agent workspace")
        case .unknown(let app, let waited):
            return "no \(app) window came in \(waited.components.seconds) s, and it has none, so where it opened is unknown"
        }
    }
}
