import XCTest

/// QA gate for `analyze-card-exit-t_470dc29b` (kanban t_6e284177).
///
/// The card's exit is a timing behaviour: "Analyzed — all done" has to be on screen
/// before anything moves, and the card has to leave afterwards. A screenshot alone
/// cannot tell those two apart, so this test asserts the order of the two states while
/// the host records a filmstrip (`scripts/qa-ui-test-analyze-card.sh`).
///
/// Not part of the app: this target exists only on `qa/macos-build-*` branches.
final class AnalyzeCardUITests: XCTestCase {

    func testCompletionStateIsShownBeforeTheCardLeaves() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments += ["-ui.tab", "sleep"]
        app.launch()

        let analyze = app.buttons["Analyze this night"]
        XCTAssertTrue(analyze.waitForExistence(timeout: 25),
                      "the card was not offered — was a night seeded into the container?\n\(app.debugDescription)")
        analyze.tap()

        // A failed run shows its sentence on the card; print the tree so the reason is in
        // the log instead of guessed at.
        Thread.sleep(forTimeInterval: 6)
        print("=== element tree 6 s after the tap ===\n\(app.debugDescription)")

        // The completion row is one combined accessibility element; its label carries the
        // sentence plus whatever the checkmark image contributes, so match on the words.
        let done = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label CONTAINS[c] %@", "Analyzed"))
            .firstMatch
        let appeared = done.waitForExistence(timeout: 120)
        XCTAssertTrue(appeared,
                      "no completion state: the card left (or never confirmed) before saying it finished\n"
                      + app.debugDescription)

        if appeared {
            // Keep the frame up long enough for the screenshot loop to catch it twice.
            Thread.sleep(forTimeInterval: 0.9)

            let deadline = Date().addingTimeInterval(15)
            while done.exists, Date() < deadline {
                Thread.sleep(forTimeInterval: 0.1)
            }
            XCTAssertFalse(done.exists, "the card never left after the completion state")

            // The night is analysed now, so the one-shot predicate must not offer it again.
            XCTAssertFalse(app.buttons["Analyze this night"].waitForExistence(timeout: 3),
                           "the card came back after the exit")
        }
    }
}
