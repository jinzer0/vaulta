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
        let elements = app.descendants(matching: .any)
        let entryRows = elements.matching(NSPredicate(format: "identifier BEGINSWITH %@", "vault.entry.row."))
        let footer = elements.matching(NSPredicate(format: "identifier == %@", "vault.entry.count"))

        func exactName(_ name: String) -> NSPredicate {
            NSPredicate(format: "identifier == %@ OR label == %@ OR title == %@ OR value == %@",
                        name, name, name, name)
        }

        let working = app.staticTexts.matching(exactName("Working…")).firstMatch

        func entryIDs(named title: String) -> Set<String> {
            // EntryLine can expose combined text on the named element or expose text beneath it.
            let text = NSPredicate(format: "label CONTAINS %@ OR title CONTAINS %@ OR value CONTAINS %@",
                                   title, title, title)
            let matches = entryRows.matching(text).allElementsBoundByIndex
                + entryRows.containing(text).allElementsBoundByIndex
            return Set(matches.map(\.identifier))
        }

        func buttons(_ name: String) -> XCUIElementQuery {
            app.buttons.matching(exactName(name))
        }

        func canClick(_ element: XCUIElement) -> Bool {
            app.state == .runningForeground && element.exists && element.isHittable
                && (element.elementType != .button || element.isEnabled)
        }

        func selectRow(_ identifier: () -> String?, line: UInt = #line) {
            var row: XCUIElement?
            session.wait("Expected one usable workspace row", line: line) {
                guard let id = identifier() else { return false }
                let named = NSPredicate(format: "identifier == %@", id)
                let tableRows = app.descendants(matching: .tableRow)
                let outlineRows = app.descendants(matching: .outlineRow)
                // List selection may be exposed on the wrapper around the named content.
                for query in [tableRows.matching(named), outlineRows.matching(named),
                              tableRows.containing(named), outlineRows.containing(named), elements.matching(named)] {
                    let matches = query.allElementsBoundByIndex
                    if matches.count == 1, let match = matches.first, canClick(match) {
                        row = match
                        return true
                    }
                }
                return false
            }
            guard let row, canClick(row) else {
                XCTFail("Workspace row became unavailable", line: line)
                return
            }
            row.click()
        }

        func selectEntry(_ title: String, line: UInt = #line) {
            selectRow({
                let ids = entryIDs(named: title)
                return ids.count == 1 ? ids.first : nil
            }, line: line)
        }

        func expectEntries(_ titles: [String], without absent: [String] = [], line: UInt = #line) {
            let count = footer.matching(exactName("\(titles.count) entries")).firstMatch
            session.wait("Vault entry list did not reach the expected state", line: line) {
                guard count.exists, !working.exists else { return false }
                let present = titles.map { entryIDs(named: $0) }
                return present.allSatisfy { $0.count == 1 }
                    && Set(present.flatMap { $0 }).count == titles.count
                    && absent.allSatisfy { entryIDs(named: $0).isEmpty }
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

        let deleteOpener = app.buttons.matching(identifier: "entry.trash.delete").firstMatch
        let restore = app.buttons.matching(identifier: "entry.trash.restore").firstMatch
        let move = app.buttons.matching(identifier: "entry.trash").firstMatch

        func scrollDetail(_ message: String, delta: CGFloat, line: UInt, until ready: () -> Bool) {
            let count = footer.firstMatch
            for _ in 0..<8 {
                if ready() { return }
                guard app.state == .runningForeground, count.exists, !count.frame.isEmpty else { break }
                let listCenter = count.frame.midX
                // The footer anchors the middle column. Scroll only the detail form to its right.
                guard let form = app.scrollViews.allElementsBoundByIndex.first(where: {
                    $0.frame.minX > listCenter && canClick($0)
                }) else { break }
                form.scroll(byDeltaX: 0, deltaY: delta)
            }
            session.wait(message, line: line, until: ready)
        }

        func clickDetail(_ button: XCUIElement, line: UInt = #line) {
            scrollDetail("Expected a usable entry action", delta: -120, line: line) { canClick(button) }
            button.click()
        }

        func expectTargetDetail(trashed: Bool, line: UInt = #line) {
            let edit = session.element("entry.edit")
            let count = footer.firstMatch
            let usernames = app.staticTexts.matching(exactName(targetUsername))
            scrollDetail("Expected the candidate's entry detail", delta: 120, line: line) {
                guard edit.exists == !trashed, count.exists, !count.frame.isEmpty else { return false }
                if !trashed && (restore.exists || deleteOpener.exists) { return false }
                let listCenter = count.frame.midX
                return usernames.allElementsBoundByIndex.contains { $0.frame.minX > listCenter }
            }
            if trashed {
                scrollDetail("Expected the trashed entry actions", delta: -120, line: line) {
                    restore.exists && deleteOpener.exists
                }
            }
        }

        func chooseDeletionButton(_ action: String, alongside other: String, line: UInt = #line) {
            let delete = buttons("Delete").firstMatch
            let cancel = buttons("Cancel").firstMatch
            XCTAssertFalse(delete.exists || cancel.exists, "Deletion alert already present", line: line)
            clickDetail(deleteOpener, line: line)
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
        clickDetail(move)
        expectEntries([], without: [trashControl])
        saveEntry(activeControl)
        expectEntries([activeControl])
        saveEntry(target, username: targetUsername)
        expectEntries([activeControl, target])
        expectTargetDetail(trashed: false)

        clickDetail(move)
        expectEntries([activeControl], without: [target])
        selectRow({ "vault.filter.trash" })
        expectEntries([trashControl, target], without: [activeControl])
        selectEntry(target)
        expectTargetDetail(trashed: true)
        clickDetail(restore)
        expectEntries([trashControl], without: [target])

        selectRow({ "vault.filter.all" })
        expectEntries([activeControl, target], without: [trashControl])
        selectEntry(target)
        expectTargetDetail(trashed: false)
        clickDetail(move)
        expectEntries([activeControl], without: [target])
        selectRow({ "vault.filter.trash" })
        expectEntries([trashControl, target], without: [activeControl])
        selectEntry(target)
        expectTargetDetail(trashed: true)
        chooseDeletionButton("Cancel", alongside: "Delete")
        expectTargetDetail(trashed: true)

        selectRow({ "vault.filter.all" })
        expectEntries([activeControl], without: [target])
        selectRow({ "vault.filter.trash" })
        expectEntries([trashControl, target], without: [activeControl])
        selectEntry(target)
        expectTargetDetail(trashed: true)
        chooseDeletionButton("Delete", alongside: "Cancel")
        expectEntries([trashControl], without: [target])

        session.reopen()
        expectEntries([activeControl], without: [target, trashControl])
        selectRow({ "vault.filter.trash" })
        expectEntries([trashControl], without: [target, activeControl])
    }
}
