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
        let detailForm = window.scrollViews.containing(.button, identifier: "entry.trash").firstMatch

        func named(_ name: String, prefix: Bool = false) -> NSPredicate {
            if prefix {
                return NSPredicate(format: "identifier BEGINSWITH %@ OR label BEGINSWITH %@ OR title BEGINSWITH %@",
                                   name, name, name)
            }
            return NSPredicate(format: "identifier == %@ OR label == %@ OR title == %@", name, name, name)
        }

        func scrollTo(_ message: String, in form: XCUIElement, file: StaticString = #filePath,
                      line: UInt = #line, ready: () -> Bool) {
            for delta in [-120.0, 120.0] as [CGFloat] {
                for _ in 0..<8 {
                    if ready() { return }
                    guard form.exists else { break }
                    form.scroll(byDeltaX: 0, deltaY: delta)
                }
            }
            session.wait(message, file: file, line: line, until: ready)
        }

        func openDisclosure(_ name: String, in form: XCUIElement, prefix: Bool = false,
                            line: UInt = #line) throws {
            let match = named(name, prefix: prefix)
            let triangle = form.disclosureTriangles.matching(match).firstMatch
            let button = form.buttons.matching(match).firstMatch
            let label = NSCompoundPredicate(andPredicateWithSubpredicates: [
                NSPredicate(format: "elementType == %@", NSNumber(value: XCUIElement.ElementType.staticText.rawValue)),
                match,
            ])
            let labelledTriangle = form.disclosureTriangles.containing(label).firstMatch
            let labelledButton = form.buttons.containing(label).firstMatch
            var control: XCUIElement?
            scrollTo("Expected the \(name) disclosure", in: form, line: line) {
                control = [triangle, button, labelledTriangle, labelledButton].first { $0.isHittable }
                return control != nil
            }
            try XCTUnwrap(control, "Missing recovery disclosure", line: line).click()
        }

        func enter(_ value: String, field label: String, line: UInt = #line) {
            let match = NSCompoundPredicate(orPredicateWithSubpredicates: [
                named(label), NSPredicate(format: "placeholderValue == %@", label),
            ])
            let field = editor.secureTextFields.matching(match).firstMatch
            scrollTo("Expected the \(label) field", in: editorForm, line: line) { field.isHittable }
            session.type(value, into: field)
        }

        func issue(_ value: String, action: String, line: UInt = #line) {
            enter(value, field: "New recovery codes", line: line)
            let button = editor.buttons.matching(named(action)).firstMatch
            scrollTo("Expected the \(action) button", in: editorForm, line: line) {
                button.isHittable && button.isEnabled
            }
            button.click()
        }

        func expectUnused(_ count: Int, in form: XCUIElement, line: UInt = #line) {
            let summary = form.descendants(matching: .any).matching(named("Recovery · \(count) unused")).firstMatch
            session.wait("Expected \(count) unused recovery codes", line: line) { summary.exists }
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

        func checkRevealCycle(id: String, name: String, value: String, line: UInt = #line) throws {
            let prefix = "entry.recovery." + id
            let reveal = window.buttons.matching(NSPredicate(format: "identifier == %@", prefix + ".reveal"))
            let copy = window.buttons.matching(NSPredicate(format: "identifier == %@", prefix + ".copy"))
            let valueID = prefix + ".value"
            scrollTo("Expected the recovery row actions", in: detailForm, line: line) {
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
        try openDisclosure("Recovery · 0 unused", in: editorForm)
        enter(key, field: "Recovery key")
        enter(words.joined(separator: " "), field: "Recovery phrase")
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
        try openDisclosure("Recovery · 1 unused", in: detailForm)
        try checkRevealCycle(id: "word.1", name: "Word 1", value: words[0])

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
        try openDisclosure("Recovery · 1 unused", in: detailForm)
        try openDisclosure("Retired ", in: detailForm, prefix: true)
        try checkRevealCycle(id: "key", name: "Recovery key", value: key)
        for (index, word) in words.enumerated() {
            try checkRevealCycle(id: "word.\(index + 1)", name: "Word \(index + 1)", value: word)
        }
        try checkRevealCycle(id: "current.1", name: "Code 1", value: replacementCode)
        try checkRevealCycle(id: "retired.1.1", name: "Retired batch 1 code 1, used", value: originalCode)
    }
}
