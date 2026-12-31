import XCTest

final class VaultaClassificationUITests: XCTestCase {
    @MainActor
    func testClassificationAndSorting() throws {
        continueAfterFailure = false
        let session = try WorkspaceTestSession(test: self)
        let app = session.app
        let window = app.windows.firstMatch
        let search = session.element("vault.search")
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
        let moved = "M1Moved"
        let destination = "\(target)/\(moved)"

        func named(_ label: String) -> NSPredicate {
            NSPredicate(format: "identifier == %@ OR label == %@ OR title == %@", label, label, label)
        }

        func hit(_ item: XCUIElement) -> Bool { item.exists && item.isHittable }

        func requireTarget(
            _ message: String, line: UInt = #line, _ resolve: () -> XCUIElement?
        ) throws -> XCUIElement {
            var result: XCUIElement?
            session.wait(message, line: line) {
                result = resolve()
                return result != nil
            }
            return try XCTUnwrap(result, message, line: line)
        }

        func click(_ control: XCUIElement, _ message: String, line: UInt = #line) throws {
            try requireTarget(message, line: line) { hit(control) ? control : nil }.click()
        }

        // EntryLine combines title, username and the favorite icon. The search
        // field anchors the list column, excluding the matching detail header.
        func paneItem(_ predicate: NSPredicate, sidebar: Bool, hittable: Bool = true) -> XCUIElement? {
            guard search.exists else { return nil }
            let searchFrame = search.frame
            guard !searchFrame.isEmpty else { return nil }
            return window.descendants(matching: .any).matching(predicate).allElementsBoundByIndex.first { item in
                let frame = item.frame
                guard !frame.isEmpty else { return false }
                let inPane = sidebar
                    ? frame.midX < searchFrame.minX
                    : frame.midY > searchFrame.maxY && (searchFrame.minX...searchFrame.maxX).contains(frame.midX)
                return inPane && (!hittable || item.isHittable)
            }
        }

        func sidebarItem(_ name: String, hittable: Bool = true) -> XCUIElement? {
            paneItem(named(name), sidebar: true, hittable: hittable)
        }

        func entryRow(_ title: String) -> XCUIElement? {
            let label = NSPredicate(format: "identifier == %@ OR label CONTAINS %@", title, title)
            return paneItem(label, sidebar: false)
        }

        func expectRows(_ titles: [String], _ message: String, line: UInt = #line) {
            // The footer counts all filtered entries, including any offscreen rows.
            let count = window.staticTexts.matching(named("\(titles.count) entries")).firstMatch
            session.wait(message, line: line) {
                guard count.exists else { return false }
                let positions = titles.compactMap { entryRow($0)?.frame.midY }
                return positions.count == titles.count
                    && zip(positions, positions.dropFirst()).allSatisfy { $0.0 < $0.1 }
            }
        }

        func selectSidebar(_ name: String, showing titles: [String], line: UInt = #line) throws {
            try requireTarget("Expected the sidebar item", line: line) { sidebarItem(name) }.click()
            expectRows(titles, "Sidebar membership or order did not match", line: line)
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

        func save(_ title: String, line: UInt = #line) throws {
            let button = session.visible("entry.save", line: line)
            try click(button, "Expected the Save button", line: line)
            session.wait("Save did not return to the saved entry", line: line) {
                !button.exists && edit.exists && !window.staticTexts["Working…"].firstMatch.exists
                    && entryRow(title) != nil
            }
        }

        func create(_ title: String, username: String, tag: String, favorite: Bool, folder: String? = nil) throws {
            let newEntry = app.buttons.matching(named("New Entry")).firstMatch
            try click(newEntry, "Expected the New Entry toolbar button")
            session.type(title, into: session.visible("entry.title"))
            session.type(username, into: session.visible("entry.username"))
            if favorite { try toggleFavorite() }
            if let folder { session.type(folder, into: try editorFolder()) }
            try editTag(tag)
            try save(title)
        }

        func openRow(_ title: String, line: UInt = #line) throws {
            // Changing the sidebar filter clears the detail before each call.
            session.wait("Expected a cleared entry selection", line: line) { !edit.exists }
            try requireTarget("Expected a visible entry row", line: line) { entryRow(title) }.click()
            session.wait("Selecting the entry did not load its detail", line: line) { edit.exists }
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
            let name = named("Sort")
            let controls = [window.menuButtons, window.popUpButtons, window.buttons]
            try requireTarget("Expected the Sort menu", line: line) {
                controls.lazy.map { $0.matching(name).firstMatch }.first(where: hit)
            }.click()
            try chooseMenuItem(order, submenu: "Order", line: line)
            expectRows(titles, "Sorting did not produce the expected row order", line: line)
        }

        session.launch()
        try create(charlie, username: "middle-user", tag: team, favorite: false)
        try create(bravo, username: "alpha-user", tag: teamExtra, favorite: true, folder: target)
        try create(alpha, username: "zulu-user", tag: team, favorite: true, folder: "\(source)/\(child)")
        expectRows(byTitle, "All entries did not default to Title order")

        // B09. The adjacent tag shares a prefix, and Favorites and Tags overlap only on Alpha.
        try selectSidebar("Favorites", showing: [alpha, bravo])
        try selectSidebar(team, showing: [alpha, charlie])
        try selectSidebar(teamExtra, showing: [bravo])
        try selectSidebar("All entries", showing: byTitle)
        try openRow(alpha)
        try click(edit, "Expected the selected entry's Edit button")
        XCTAssertTrue(session.visible("entry.title").value as? String == alpha, "Unexpected entry in the editor")
        try toggleFavorite()
        try editTag(replacement, replacing: team)
        try save(alpha)
        try selectSidebar("Favorites", showing: [bravo])
        try selectSidebar(team, showing: [charlie])
        try selectSidebar(replacement, showing: [alpha])
        session.reopen()
        expectRows(byTitle, "Reopening did not restore the three fixtures")
        try selectSidebar("Favorites", showing: [bravo])
        try selectSidebar(team, showing: [charlie])
        try selectSidebar(teamExtra, showing: [bravo])
        try selectSidebar(replacement, showing: [alpha])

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

        try selectSidebar("All entries", showing: byTitle)
        try selectForRecent(charlie)
        try selectSidebar("Recent", showing: [charlie])
        try selectSidebar("All entries", showing: byTitle)
        try selectForRecent(alpha)
        try selectSidebar("Recent", showing: [alpha, charlie])
        try selectSidebar("All entries", showing: byTitle)
        try selectForRecent(bravo)
        try selectSidebar("Recent", showing: [bravo, alpha, charlie])
        try selectForRecent(charlie)
        let byRecent = [charlie, bravo, alpha]
        expectRows(byRecent, "Selecting an entry in Recent did not move it to the top")
        try sort("Title", showing: byTitle)
        try sort("Username", showing: byUsername)
        try selectSidebar("All entries", showing: byTitle)
        try sort("Recently used", showing: byRecent)
        try selectSidebar("Recent", showing: byUsername)
        try selectSidebar("All entries", showing: byRecent)

        // B08. Move the parent through the manager with a populated child.
        try selectSidebar(target, showing: [bravo])
        try selectSidebar("All entries", showing: byRecent)
        try requireTarget("Expected the sidebar folder manager") { sidebarItem("Manage…") }.click()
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
        session.wait("The moved branch did not replace the original in the sidebar") {
            !move.exists && sidebarItem(moved) != nil && sidebarItem(source, hittable: false) == nil
        }
        expectRows([alpha], "The move did not automatically filter to the destination")
        try selectSidebar(target, showing: [bravo, alpha])
        try selectSidebar(child, showing: [alpha])
        session.reopen()
        expectRows(byTitle, "Reopening after the folder move did not restore all fixtures")
        try selectSidebar(target, showing: [alpha, bravo])
        try selectSidebar(child, showing: [alpha])
        try openRow(alpha)
        try click(edit, "Expected Edit for the moved entry")
        let savedFolder = try editorFolder()
        XCTAssertTrue(savedFolder.value as? String == "\(destination)/\(child)", "Nested path was not saved")
        app.typeKey(.escape, modifierFlags: [])
        session.wait("The entry editor did not close") { !editor.exists }
    }
}
