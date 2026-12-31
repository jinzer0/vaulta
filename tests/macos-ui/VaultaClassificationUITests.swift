import XCTest

final class VaultaClassificationUITests: XCTestCase {
    @MainActor
    func testClassificationAndSorting() throws {
        continueAfterFailure = false
        let session = try WorkspaceTestSession(test: self)
        let app = session.app
        let window = app.windows.firstMatch
        let elements = window.descendants(matching: .any)
        let edit = session.element("entry.edit")
        let editor = app.sheets.containing(.button, identifier: "entry.save").firstMatch
        let alpha = "M1 Alpha"
        let bravo = "M1 Bravo"
        let charlie = "M1 Charlie"
        let byTitle = [alpha, bravo, charlie]
        let byUsername = [bravo, charlie, alpha]
        let team = "m1-team"
        let teamExtra = "m1-team-extra"
        let replacement = "m1-other"
        let source = "M1Source"
        let child = "M1Child"
        let target = "M1Target"
        let destination = "\(target)/M1Moved"
        let movedChild = "\(destination)/\(child)"
        let all = "vault.filter.all"
        let favorites = "vault.filter.favorites"
        let recent = "vault.filter.recent"
        let rowIDs = NSPredicate(format: "identifier BEGINSWITH %@", "vault.entry.row.")
        let rows = elements.matching(rowIDs)

        func named(_ label: String) -> NSPredicate {
            NSPredicate(format: "identifier == %@ OR label == %@ OR title == %@", label, label, label)
        }

        func identifier(_ id: String) -> NSPredicate {
            NSPredicate(format: "identifier == %@", id)
        }

        func control(_ id: String) -> XCUIElement {
            elements.matching(identifier(id)).firstMatch
        }

        func hit(_ item: XCUIElement) -> Bool { item.exists && item.isHittable }

        func requireTarget(
            _ message: String, line: UInt = #line, _ resolve: () -> XCUIElement?
        ) throws -> XCUIElement {
            var result: XCUIElement?
            session.wait(message, file: #filePath, line: line) {
                result = resolve()
                return result != nil
            }
            return try XCTUnwrap(result, message, line: line)
        }

        func click(_ control: XCUIElement, _ message: String, line: UInt = #line) throws {
            try requireTarget(message, line: line) { hit(control) ? control : nil }.click()
        }

        func accessibleText(_ element: XCUIElement) -> [String] {
            [element.value as? String, element.label, element.title].compactMap { $0 }
        }

        func rowTitle(_ row: XCUIElement) -> String? {
            // EntryLine combines its title, subtitle and optional favorite icon.
            let parts = accessibleText(row).flatMap { text in
                text.split { $0 == "," || $0.isNewline }.map {
                    $0.trimmingCharacters(in: .whitespaces)
                }
            }
            let combinedTitles = byTitle.filter(parts.contains)
            if !combinedTitles.isEmpty { return combinedTitles.count == 1 ? combinedTitles[0] : nil }
            let descendants = row.descendants(matching: .any)
            let matches = byTitle.filter { title in
                descendants.matching(
                    NSPredicate(format: "value == %@ OR label == %@ OR title == %@", title, title, title)
                ).firstMatch.exists
            }
            return matches.count == 1 ? matches[0] : nil
        }

        func expectRows(_ titles: [String], _ message: String, line: UInt = #line) {
            let count = control("vault.entry.count")
            let expectedCount = "\(titles.count) entries"
            func footerMatches() -> Bool {
                count.exists && accessibleText(count).contains(expectedCount)
            }
            session.wait("\(message). Expected \(titles.count) entries in the footer", file: #filePath, line: line) {
                footerMatches()
            }
            let expectedTitles = titles.map { Optional($0) }
            session.wait("\(message). Expected exact row membership and order", file: #filePath, line: line) {
                let visibleRows = rows.allElementsBoundByIndex
                return visibleRows.count == titles.count && visibleRows.map(rowTitle) == expectedTitles && footerMatches()
            }
        }

        func nativeRow(_ id: String) -> XCUIElement? {
            let match = identifier(id)
            for query in [window.outlineRows, window.tableRows] {
                let row = query.matching(match).firstMatch
                if row.exists { return row }
                let containingRow = query.containing(match).firstMatch
                if containingRow.exists { return containingRow }
            }
            return nil
        }

        func clickSidebar(_ id: String, line: UInt = #line) throws {
            let item = control(id)
            let filters = NSPredicate(format: "identifier BEGINSWITH %@", "vault.filter.")
            let scrollers = [window.scrollViews, window.outlines, window.tables].map {
                $0.containing(filters).firstMatch
            }
            func target() -> XCUIElement? {
                if hit(item) { return item }
                if id != "vault.filter.groups.manage", let row = nativeRow(id), hit(row) { return row }
                return nil
            }
            session.wait("Expected the sidebar controls", file: #filePath, line: line) {
                target() != nil || scrollers.contains(where: \.exists)
            }
            // Start from the top if the item is offscreen, then look below.
            for delta in Array(repeating: CGFloat(120), count: 5) + Array(repeating: CGFloat(-120), count: 10) {
                if let item = target() {
                    item.click()
                    return
                }
                guard let scroller = scrollers.first(where: \.exists) else { break }
                scroller.scroll(byDeltaX: 0, deltaY: delta)
            }
            try requireTarget("Expected a clickable sidebar control for \(id)", line: line, target).click()
        }

        func selectSidebar(_ id: String, showing titles: [String], line: UInt = #line) throws {
            try clickSidebar(id, line: line)
            expectRows(titles, "Sidebar filter \(id) did not match", line: line)
        }

        func editorControl(
            _ message: String, line: UInt = #line, _ resolve: () -> XCUIElement?
        ) throws -> XCUIElement {
            let form = editor.scrollViews.firstMatch
            session.wait("Expected the editor form", line: line) { resolve() != nil || form.exists }
            for _ in 0..<7 {
                if let control = resolve() { return control }
                guard form.exists else { break }
                form.scroll(byDeltaX: 0, deltaY: -120)
            }
            return try requireTarget(message, line: line, resolve)
        }

        func field(_ name: String, placeholder: String, in sheet: XCUIElement) -> XCUIElement {
            let selector = NSCompoundPredicate(orPredicateWithSubpredicates: [
                named(name), NSPredicate(format: "placeholderValue == %@ OR label == %@", placeholder, placeholder),
            ])
            return sheet.textFields.matching(selector).firstMatch
        }

        func editorFolder() throws -> XCUIElement {
            let folder = field("Folder", placeholder: "Parent/Child", in: editor)
            return try editorControl("Expected the entry folder field") { hit(folder) ? folder : nil }
        }

        func toggleFavorite(line: UInt = #line) throws {
            let toggle = try editorControl("Expected the Favorite toggle", line: line) {
                let label = named("Favorite")
                let checkBox = editor.checkBoxes.matching(label).firstMatch
                let toggleSwitch = editor.switches.matching(label).firstMatch
                return [checkBox, toggleSwitch].first(where: hit)
            }
            toggle.click()
        }

        func editTag(_ tag: String, replacing oldTag: String? = nil, line: UInt = #line) throws {
            let add = editor.buttons.matching(named("Tags")).firstMatch
            if oldTag == nil {
                try editorControl("Expected the Add Tags button", line: line) { hit(add) ? add : nil }.click()
            }
            let input = try editorControl("Expected one tag input", line: line) {
                if let oldTag {
                    let existing = editor.textFields.matching(NSPredicate(format: "value == %@", oldTag)).firstMatch
                    return hit(existing) ? existing : nil
                }
                let namedInput = editor.textFields.matching(named("Tags")).firstMatch
                if hit(namedInput) { return namedInput }
                // A blank TextField can omit its AX label. The tag input sits
                // between Folder and the Tags button in the Organization section.
                let folder = field("Folder", placeholder: "Parent/Child", in: editor)
                guard folder.exists, add.exists else { return nil }
                let folderY = folder.frame.midY
                let addY = add.frame.midY
                let fields = editor.textFields.allElementsBoundByIndex.filter {
                    let y = $0.frame.midY
                    return y > folderY && y < addY
                }
                return fields.count == 1 && hit(fields[0]) ? fields[0] : nil
            }
            session.type(tag, into: input, replacing: oldTag != nil)
        }

        func save(showing titles: [String], line: UInt = #line) throws {
            let button = session.visible("entry.save", line: line)
            try click(button, "Expected the Save button", line: line)
            session.wait("Save did not dismiss the entry editor", file: #filePath, line: line) {
                !button.exists && !editor.exists
            }
            let working = window.staticTexts.matching(named("Working…")).firstMatch
            session.wait("Save did not return to editable entry detail", file: #filePath, line: line) {
                !working.exists && edit.exists
            }
            expectRows(titles, "Entry list after Save did not match", line: line)
        }

        func create(
            _ title: String, username: String, tag: String, favorite: Bool, folder: String? = nil,
            showing titles: [String], line: UInt = #line
        ) throws {
            let newEntry = app.buttons.matching(named("New Entry")).firstMatch
            try click(newEntry, "Expected the New Entry toolbar button")
            session.type(title, into: session.visible("entry.title"))
            session.type(username, into: session.visible("entry.username"))
            if favorite { try toggleFavorite() }
            if let folder { session.type(folder, into: try editorFolder()) }
            try editTag(tag)
            try save(showing: titles, line: line)
        }

        func openRow(_ title: String, line: UInt = #line) throws {
            // Changing the sidebar filter clears the detail before each call.
            session.wait("Expected a cleared entry selection", file: #filePath, line: line) { !edit.exists }
            try requireTarget("Expected a clickable entry row", line: line) {
                let row = rows.allElementsBoundByAccessibilityElement.first { rowTitle($0) == title }
                guard let row else { return nil }
                if hit(row) { return row }
                if let listRow = nativeRow(row.identifier), hit(listRow) { return listRow }
                return nil
            }.click()
            session.wait("Selecting the entry did not load its detail", file: #filePath, line: line) { edit.exists }
        }

        func chooseMenuItem(_ name: String, submenu: String? = nil, line: UInt = #line) throws {
            let item = app.menuItems.matching(named(name)).firstMatch
            if let submenu {
                let parent = app.menuItems.matching(named(submenu)).firstMatch
                session.wait("Expected the sort option or its submenu", line: line) { hit(item) || hit(parent) }
                if !hit(item) {
                    try requireTarget("Expected the sort submenu", line: line) { hit(parent) ? parent : nil }.hover()
                }
            }
            try click(item, "Expected the menu option", line: line)
        }

        func sort(_ order: String, showing titles: [String], line: UInt = #line) throws {
            try click(control("vault.entry.sort"), "Expected the Sort menu", line: line)
            try chooseMenuItem(order, submenu: "Order", line: line)
            expectRows(titles, "Sorting did not produce the expected row order", line: line)
        }

        session.launch()
        try create(charlie, username: "middle-user", tag: team, favorite: false, showing: [charlie])
        try create(bravo, username: "alpha-user", tag: teamExtra, favorite: true, folder: target, showing: [bravo, charlie])
        try create(alpha, username: "zulu-user", tag: team, favorite: true, folder: "\(source)/\(child)", showing: byTitle)

        // B09. The adjacent tag shares a prefix, and Favorites and Tags overlap only on Alpha.
        try selectSidebar(favorites, showing: [alpha, bravo])
        try selectSidebar("vault.filter.tag.\(team)", showing: [alpha, charlie])
        try selectSidebar("vault.filter.tag.\(teamExtra)", showing: [bravo])
        try selectSidebar(all, showing: byTitle)
        try openRow(alpha)
        try click(edit, "Expected the selected entry's Edit button")
        XCTAssertTrue(session.visible("entry.title").value as? String == alpha, "Unexpected entry in the editor")
        try toggleFavorite()
        try editTag(replacement, replacing: team)
        try save(showing: byTitle)
        try selectSidebar(favorites, showing: [bravo])
        try selectSidebar("vault.filter.tag.\(team)", showing: [charlie])
        try selectSidebar("vault.filter.tag.\(replacement)", showing: [alpha])
        session.reopen()
        expectRows(byTitle, "Reopening did not restore the three fixtures")
        try selectSidebar(favorites, showing: [bravo])
        try selectSidebar("vault.filter.tag.\(team)", showing: [charlie])
        try selectSidebar("vault.filter.tag.\(teamExtra)", showing: [bravo])
        try selectSidebar("vault.filter.tag.\(replacement)", showing: [alpha])

        // B10. Opening the same vault in a new process starts a fresh usage
        // session. Space the reads to avoid the service's whole-second ties.
        var lastSelection: TimeInterval?
        func selectForRecent(_ title: String, line: UInt = #line) throws {
            if let lastSelection {
                session.wait("Clock did not advance between selections", line: line) {
                    ProcessInfo.processInfo.systemUptime - lastSelection > 1
                }
            }
            try openRow(title, line: line)
            lastSelection = ProcessInfo.processInfo.systemUptime
        }

        try selectSidebar(all, showing: byTitle)
        try selectForRecent(charlie)
        try selectSidebar(recent, showing: [charlie])
        try selectSidebar(all, showing: byTitle)
        try selectForRecent(alpha)
        try selectSidebar(recent, showing: [alpha, charlie])
        try selectSidebar(all, showing: byTitle)
        try selectForRecent(bravo)
        try selectSidebar(recent, showing: [bravo, alpha, charlie])
        try selectForRecent(charlie)
        let byRecent = [charlie, bravo, alpha]
        expectRows(byRecent, "Selecting an entry in Recent did not move it to the top")
        try sort("Title", showing: byTitle)
        try sort("Username", showing: byUsername)
        try selectSidebar(all, showing: byTitle)
        try sort("Recently used", showing: byRecent)
        try selectSidebar(recent, showing: byUsername)
        try selectSidebar(all, showing: byRecent)

        // B08. Move the parent through the manager with a populated child.
        try selectSidebar("vault.filter.group.\(target)", showing: [bravo])
        try selectSidebar(all, showing: byRecent)
        try clickSidebar("vault.filter.groups.manage")
        let groups = app.sheets.containing(named("Folders")).firstMatch
        let picker = groups.popUpButtons.firstMatch
        try click(picker, "Expected the folder picker")
        try chooseMenuItem(source)
        let path = field("Full path", placeholder: "Parent/Child", in: groups)
        session.wait("The selected source folder did not populate its path") {
            hit(path) && path.value as? String == source
        }
        session.type(destination, into: path, replacing: true)
        let move = groups.buttons.matching(named("Move folder")).firstMatch
        try click(move, "Expected the Move folder action")
        let destinationID = "vault.filter.group.\(destination)"
        let destinationItem = control(destinationID)
        let sourceItem = control("vault.filter.group.\(source)")
        session.wait("The folder manager did not close after the move", file: #filePath) { !groups.exists }
        session.wait("The moved branch did not replace the original in the sidebar", file: #filePath) {
            destinationItem.exists && !sourceItem.exists
        }
        expectRows([alpha], "The move did not automatically filter to the destination")
        if let row = nativeRow(destinationID) {
            session.wait("The moved folder's sidebar row was not selected", file: #filePath) { row.isSelected }
        }
        try selectSidebar("vault.filter.group.\(target)", showing: [bravo, alpha])
        try selectSidebar("vault.filter.group.\(movedChild)", showing: [alpha])
        session.reopen()
        expectRows(byTitle, "Reopening after the folder move did not restore all fixtures")
        try selectSidebar("vault.filter.group.\(target)", showing: [alpha, bravo])
        try selectSidebar("vault.filter.group.\(movedChild)", showing: [alpha])
        try openRow(alpha)
        try click(edit, "Expected Edit for the moved entry")
        let savedFolder = try editorFolder()
        XCTAssertTrue(savedFolder.value as? String == movedChild, "Nested path was not saved")
        app.typeKey(.escape, modifierFlags: [])
        session.wait("The entry editor did not close") { !editor.exists }
    }
}
