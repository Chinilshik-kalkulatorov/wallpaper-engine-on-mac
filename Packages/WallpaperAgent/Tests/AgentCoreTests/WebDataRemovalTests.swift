import Darwin
import Foundation
import Testing
@testable import AgentCore

/// The words and statuses of `driftglass-agent --remove-web-data` (increment 9). The program
/// itself is run in `RemoveWebDataTests`.
@Suite("Web data removal: statuses and lines")
struct WebDataRemovalTests {
    @Test func onlyACompleteRemovalIsZero() {
        #expect(WebDataRemoval.removedStatus == 0)
        let failures = [WebDataRemoval.incompleteStatus, WebDataRemoval.lockHeldStatus,
                        WebDataRemoval.interruptedStatus(SIGTERM), WebDataRemoval.interruptedStatus(SIGINT)]
        #expect(failures == [1, 75, 143, 130])
        #expect(Set(failures).count == failures.count, "each failure has its own status")
    }

    @Test func theMaintenanceRunIsRecognisedBeforeTheOptionsAreParsed() {
        #expect(WebDataRemoval.isRequested(arguments: ["/x/driftglass-agent", "--remove-web-data"]))
        #expect(WebDataRemoval.isRequested(arguments: ["/x/driftglass-agent", "--runtime-dir", "/tmp/a", "--remove-web-data"]))
        #expect(!WebDataRemoval.isRequested(arguments: ["/x/driftglass-agent", "--no-restore"]))
        // The program's own path is not an argument.
        #expect(!WebDataRemoval.isRequested(arguments: ["--remove-web-data"]))
        #expect(AgentOptions.usage.contains("75 when another agent uses the run-time directory"))
    }

    /// The window app reads the last line ("Uninstaller.removerSummary"): its shape must stay.
    @Test func theSummaryKeepsTheShapeTheAppReads() {
        #expect(WebDataRemoval.summaryLine(removed: 1, recorded: 2) == "1 of 2 web data store(s) removed")
        #expect(WebDataRemoval.summaryLine(removed: 0, recorded: 0) == "0 of 0 web data store(s) removed")
        #expect(!WebDataRemoval.startLine(recorded: 3).contains("web data store(s) removed"))
        #expect(WebDataRemoval.lockHeldLine(holder: 42).contains("(pid 42)"))
        #expect(!WebDataRemoval.lockHeldLine(holder: nil).contains("pid"))
    }

    @Test func theTestDelayNeedsTheHooks() {
        let variable = WebDataRemoval.testDelayVariable
        #expect(WebDataRemoval.testDelay(environment: [variable: "5"]) == 0)
        #expect(WebDataRemoval.testDelay(environment: ["DRIFTGLASS_TEST_HOOKS": "1", variable: "5"]) == 5)
        #expect(WebDataRemoval.testDelay(environment: ["DRIFTGLASS_TEST_HOOKS": "1", variable: "600"]) == 60)
        for text in ["-1", "nan", "inf", "x", ""] {
            #expect(WebDataRemoval.testDelay(environment: ["DRIFTGLASS_TEST_HOOKS": "1", variable: text]) == 0, "\(text)")
        }
    }

    /// Review of increment 9: a store removed in one attempt and reported again by the next (the
    /// index could not be saved in between) printed "3 of 2" with status 0, which the app refuses.
    @Test func aStoreRemovedTwiceCountsOnce() {
        var tally = WebDataRemoval.Tally()
        #expect(tally.add(["a"]) == ["a"])
        // The second attempt reloads the old index: a is gone from WebKit and counts again.
        #expect(tally.add(["a", "b"]) == ["b"])
        #expect(tally.removed == ["a", "b"])
        let recorded: Set<String> = ["a", "b"]
        #expect(tally.removedCount(of: recorded) == 2)
        #expect(WebDataRemoval.summaryLine(removed: tally.removedCount(of: recorded), recorded: recorded.count)
            == "2 of 2 web data store(s) removed")
        #expect(tally.isComplete(recorded: recorded, lastFailures: 0))
        #expect(!tally.isComplete(recorded: recorded, lastFailures: 1))
    }

    @Test func aRemovedKeyTheIndexDidNotListIsNotCountedAsRecorded() {
        var tally = WebDataRemoval.Tally()
        tally.add(["a", "stray"])
        let recorded: Set<String> = ["a", "b"]
        #expect(tally.removedCount(of: recorded) == 1)
        #expect(!tally.isComplete(recorded: recorded, lastFailures: 0), "b was not removed")
        #expect(WebDataRemoval.Tally().isComplete(recorded: [], lastFailures: 0), "an empty index is a complete removal")
    }

    @Test func theEndDelayNeedsTheHooks() {
        let variable = WebDataRemoval.testEndDelayVariable
        #expect(variable != WebDataRemoval.testDelayVariable)
        #expect(WebDataRemoval.testEndDelay(environment: [variable: "5"]) == 0)
        #expect(WebDataRemoval.testEndDelay(environment: ["DRIFTGLASS_TEST_HOOKS": "1", variable: "5"]) == 5)
        #expect(WebDataRemoval.testEndDelay(environment: ["DRIFTGLASS_TEST_HOOKS": "1", variable: "600"]) == 60)
        #expect(WebDataRemoval.testEndDelay(environment: ["DRIFTGLASS_TEST_HOOKS": "1", WebDataRemoval.testDelayVariable: "5"]) == 0)
    }
}
