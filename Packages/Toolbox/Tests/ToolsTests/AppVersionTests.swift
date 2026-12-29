import Foundation
import Testing
import ToolKit

@Suite struct Versions {
    let older = AppVersion(version: "0.1.0", build: "20261228.101500", commit: "aaaaaaa")
    let newer = AppVersion(version: "0.1.0", build: "20261228.171230", commit: "bbbbbbb-modified")

    @Test func laterBuildsAreNewer() {
        #expect(older < newer)
        #expect(AppVersion(version: "0.2.0", build: "1", commit: nil) > newer)
        // Numbers, not text: 0.10 is after 0.9.
        #expect(AppVersion(version: "0.9.0", build: "5", commit: nil) < AppVersion(version: "0.10.0", build: "1", commit: nil))
        #expect(AppVersion(version: "0.1.0", build: "9", commit: nil) < AppVersion(version: "0.1.0", build: "10", commit: nil))
    }

    @Test func commitDoesNotCount() {
        #expect(AppVersion(version: "0.1.0", build: "1", commit: "a") == AppVersion(version: "0.1.0", build: "1", commit: "b"))
    }

    @Test func description() {
        #expect(newer.description == "0.1.0 (build 20261228.171230, bbbbbbb-modified)")
        // Builds from Xcode have no commit.
        #expect(AppVersion(info: ["CFBundleShortVersionString": "0.1.0", "CFBundleVersion": "1", "MTBCommit": "dev"]).description
            == "0.1.0 (build 1)")
    }

    @Test func onlyOneCopyRuns() {
        #expect(LaunchDecision.decide(mine: newer, others: []) == .run)
        // An older copy is running: replace it.
        #expect(LaunchDecision.decide(mine: newer, others: [(10, older)]) == .replace([10]))
        // A newer one, or the same build, is running: hand over to it.
        #expect(LaunchDecision.decide(mine: older, others: [(10, newer)]) == .handOff(10))
        #expect(LaunchDecision.decide(mine: newer, others: [(10, newer)]) == .handOff(10))
        // Several: hand over to the newest.
        #expect(LaunchDecision.decide(mine: older, others: [(10, older), (11, newer)]) == .handOff(11))
        // A copy replaced on disk counts as older.
        #expect(LaunchDecision.decide(mine: older, others: [(10, nil)]) == .replace([10]))
    }
}
