import XCTest

final class VaultaTrashUITests: XCTestCase {
    @MainActor
    func testTrashRestoreAndPermanentDeletion() throws {
        continueAfterFailure = false
        let session = try WorkspaceTestSession(test: self)
        let app = session.app
        let window = app.windows.firstMatch
        let target = "Deletion Candidate"
        let targetUsername = "SyntheticFixtureOwner"
        let activeControl = "Active Control Entry"
        let trashControl = "Retained Trash Entry"
        let allFilter = "vault.filter.all"
        let trashFilter = "vault.filter.trash"
        let elements = window.descendants(matching: .any)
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

        func nativeRow(matching identifier: NSPredicate, where usable: (XCUIElement) -> Bool) -> XCUIElement? {
            let outlineRows = window.outlineRows
            let tableRows = window.tableRows
            // SwiftUI may put the identifier on a child of the selectable row.
            for query in [outlineRows.containing(identifier), tableRows.containing(identifier),
                          outlineRows.matching(identifier), tableRows.matching(identifier)] {
                let matches = query.allElementsBoundByIndex
                if matches.count == 1, let row = matches.first, usable(row) { return row }
            }
            return nil
        }

        func selectRow(_ context: String, identifier: () -> String?, line: UInt = #line) {
            var row: XCUIElement?
            session.wait("\(context) could not resolve a unique, hittable row", line: line) {
                guard let id = identifier() else { return false }
                let named = NSPredicate(format: "identifier == %@", id)
                if let native = nativeRow(matching: named, where: canClick) {
                    row = native
                    return true
                }
                // SwiftUI can expose just the cell, label, or combined content group.
                let content = [window.cells, window.staticTexts, window.otherElements].flatMap {
                    $0.matching(named).allElementsBoundByIndex
                }
                guard content.count == 1, let match = content.first, canClick(match) else { return false }
                row = match
                return true
            }
            guard let row, canClick(row) else {
                XCTFail("\(context) row became unavailable before the click", line: line)
                return
            }
            row.click()
        }

        func selectEntry(_ title: String, line: UInt = #line) {
            selectRow("Candidate entry", identifier: {
                let ids = entryIDs(named: title)
                return ids.count == 1 ? ids.first : nil
            }, line: line)
        }

        func expectEntries(_ titles: [String], without absent: [String] = [], after step: String, line: UInt = #line) {
            let count = footer.matching(exactName("\(titles.count) entries")).firstMatch
            func footerReady() -> Bool { count.exists && !working.exists }
            session.wait("\(step). Expected a ready footer showing \(titles.count) entries", file: #filePath, line: line) {
                footerReady()
            }
            session.wait("\(step). Expected exact membership of \(titles.count) rows with \(absent.count) exclusions",
                         file: #filePath) {
                guard footerReady() else { return false }
                let present = titles.map { entryIDs(named: $0) }
                let expectedIDs = Set(present.flatMap { $0 })
                let listedIDs = Set(entryRows.allElementsBoundByIndex.map(\.identifier))
                return present.allSatisfy { $0.count == 1 }
                    && expectedIDs.count == titles.count && listedIDs == expectedIDs
                    && absent.allSatisfy { entryIDs(named: $0).isEmpty }
            }
        }

        func clickSidebarFilter(_ id: String, context: String) throws {
            let named = NSPredicate(format: "identifier == %@", id)
            let controls = [window.cells, window.staticTexts, window.otherElements].map { $0.matching(named) }
            let browseFilters = NSPredicate(format: "identifier IN %@",
                                            [allFilter, "vault.filter.favorites", "vault.filter.recent", trashFilter])
            let scrollers = [window.scrollViews, window.outlines, window.tables].map {
                $0.containing(browseFilters).firstMatch
            }

            func target() -> XCUIElement? {
                // Click the identified SwiftUI label when exposed, or its native list row.
                for query in controls {
                    let matches = query.allElementsBoundByAccessibilityElement
                    if matches.count == 1, let match = matches.first, canClick(match) { return match }
                }
                return nativeRow(matching: named, where: canClick)
            }

            func sidebar() -> XCUIElement? { scrollers.first(where: canClick) }

            session.wait("\(context) sidebar did not become available", file: #filePath) {
                target() != nil || sidebar() != nil
            }
            // Return toward the top of Browse before scrolling down to reveal Trash.
            for delta in Array(repeating: CGFloat(120), count: 5) + Array(repeating: CGFloat(-120), count: 10) {
                if let item = target() {
                    item.click()
                    return
                }
                guard let scroller = sidebar() else { break }
                scroller.scroll(byDeltaX: 0, deltaY: delta)
            }
            let message = "\(context) could not resolve a unique, hittable filter control"
            var item: XCUIElement?
            session.wait(message, file: #filePath) {
                item = target()
                return item != nil
            }
            try XCTUnwrap(item, message).click()
        }

        func selectFilter(_ id: String, showing titles: [String], without absent: [String],
                          after step: String) throws {
            let previousID = id == trashFilter ? allFilter : trashFilter
            let previous = NSPredicate(format: "identifier == %@", previousID)
            let selected = NSPredicate(format: "identifier == %@", id)
            // A selected row before the click establishes that this sidebar reports native selection.
            let reportsSelection = nativeRow(matching: previous, where: { $0.isSelected }) != nil
            let context = "\(step). Sidebar \(id)"
            try clickSidebarFilter(id, context: context)
            if reportsSelection {
                session.wait("\(context) did not report native row selection after the click", file: #filePath) {
                    nativeRow(matching: selected, where: { $0.isSelected }) != nil
                }
            }
            expectEntries(titles, without: absent, after: context)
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
        expectEntries([trashControl], after: "Saving the trash control")
        session.visible("entry.edit")
        clickDetail(move)
        expectEntries([], without: [trashControl], after: "Moving the trash control out of All entries")
        saveEntry(activeControl)
        expectEntries([activeControl], after: "Saving the active control")
        saveEntry(target, username: targetUsername)
        expectEntries([activeControl, target], after: "Saving the candidate")
        expectTargetDetail(trashed: false)

        clickDetail(move)
        expectEntries([activeControl], without: [target], after: "Moving the candidate out of All entries")
        try selectFilter(trashFilter, showing: [trashControl, target], without: [activeControl],
                         after: "Moving both entries to Trash")
        selectEntry(target)
        expectTargetDetail(trashed: true)
        clickDetail(restore)
        expectEntries([trashControl], without: [target], after: "Restoring the candidate from Trash")

        try selectFilter(allFilter, showing: [activeControl, target], without: [trashControl],
                         after: "Restoring the candidate")
        selectEntry(target)
        expectTargetDetail(trashed: false)
        clickDetail(move)
        expectEntries([activeControl], without: [target], after: "Moving the candidate to Trash again")
        try selectFilter(trashFilter, showing: [trashControl, target], without: [activeControl],
                         after: "Moving the restored candidate back to Trash")
        selectEntry(target)
        expectTargetDetail(trashed: true)
        chooseDeletionButton("Cancel", alongside: "Delete")
        expectTargetDetail(trashed: true)
        expectEntries([trashControl, target], without: [activeControl], after: "Cancelling permanent deletion")

        try selectFilter(allFilter, showing: [activeControl], without: [target], after: "Cancelling permanent deletion")
        try selectFilter(trashFilter, showing: [trashControl, target], without: [activeControl],
                         after: "Returning to Trash after cancellation")
        selectEntry(target)
        expectTargetDetail(trashed: true)
        chooseDeletionButton("Delete", alongside: "Cancel")
        expectEntries([trashControl], without: [target], after: "Confirming permanent deletion")

        session.reopen()
        expectEntries([activeControl], without: [target, trashControl], after: "Reopening the vault in All entries")
        try selectFilter(trashFilter, showing: [trashControl], without: [target, activeControl],
                         after: "Reopening the vault after permanent deletion")
    }
}
