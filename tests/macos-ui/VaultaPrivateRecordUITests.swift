import XCTest

final class VaultaPrivateRecordUITests: XCTestCase {
    @MainActor
    func testPrivateRecordMaskingAndReopen() throws {
        continueAfterFailure = false
        let session = try WorkspaceTestSession(test: self)
        let app = session.app
        let records = [
            (kind: "Note", title: "Milestone memo", field: "Notes", original: "FixtureMemo41", updated: "FixtureMemo72"),
            (kind: "Secret", title: "Milestone credential", field: "Secret", original: "FixtureKey35", updated: "FixtureKey89"),
        ]
        let protectedValues = records.flatMap { [$0.original, $0.updated] }
        let editor = app.sheets.containing(.button, identifier: "entry.save").firstMatch
        // Type is the first popup in the editor, between Title and Username.
        let picker = editor.popUpButtons.firstMatch
        let reveal = app.buttons["entry.reveal"].firstMatch
        let hidden = app.staticTexts["Hidden"].firstMatch

        func stringValue(_ value: Any?) -> String? {
            (value as? NSAttributedString)?.string ?? (value as? String)
        }

        func snapshotText(_ root: XCUIElementSnapshot, staticOnly: Bool = false) -> [String] {
            var pending = [root]
            var text: [String] = []
            while let node = pending.popLast() {
                pending.append(contentsOf: node.children)
                if staticOnly && node.elementType != .staticText { continue }
                text += [node.label, node.title, stringValue(node.value) ?? ""]
                if !staticOnly { text += [node.identifier, node.placeholderValue ?? ""] }
            }
            return text
        }

        func assertPrivate(_ anchor: String, line: UInt = #line) throws {
            let root = try XCTUnwrap(try? app.snapshot(), "Accessibility snapshot unavailable", line: line)
            let text = snapshotText(root)
            XCTAssertTrue(text.contains(anchor), "Expected control missing from accessibility snapshot", line: line)
            XCTAssertFalse(protectedValues.contains { value in text.contains { $0.contains(value) } },
                           "Protected record value exposed in accessibility snapshot", line: line)
        }

        func checkDetail(_ field: String, value: String, line: UInt = #line) throws {
            session.wait("Expected masked record detail", line: line) {
                app.staticTexts[field].firstMatch.exists && hidden.exists && reveal.isHittable
            }
            try assertPrivate("entry.reveal", line: line)
            reveal.click()
            session.wait("Revealed record value did not match", line: line) {
                guard !hidden.exists, let root = try? app.snapshot() else { return false }
                return snapshotText(root, staticOnly: true).contains(value)
            }
            reveal.click()
            session.wait("Record did not mask again", line: line) { hidden.exists }
            try assertPrivate("entry.reveal", line: line)
        }

        func input(notes: Bool) -> XCUIElement {
            if !notes { return editor.secureTextFields["entry.password"].firstMatch }
            let textView = editor.textViews["entry.notes"].firstMatch
            if textView.exists { return textView }
            return editor.descendants(matching: .any).matching(identifier: "entry.notes").firstMatch.textViews.firstMatch
        }

        func waitInEditor(_ message: String, line: UInt = #line, until condition: () -> Bool) {
            let form = editor.scrollViews.firstMatch
            for _ in 0..<5 {
                if condition() || !form.exists { break }
                form.scroll(byDeltaX: 0, deltaY: -120)
            }
            session.wait(message, line: line, until: condition)
        }

        func save(line: UInt = #line) {
            session.visible("entry.save", line: line).click()
            session.wait("Record save did not finish", line: line) {
                !app.sheets.firstMatch.exists && !session.element("entry.save").exists
                    && !app.staticTexts["Working…"].firstMatch.exists
            }
        }

        session.launch()
        for record in records {
            let notes = record.kind == "Note"
            app.typeKey("n", modifierFlags: .command)
            session.type(record.title, into: session.visible("entry.title"))
            session.wait("Expected the Type picker") { picker.isHittable }
            picker.click()
            let option = app.menuItems[record.kind].firstMatch
            session.wait("Expected the record type in the menu") { option.exists }
            option.click()
            waitInEditor("Expected a new record input") { input(notes: notes).isHittable }
            session.type(record.original, into: input(notes: notes))
            save()
            try checkDetail(record.field, value: record.original)

            session.visible("entry.edit").click()
            session.wait("Expected the saved record type in the editor") {
                picker.exists && [stringValue(picker.value), picker.title, picker.label].contains(record.kind)
            }
            if notes {
                let editNotes = editor.buttons["entry.notes.reveal"].firstMatch
                waitInEditor("Expected the note editor reveal control") { editNotes.isHittable }
                XCTAssertFalse(input(notes: true).exists, "Saved note was editable before reveal")
                try assertPrivate("entry.notes.reveal")
                editNotes.click()
            }
            waitInEditor("Expected an editable record input") { input(notes: notes).isHittable }
            let field = input(notes: notes)
            if notes {
                session.wait("Revealed note editor value did not match") { stringValue(field.value) == record.original }
            } else {
                try assertPrivate("entry.password")
            }
            session.type(record.updated, into: field, replacing: true)
            save()
        }

        session.reopen()
        try assertPrivate("vault.search")
        for record in records {
            app.typeKey("k", modifierFlags: .command)
            let search = session.visible("quick.search")
            session.type(record.title, into: search)
            let matches = app.descendants(matching: .any).matching(identifier: "quick.result")
            session.wait("Expected the reopened record in Quick Search") {
                matches.count == 1 && [matches.firstMatch.label, matches.firstMatch.title].contains {
                    $0.contains(record.title)
                }
            }
            try assertPrivate("quick.result")
            app.typeKey(.return, modifierFlags: [])
            session.wait("Quick Search did not close") { !search.exists && !app.sheets.firstMatch.exists }
            try checkDetail(record.field, value: record.updated)
        }
    }
}
