import XCTest

final class VaultaRecoveryMaterialUITests: XCTestCase {
    @MainActor
    func testRecoveryMaterialMaskingAndReopen() throws {
        continueAfterFailure = false
        let session = try WorkspaceTestSession(test: self)
        let app = session.app
        let title = "Milestone Recovery Fixture"
        let key = "SyntheticRecoveryKey38"
        let words = ["juniper", "marzipan"]
        let originalCode = "SYNTH-USED-1739"
        let replacementCode = "SYNTH-NEXT-6284"
        let secrets = [key, originalCode, replacementCode] + words

        let save = session.element("entry.save")
        let editor = app.sheets.containing(.button, identifier: "entry.save").firstMatch
        let editorForm = editor.scrollViews.firstMatch
        let window = app.windows.firstMatch
        let edit = window.buttons["entry.edit"].firstMatch
        let recoverySectionID = "entry.recovery.section"

        func detailForm(line: UInt = #line) throws -> XCUIElement {
            var form: XCUIElement?
            session.wait("Expected the recovery detail form", line: line) {
                guard edit.exists, !edit.frame.isEmpty else { return false }
                // The header stays in place when rows in the form scroll out of accessibility.
                let centerX = edit.frame.midX
                form = window.scrollViews.allElementsBoundByIndex.first {
                    $0.frame.minX < centerX && centerX < $0.frame.maxX
                }
                return form != nil
            }
            return try XCTUnwrap(form, line: line)
        }

        func identified(_ id: String) -> NSPredicate {
            NSPredicate(format: "identifier == %@", id)
        }

        func named(_ name: String) -> NSPredicate {
            NSPredicate(format: "identifier == %@ OR label == %@ OR title == %@", name, name, name)
        }

        func findInForm(_ form: XCUIElement, until ready: () -> Bool) -> Bool {
            for delta in [-120.0, 120.0] as [CGFloat] {
                for _ in 0..<8 {
                    if ready() { return true }
                    guard form.exists else { return false }
                    form.scroll(byDeltaX: 0, deltaY: delta)
                }
            }
            return ready()
        }

        func scrollTo(_ message: String, in form: XCUIElement, line: UInt = #line, ready: () -> Bool) {
            if !findInForm(form, until: ready) {
                session.wait(message, line: line, until: ready)
            }
        }

        func openSection(_ id: String, in form: XCUIElement) {
            session.wait("Expected the form containing \(id)") { form.exists }
            let buttons = form.buttons.matching(identified(id))
            let button = buttons.firstMatch
            scrollTo("Expected a clickable expansion button for \(id)", in: form) {
                button.isHittable && button.isEnabled
            }
            XCTAssertEqual(buttons.count, 1, "Expected exactly one expansion button for \(id) in the form")
            XCTAssertEqual(button.value as? String, "Collapsed", "Expected \(id) to start collapsed")
            button.click()
            session.wait("Expected \(id) to report Expanded after one click") {
                button.exists && (button.value as? String) == "Expanded"
            }
        }

        func expectBackupWarning(in form: XCUIElement, line: UInt = #line) {
            let warning = form.descendants(matching: .any).matching(identified("entry.recovery.backup-warning")).firstMatch
            scrollTo("Expected the backup warning in the expanded recovery section", in: form, line: line) {
                warning.exists
            }
        }

        func enter(_ value: String, field name: String) {
            let id = "entry.recovery.input." + name
            let match = identified(id)
            let anchor = editor.descendants(matching: .any).matching(match).firstMatch
            scrollTo("Input \(id) was missing from accessibility", in: editorForm) {
                anchor.exists
            }
            let queries = [editor.secureTextFields.matching(match), anchor.secureTextFields]
            guard let field = queries.first(where: { $0.count == 1 })?.firstMatch else {
                XCTFail("Input \(id) did not have a unique secure text field")
                return
            }
            scrollTo("Secure input \(id) was not clickable", in: editorForm) {
                field.isHittable && field.isEnabled
            }
            session.type(value, into: field)
        }

        func issue(_ value: String, action: String, line: UInt = #line) {
            enter(value, field: "codes")
            let button = editor.buttons.matching(named(action)).firstMatch
            scrollTo("Expected the \(action) button", in: editorForm, line: line) {
                button.isHittable && button.isEnabled
            }
            button.click()
        }

        func expectUnused(_ count: Int, in form: XCUIElement, line: UInt = #line) {
            let summary = form.descendants(matching: .any).matching(named("Recovery · \(count) unused")).firstMatch
            scrollTo("Expected \(count) unused recovery codes", in: form, line: line) { summary.exists }
        }

        func checkSnapshot(id: String, revealed: String? = nil, line: UInt = #line) throws {
            let expected = revealed ?? "Hidden"
            let root = try XCTUnwrap(try? app.snapshot(), "Accessibility snapshot unavailable", line: line)
            var matches = 0
            var foundSecret = false
            var pending = [root]
            while let node = pending.popLast() {
                pending.append(contentsOf: node.children)
                let value = (node.value as? NSAttributedString)?.string ?? (node.value as? String) ?? ""
                let text = [node.label, node.title, value, node.identifier, node.placeholderValue ?? ""]
                let isTarget = node.identifier == id && node.elementType == .staticText
                if isTarget && text.contains(expected) { matches += 1 }
                if secrets.contains(where: { secret in
                    !(isTarget && secret == revealed) && text.contains { $0.contains(secret) }
                }) {
                    foundSecret = true
                }
            }
            XCTAssertEqual(matches, 1, "Expected one matching recovery value in accessibility", line: line)
            XCTAssertFalse(foundSecret, "Unexpected recovery material in accessibility", line: line)
        }

        func checkRevealCycle(id: String, name: String, value: String, in form: XCUIElement,
                              line: UInt = #line) throws {
            let prefix = "entry.recovery." + id
            let reveal = window.buttons.matching(identified(prefix + ".reveal"))
            let copy = window.buttons.matching(identified(prefix + ".copy"))
            let valueID = prefix + ".value"
            scrollTo("Expected the recovery row actions for \(name)", in: form, line: line) {
                reveal.count == 1 && reveal.firstMatch.isHittable && copy.count == 1
            }
            XCTAssertEqual(reveal.firstMatch.label, "Reveal " + name, line: line)
            XCTAssertEqual(copy.firstMatch.label, "Copy " + name, line: line)
            try checkSnapshot(id: valueID, line: line)
            reveal.firstMatch.click()
            session.wait("Expected the row's Hide action", line: line) {
                reveal.firstMatch.label == "Hide " + name
            }
            try checkSnapshot(id: valueID, revealed: value, line: line)
            reveal.firstMatch.click()
            session.wait("Expected the row's Reveal action", line: line) {
                reveal.firstMatch.label == "Reveal " + name
            }
            try checkSnapshot(id: valueID, line: line)
        }

        session.launch()
        app.typeKey("n", modifierFlags: .command)
        session.type(title, into: session.visible("entry.title"))
        let picker = editor.popUpButtons["entry.kind"].firstMatch
        session.wait("Expected the entry Type picker") { picker.isHittable }
        picker.click()
        let kind = app.menuItems["Recovery"].firstMatch
        session.wait("Expected Recovery in the Type menu") { kind.exists }
        kind.click()
        openSection(recoverySectionID, in: editorForm)
        expectBackupWarning(in: editorForm)
        expectUnused(0, in: editorForm)
        enter(key, field: "key")
        enter(words.joined(separator: " "), field: "phrase")
        issue(originalCode, action: "Add codes")
        expectUnused(1, in: editorForm)

        let checkbox = editor.checkBoxes.matching(named("Used")).firstMatch
        let toggle = editor.switches.matching(named("Used")).firstMatch
        scrollTo("Expected the original code's Used toggle", in: editorForm) {
            checkbox.isHittable || toggle.isHittable
        }
        (checkbox.isHittable ? checkbox : toggle).click()
        expectUnused(0, in: editorForm)
        issue(replacementCode, action: "Archive and replace codes")
        expectUnused(1, in: editorForm)
        save.click()
        session.wait("Recovery entry save did not finish") {
            !save.exists && !app.sheets.firstMatch.exists && session.element("entry.edit").isHittable
        }
        let savedForm = try detailForm()
        openSection(recoverySectionID, in: savedForm)
        expectBackupWarning(in: savedForm)
        expectUnused(1, in: savedForm)
        try checkRevealCycle(id: "word.1", name: "Word 1", value: words[0], in: savedForm)

        session.reopen()
        app.typeKey("k", modifierFlags: .command)
        let search = session.visible("quick.search")
        session.type(title, into: search)
        let results = app.descendants(matching: .any).matching(identifier: "quick.result")
        session.wait("Expected the saved recovery entry in Quick Search") {
            results.count == 1 && [results.firstMatch.label, results.firstMatch.title].contains { $0.contains(title) }
        }
        app.typeKey(.return, modifierFlags: [])
        session.wait("Quick Search did not close") {
            !search.exists && !app.sheets.firstMatch.exists && session.element("entry.edit").isHittable
        }
        let reopenedForm = try detailForm()
        openSection(recoverySectionID, in: reopenedForm)
        expectBackupWarning(in: reopenedForm)
        expectUnused(1, in: reopenedForm)
        openSection("entry.recovery.retired.1.section", in: reopenedForm)
        let retiredReveal = reopenedForm.buttons.matching(identified("entry.recovery.retired.1.1.reveal")).firstMatch
        scrollTo("Expected the retired code's Reveal button in the expanded batch", in: reopenedForm) {
            retiredReveal.isHittable
        }
        try checkRevealCycle(id: "key", name: "Recovery key", value: key, in: reopenedForm)
        for (index, word) in words.enumerated() {
            try checkRevealCycle(id: "word.\(index + 1)", name: "Word \(index + 1)", value: word, in: reopenedForm)
        }
        try checkRevealCycle(id: "current.1", name: "Code 1", value: replacementCode, in: reopenedForm)
        try checkRevealCycle(id: "retired.1.1", name: "Retired batch 1 code 1, used", value: originalCode, in: reopenedForm)
    }
}
