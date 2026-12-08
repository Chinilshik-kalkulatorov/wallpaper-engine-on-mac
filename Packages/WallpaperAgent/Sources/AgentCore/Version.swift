/// The version of the agent and of its control tool (docs/02-architecture.md, "Increment 11
/// contract", section "Versions").
///
/// 1.0.0 is made in three rounds. A round build is never installed in `/Applications`; it carries
/// its round in `--version` and in the first line of the agent's log. `round` is empty in the
/// build that is installed.
public enum AgentBuild {
    public static let version = "1.0.0"
    /// "r1", "r2", or "" for the release.
    public static let round = ""

    /// What `--version` prints behind the program's name: "1.0.0-r2", or "1.0.0" for the release.
    public static var text: String { round.isEmpty ? version : "\(version)-\(round)" }
}
