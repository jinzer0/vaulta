import XCTest

final class VaultaPrivateRecordUITests: XCTestCase {
    @MainActor
    func testPrivateRecordMaskingAndReopen() throws {
        continueAfterFailure = false
        let session = try WorkspaceTestSession(test: self)
        let app = session.app
        let records = [
            (kind: "Note", title: "Milestone memo",
             main: (name: "Notes", original: "FixtureMemo41", updated: "FixtureMemo72"),
             custom: (name: "Memo reference", original: "FixtureNoteRef26", updated: "FixtureNoteRef57")),
            (kind: "Secret", title: "Milestone credential",
             main: (name: "Secret", original: "FixtureKey35", updated: "FixtureKey89"),
             custom: (name: "Credential reference", original: "FixtureSecretRef13", updated: "FixtureSecretRef64")),
        ]
        let protectedValues = records.flatMap {
            [$0.main.original, $0.main.updated, $0.custom.original, $0.custom.updated]
        }
        let window = app.windows.firstMatch
        let editor = app.sheets.containing(.button, identifier: "entry.save").firstMatch
        let picker = editor.popUpButtons["entry.kind"].firstMatch
        let addField = editor.buttons["entry.custom.add"].firstMatch
        let customName = editor.textFields["entry.custom.name"].firstMatch
        let customKind = editor.popUpButtons["entry.custom.kind"].firstMatch
        let protectedCheckbox = editor.checkBoxes["entry.custom.protected"].firstMatch
        let protectedSwitch = editor.switches["entry.custom.protected"].firstMatch
        let customValue = editor.secureTextFields["entry.custom.value"].firstMatch

        func stringValue(_ value: Any?) -> String? {
            (value as? NSAttributedString)?.string ?? (value as? String)
        }

        func snapshotText(_ root: XCUIElementSnapshot) -> [String] {
            var pending = [root]
            var text: [String] = []
            while let node = pending.popLast() {
                pending.append(contentsOf: node.children)
                text += [node.label, node.title, stringValue(node.value) ?? "", node.identifier,
                         node.placeholderValue ?? ""]
            }
            return text
        }

        func assertPrivate(_ anchor: String, except visibleValue: String? = nil, line: UInt = #line) throws {
            let root = try XCTUnwrap(try? app.snapshot(), "Accessibility snapshot unavailable", line: line)
            let text = snapshotText(root)
            XCTAssertTrue(text.contains(anchor), "Expected control missing from accessibility snapshot", line: line)
            let exposed = protectedValues.contains { value in
                value != visibleValue && text.contains { $0.contains(value) }
            }
            XCTAssertFalse(exposed, "Protected record value exposed in accessibility snapshot", line: line)
        }

        func checkDetail(_ field: String, label: String, value: String, line: UInt = #line) throws {
            let heading = window.staticTexts[label].firstMatch
            let revealID = field.hasPrefix("custom:") ? "entry.reveal." + field : "entry.reveal"
            let toggle = window.buttons[revealID].firstMatch
            let valueText = window.staticTexts["entry.value." + field].firstMatch
            func visibleValue(_ expected: String) -> Bool {
                valueText.exists && [valueText.label, valueText.title, stringValue(valueText.value)].contains(expected)
            }
            session.wait("Expected a masked detail row for \(label)", line: line) {
                heading.exists && toggle.isHittable && visibleValue("Hidden")
            }
            try assertPrivate(revealID, line: line)
            toggle.click()
            session.wait("Revealed value did not match for \(label)", line: line) { visibleValue(value) }
            try assertPrivate(revealID, except: value, line: line)
            toggle.click()
            session.wait("Detail row did not mask again for \(label)", line: line) { visibleValue("Hidden") }
            try assertPrivate(revealID, line: line)
        }

        func input(notes: Bool) -> XCUIElement {
            if !notes { return editor.secureTextFields["entry.password"].firstMatch }
            let textView = editor.textViews["entry.notes"].firstMatch
            if textView.exists { return textView }
            return editor.descendants(matching: .any).matching(identifier: "entry.notes").firstMatch.textViews.firstMatch
        }

        func waitInEditor(_ message: String, scrollDelta: CGFloat = -120, line: UInt = #line, until condition: () -> Bool) {
            let form = editor.scrollViews.firstMatch
            for delta in [scrollDelta, -scrollDelta] {
                for _ in 0..<5 {
                    if condition() { return }
                    guard form.exists else { break }
                    form.scroll(byDeltaX: 0, deltaY: delta)
                }
            }
            session.wait(message, line: line, until: condition)
        }

        func customInput(line: UInt = #line) -> XCUIElement {
            waitInEditor("Expected the protected custom value input", line: line) { customValue.isHittable }
            return customValue
        }

        func checkEditedKind(_ kind: String, line: UInt = #line) {
            session.wait("Expected the saved record type in the editor", line: line) {
                picker.exists && [stringValue(picker.value), picker.title, picker.label].contains(kind)
            }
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
            session.type(record.main.original, into: input(notes: notes))

            waitInEditor("Expected the Add field button") { addField.isHittable }
            addField.click()
            waitInEditor("Expected the custom field name input") { customName.isHittable }
            session.type(record.custom.name, into: customName)
            waitInEditor("Expected the custom field Protected toggle") {
                protectedCheckbox.isHittable || protectedSwitch.isHittable
            }
            let protectedToggle = protectedCheckbox.isHittable ? protectedCheckbox : protectedSwitch
            protectedToggle.click()
            session.type(record.custom.original, into: customInput())
            try assertPrivate("entry.save", except: notes ? record.main.original : nil)
            save()
            try checkDetail(notes ? "notes" : "password", label: record.main.name, value: record.main.original)
            try checkDetail("custom:" + record.custom.name, label: record.custom.name, value: record.custom.original)

            session.visible("entry.edit").click()
            checkEditedKind(record.kind)
            let custom = customInput()
            try assertPrivate("entry.save")
            session.type(record.custom.updated, into: custom, replacing: true)
            try assertPrivate("entry.save")
            if notes {
                let editNotes = editor.buttons["entry.notes.reveal"].firstMatch
                waitInEditor("Expected the note editor reveal control", scrollDelta: 120) { editNotes.isHittable }
                XCTAssertFalse(input(notes: true).exists, "Saved note was editable before reveal")
                try assertPrivate("entry.notes.reveal")
                editNotes.click()
            }
            waitInEditor("Expected an editable record input", scrollDelta: 120) { input(notes: notes).isHittable }
            let field = input(notes: notes)
            if notes {
                session.wait("Revealed note editor value did not match") { stringValue(field.value) == record.main.original }
            } else {
                try assertPrivate("entry.password")
            }
            session.type(record.main.updated, into: field, replacing: true)
            try assertPrivate("entry.save", except: notes ? record.main.updated : nil)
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
            try checkDetail(record.kind == "Note" ? "notes" : "password", label: record.main.name,
                            value: record.main.updated)
            try checkDetail("custom:" + record.custom.name, label: record.custom.name, value: record.custom.updated)
            session.visible("entry.edit").click()
            checkEditedKind(record.kind)
            waitInEditor("Expected a protected text field after reopen") {
                let toggle = protectedCheckbox.exists ? protectedCheckbox : protectedSwitch
                guard customKind.exists && customValue.exists && toggle.exists else { return false }
                let isOn = (toggle.value as? NSNumber)?.boolValue ?? ["1", "On"].contains(toggle.value as? String ?? "")
                return isOn && [stringValue(customKind.value), customKind.title, customKind.label].contains("Text")
            }
            try assertPrivate("entry.save")
            app.typeKey(.escape, modifierFlags: [])
            session.wait("Record editor did not close") { !editor.exists && !app.sheets.firstMatch.exists }
        }
    }
}
