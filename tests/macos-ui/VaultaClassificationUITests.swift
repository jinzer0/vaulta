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
        let editorElements = editor.descendants(matching: .any)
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
            let match = identifier(id)
            let filters = NSPredicate(format: "identifier BEGINSWITH %@", "vault.filter.")
            let scrollers = [window.scrollViews, window.outlines, window.tables].map {
                $0.containing(filters).firstMatch
            }
            func target() -> XCUIElement? {
                if id == "vault.filter.groups.manage" {
                    let buttons = [window.buttons.matching(match).firstMatch, item.buttons.firstMatch,
                                   window.buttons.containing(match).firstMatch]
                    return buttons.first { hit($0) && $0.isEnabled }
                }
                if hit(item) { return item }
                if let row = nativeRow(id), hit(row) { return row }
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
            session.wait("\(message). The editor form did not become available", file: #filePath, line: line) {
                resolve() != nil || form.exists
            }
            for delta in [CGFloat(-120), 120] {
                for _ in 0..<7 {
                    if let control = resolve() { return control }
                    guard form.exists else { break }
                    form.scroll(byDeltaX: 0, deltaY: delta)
                }
            }
            return try requireTarget(message, line: line, resolve)
        }

        func field(_ name: String, placeholder: String, in sheet: XCUIElement) -> XCUIElement {
            let selector = NSCompoundPredicate(orPredicateWithSubpredicates: [
                named(name), NSPredicate(format: "placeholderValue == %@ OR label == %@", placeholder, placeholder),
            ])
            return sheet.textFields.matching(selector).firstMatch
        }

        func editorTextFields(_ id: String) -> [XCUIElement] {
            let match = identifier(id)
            let exact = editorElements.matching(match).firstMatch
            // SwiftUI can put the identifier on the field or its AX container.
            return [editor.textFields.matching(match).firstMatch, exact.textFields.firstMatch, exact]
        }

        func editorTextField(_ id: String, line: UInt = #line) throws -> XCUIElement {
            let candidates = editorTextFields(id)
            return try editorControl("Expected a hittable \(id) field", line: line) {
                candidates.first(where: hit)
            }
        }

        func expectFieldValue(_ value: String, in field: XCUIElement, _ message: String, line: UInt = #line) {
            session.wait(message, file: #filePath, line: line) {
                field.exists && field.value as? String == value
            }
        }

        func fillEntryField(_ id: String, with value: String, line: UInt = #line) throws {
            let field = try editorTextField(id, line: line)
            session.type(value, into: field)
            expectFieldValue(value, in: field, "\(id) did not accept the typed text", line: line)
        }

        func favoriteState(_ toggle: XCUIElement) -> Bool? {
            guard toggle.exists else { return nil }
            let value = toggle.value
            switch (value as? NSNumber)?.stringValue ?? (value as? String)?.lowercased() {
            case "0", "off", "false": return false
            case "1", "on", "true": return true
            default: return nil
            }
        }

        func toggleFavorite(from initial: Bool, to expected: Bool, line: UInt = #line) throws {
            let match = identifier("entry.favorite")
            let exact = editorElements.matching(match).firstMatch
            let candidates = [
                editor.checkBoxes.matching(match).firstMatch, editor.switches.matching(match).firstMatch,
                exact.checkBoxes.firstMatch, exact.switches.firstMatch, exact,
            ]
            let toggle = try editorControl("Expected a hittable entry.favorite toggle", line: line) {
                candidates.first(where: hit)
            }
            let initialState = initial ? "on" : "off"
            let expectedState = expected ? "on" : "off"
            session.wait("Expected entry.favorite to report \(initialState) before clicking", file: #filePath, line: line) {
                favoriteState(toggle) == initial
            }
            toggle.click()
            session.wait("entry.favorite did not change from \(initialState) to \(expectedState) after clicking",
                         file: #filePath, line: line) {
                favoriteState(toggle) == expected
            }
        }

        func editTag(_ tag: String, replacing oldTag: String? = nil, line: UInt = #line) throws {
            let add = editor.buttons.matching(named("Tags")).firstMatch
            if oldTag == nil {
                try editorControl("Expected the Add Tags button", line: line) { hit(add) ? add : nil }.click()
            }
            let fieldMessage = oldTag == nil ? "Expected the newly added tag field" : "Expected the tag field to replace"
            let input = try editorControl(fieldMessage, line: line) {
                if let oldTag {
                    let existing = editor.textFields.matching(NSPredicate(format: "value == %@", oldTag)).firstMatch
                    return hit(existing) ? existing : nil
                }
                let namedInput = editor.textFields.matching(named("Tags")).firstMatch
                if hit(namedInput) { return namedInput }
                // A blank TextField can omit its AX label. The tag input sits
                // between Folder and the Tags button in the Organization section.
                guard let folder = editorTextFields("entry.folder").first(where: \.exists), add.exists else { return nil }
                let folderY = folder.frame.midY
                let addY = add.frame.midY
                let fields = editor.textFields.allElementsBoundByIndex.filter {
                    let y = $0.frame.midY
                    return y > folderY && y < addY
                }
                return fields.count == 1 && hit(fields[0]) ? fields[0] : nil
            }
            session.type(tag, into: input, replacing: oldTag != nil)
            // The lookup for the original tag no longer matches after replacement.
            let updated = editor.textFields.matching(NSPredicate(format: "value == %@", tag)).firstMatch
            let message = oldTag == nil ? "The new tag field did not accept the text" : "The tag field did not accept the replacement"
            expectFieldValue(tag, in: updated, message, line: line)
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
            try click(newEntry, "Expected the New Entry toolbar button", line: line)
            try fillEntryField("entry.title", with: title, line: line)
            try fillEntryField("entry.username", with: username, line: line)
            if favorite { try toggleFavorite(from: false, to: true, line: line) }
            if let folder { try fillEntryField("entry.folder", with: folder, line: line) }
            try editTag(tag, line: line)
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
        try toggleFavorite(from: true, to: false)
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

        let groups = app.sheets.containing(identifier("vault.groups.cancel")).firstMatch
        session.wait("The Folder Manager sheet did not open after clicking Manage") { groups.exists }

        let sourcePicker = identifier("vault.groups.source")
        let anchoredPicker = groups.descendants(matching: .any).matching(sourcePicker).firstMatch
        // Depending on the SwiftUI accessibility tree, the identifier can be on the control or its container.
        let pickerCandidates = [
            groups.popUpButtons.matching(sourcePicker).firstMatch, anchoredPicker.popUpButtons.firstMatch,
            groups.menuButtons.matching(sourcePicker).firstMatch, anchoredPicker.menuButtons.firstMatch,
            groups.buttons.matching(sourcePicker).firstMatch, anchoredPicker.buttons.firstMatch,
            anchoredPicker,
        ]
        let picker = try requireTarget("The Folder Manager source picker did not become clickable") {
            pickerCandidates.first { hit($0) && $0.isEnabled }
        }
        picker.click()

        let sourceOption = app.menuItems.matching(named(source)).firstMatch
        session.wait("The Folder Manager picker did not offer the source folder") { sourceOption.exists }
        sourceOption.click()
        let path = field("Full path", placeholder: "Parent/Child", in: groups)
        session.wait("The Folder Manager path field did not become editable") { hit(path) && path.isEnabled }
        session.wait("The selected source folder did not populate its path") {
            path.exists && path.value as? String == source
        }
        session.type(destination, into: path, replacing: true)
        expectFieldValue(destination, in: path, "The folder manager path did not accept the move destination")
        let move = groups.buttons.matching(named("Move folder")).firstMatch
        session.wait("Editing the path did not enable the Move folder action") { hit(move) && move.isEnabled }
        move.click()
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
        let savedFolder = try editorTextField("entry.folder")
        XCTAssertTrue(savedFolder.value as? String == movedChild, "Nested path was not saved")
        app.typeKey(.escape, modifierFlags: [])
        session.wait("The entry editor did not close") { !editor.exists }
    }
}
