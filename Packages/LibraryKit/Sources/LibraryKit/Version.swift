/// The version of LibraryKit's programs, `driftglass-library` and `driftglass-steamrow`
/// (docs/02-architecture.md, "Increment 11 contract", section "Versions").
///
/// 1.0.0 is made in three rounds. A round build is never installed in `/Applications`; it carries
/// its round in `--version`. `round` is empty in the build that is installed. The same two values
/// stand in `AgentBuild` (Packages/WallpaperAgent) and in `appVersion` / `appRound`
/// (Packages/DriftglassApp, Support.swift); tools/build-app.sh refuses a bundle whose programs
/// disagree.
public enum LibraryBuild {
    public static let version = "1.1.1"
    /// "r1", "r2", or "" for the release.
    public static let round = ""

    /// What `--version` prints behind the program's name: "1.0.0-r2", or "1.0.0" for the release.
    public static var text: String { round.isEmpty ? version : "\(version)-\(round)" }
}
