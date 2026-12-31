import XCTest

final class VaultaTrashUITests: XCTestCase {
    @MainActor
    func testTrashRestoreAndPermanentDeletion() throws {
        continueAfterFailure = false
        let session = try WorkspaceTestSession(test: self)
        let app = session.app
        let target = "Deletion Candidate"
        let targetUsername = "SyntheticFixtureOwner"
        let activeControl = "Active Control Entry"
        let trashControl = "Retained Trash Entry"

        func exactName(_ name: String) -> NSPredicate {
            NSPredicate(format: "identifier == %@ OR label == %@ OR title == %@", name, name, name)
        }

        func entryName(_ title: String) -> NSPredicate {
            // EntryLine combines its title and subtitle in accessibility.
            NSPredicate(format: "identifier == %@ OR label CONTAINS %@ OR title CONTAINS %@",
                        title, title, title)
        }

        func buttons(_ name: String) -> XCUIElementQuery {
            app.buttons.matching(exactName(name))
        }

        func canClick(_ element: XCUIElement) -> Bool {
            app.state == .runningForeground && element.exists && element.isHittable
                && (element.elementType != .button || element.isEnabled)
        }

        func click(_ queries: [XCUIElementQuery], line: UInt = #line) {
            var control: XCUIElement?
            session.wait("Expected one usable workspace control", line: line) {
                for query in queries {
                    let matches = query.allElementsBoundByAccessibilityElement
                    guard let match = matches.first else { continue }
                    guard matches.count == 1 else { return false }
                    guard canClick(match) else { continue }
                    control = match
                    return true
                }
                return false
            }
            guard let control, canClick(control) else {
                XCTFail("Workspace control became unavailable", line: line)
                return
            }
            control.click()
        }

        func selectRow(_ name: NSPredicate, line: UInt = #line) {
            let tableRows = app.descendants(matching: .tableRow)
            let outlineRows = app.descendants(matching: .outlineRow)
            click([tableRows.matching(name), outlineRows.matching(name), tableRows.containing(name),
                   outlineRows.containing(name), app.staticTexts.matching(name)], line: line)
        }

        func expectEntries(_ titles: [String], without absent: [String] = [], line: UInt = #line) {
            let count = app.staticTexts.matching(exactName("\(titles.count) entries")).firstMatch
            let working = app.staticTexts.matching(exactName("Working…")).firstMatch
            let elements = app.descendants(matching: .any)
            let present = titles.map { elements.matching(entryName($0)).firstMatch }
            let missing = absent.map { elements.matching(entryName($0)).firstMatch }
            session.wait("Vault entry list did not reach the expected state", line: line) {
                count.exists && !working.exists && present.allSatisfy(\.exists)
                    && missing.allSatisfy { !$0.exists }
            }
        }

        func saveEntry(_ title: String, username: String? = nil, line: UInt = #line) {
            XCTAssertEqual(app.state, .runningForeground, line: line)
            app.typeKey("n", modifierFlags: .command)
            session.type(title, into: session.visible("entry.title", line: line))
            if let username {
                session.type(username, into: session.visible("entry.username", line: line))
            }
            let save = session.visible("entry.save", line: line)
            XCTAssertTrue(save.isEnabled, line: line)
            app.typeKey("s", modifierFlags: .command)
            session.wait("Entry editor did not dismiss", line: line) {
                !save.exists && !app.sheets.firstMatch.exists
            }
        }

        let deleteOpener = buttons("Delete permanently…")
        let restore = buttons("Restore")
        let move = buttons("Move to Trash")
        let username = app.staticTexts.matching(exactName(targetUsername)).firstMatch

        func expectTargetDetail(trashed: Bool, line: UInt = #line) {
            let edit = session.element("entry.edit")
            session.wait("Expected the candidate's entry detail", line: line) {
                username.exists && edit.exists == !trashed && restore.firstMatch.exists == trashed
                    && deleteOpener.firstMatch.exists == trashed
            }
        }

        func chooseDeletionButton(_ action: String, alongside other: String, line: UInt = #line) {
            let delete = buttons("Delete").firstMatch
            let cancel = buttons("Cancel").firstMatch
            XCTAssertFalse(delete.exists || cancel.exists, "Deletion alert already present", line: line)
            click([deleteOpener], line: line)
            // Use the recovery helper to resolve the titled modal and activate its exact button.
            confirmationButton(in: app, title: "Permanently delete this entry?", action: action,
                               cancel: other, line: line)?.click()
            session.wait("Permanent-deletion alert did not dismiss", line: line) {
                !delete.exists && !cancel.exists
            }
        }

        session.launch()
        // Keep a separate entry in each list so a transient empty list cannot prove deletion.
        saveEntry(trashControl)
        expectEntries([trashControl])
        session.visible("entry.edit")
        click([move])
        expectEntries([], without: [trashControl])
        saveEntry(activeControl)
        expectEntries([activeControl])
        saveEntry(target, username: targetUsername)
        expectEntries([activeControl, target])
        expectTargetDetail(trashed: false)

        click([move])
        expectEntries([activeControl], without: [target])
        selectRow(exactName("Trash"))
        expectEntries([trashControl, target], without: [activeControl])
        selectRow(entryName(target))
        expectTargetDetail(trashed: true)
        click([restore])
        expectEntries([trashControl], without: [target])

        selectRow(exactName("All entries"))
        expectEntries([activeControl, target], without: [trashControl])
        selectRow(entryName(target))
        expectTargetDetail(trashed: false)
        click([move])
        expectEntries([activeControl], without: [target])
        selectRow(exactName("Trash"))
        expectEntries([trashControl, target], without: [activeControl])
        selectRow(entryName(target))
        expectTargetDetail(trashed: true)
        chooseDeletionButton("Cancel", alongside: "Delete")
        expectTargetDetail(trashed: true)

        selectRow(exactName("All entries"))
        expectEntries([activeControl], without: [target])
        selectRow(exactName("Trash"))
        expectEntries([trashControl, target], without: [activeControl])
        selectRow(entryName(target))
        expectTargetDetail(trashed: true)
        chooseDeletionButton("Delete", alongside: "Cancel")
        expectEntries([trashControl], without: [target])

        session.reopen()
        expectEntries([activeControl], without: [target, trashControl])
        selectRow(exactName("Trash"))
        expectEntries([trashControl], without: [target, activeControl])
    }
}
