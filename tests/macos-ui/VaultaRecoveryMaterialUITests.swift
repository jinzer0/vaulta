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

        func identified(_ id: String) -> NSPredicate {
            NSPredicate(format: "identifier == %@", id)
        }

        let editor = app.sheets.containing(.button, identifier: "entry.save").firstMatch
        let save = editor.buttons.matching(identified("entry.save")).firstMatch
        let window = app.windows.containing(.button, identifier: "entry.edit").firstMatch
        let edit = window.buttons.matching(identified("entry.edit")).firstMatch
        let recoverySectionID = "entry.recovery.section"
        let backupWarningID = "entry.recovery.backup-warning"

        session.launch()
        app.typeKey("n", modifierFlags: .command)
        let titleMatch = identified("entry.title")
        let titleField = editor.textFields.matching(titleMatch).firstMatch
        session.wait("Expected the editor title field", timeout: 30) { titleField.isHittable }
        // Keep the scroll view resolved by index after the title scrolls out of accessibility.
        let editorForms = editor.scrollViews.allElementsBoundByIndex.filter {
            $0.textFields.matching(titleMatch).firstMatch.exists
        }
        XCTAssertEqual(editorForms.count, 1, "Expected one editor scroll view containing the title field")
        let editorForm = try XCTUnwrap(editorForms.first)
        session.type(title, into: titleField)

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

        func openSection(_ id: String, childID: String, in root: XCUIElement, scrolling form: XCUIElement,
                         line: UInt = #line) {
            let match = identified(id)
            let matchingElement = root.descendants(matching: .any).matching(match).firstMatch
            let buttons = root.buttons.matching(match)
            let button = buttons.firstMatch
            let child = root.descendants(matching: .any).matching(identified(childID)).firstMatch

            func requireClickableButton() -> Bool {
                // A row can leave the accessibility tree as the form scrolls past it.
                var foundID = false
                var foundButton = false
                var foundEnabledButton = false
                let clickable = findInForm(form) {
                    guard button.exists else {
                        foundID = foundID || matchingElement.exists
                        return false
                    }
                    foundButton = true
                    guard button.isEnabled else { return false }
                    foundEnabledButton = true
                    return button.isHittable
                }
                guard clickable else {
                    if foundEnabledButton {
                        XCTFail("recovery-section-not-hittable", line: line)
                    } else if foundButton {
                        XCTFail("recovery-section-disabled", line: line)
                    } else if foundID {
                        XCTFail("recovery-section-button-missing", line: line)
                    } else {
                        XCTFail("recovery-section-id-missing", line: line)
                    }
                    return false
                }
                guard buttons.count == 1 else {
                    XCTFail("Expected exactly one recovery section button", line: line)
                    return false
                }
                return true
            }

            guard requireClickableButton() else { return }
            XCTAssertEqual(button.value as? String, "Collapsed", "Expected the recovery section to start collapsed", line: line)
            XCTAssertFalse(child.exists, "Expected the recovery section child to start hidden", line: line)
            button.click()
            guard requireClickableButton() else { return }
            session.wait("Expected the recovery section to report Expanded after one click", line: line) {
                button.exists && (button.value as? String) == "Expanded"
            }
            scrollTo("Expected the recovery section child after expansion", in: form, line: line) {
                child.exists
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

        func expectUnused(_ count: Int, in root: XCUIElement, scrolling form: XCUIElement, line: UInt = #line) {
            let summary = root.buttons.matching(identified(recoverySectionID)).firstMatch
            let expected = "Recovery · \(count) unused"
            scrollTo("Expected \(count) unused recovery codes", in: form, line: line) {
                summary.exists && [summary.label, summary.title].contains(expected)
            }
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

        let picker = editor.popUpButtons["entry.kind"].firstMatch
        session.wait("Expected the entry Type picker") { picker.isHittable }
        picker.click()
        let kind = app.menuItems["Recovery"].firstMatch
        session.wait("Expected Recovery in the Type menu") { kind.exists }
        kind.click()
        openSection(recoverySectionID, childID: backupWarningID, in: editor, scrolling: editorForm)
        expectUnused(0, in: editor, scrolling: editorForm)
        enter(key, field: "key")
        enter(words.joined(separator: " "), field: "phrase")
        issue(originalCode, action: "Add codes")
        expectUnused(1, in: editor, scrolling: editorForm)

        let usedID = "entry.recovery.current.1.used"
        let usedMatch = identified(usedID)
        let usedAnchor = editor.descendants(matching: .any).matching(usedMatch).firstMatch
        // SwiftUI can put the identifier on the toggle or its accessibility wrapper.
        let usedCandidates = [
            editor.checkBoxes.matching(usedMatch).firstMatch, editor.switches.matching(usedMatch).firstMatch,
            usedAnchor.checkBoxes.firstMatch, usedAnchor.switches.firstMatch, usedAnchor,
        ]
        var usedToggle: XCUIElement?
        scrollTo("Expected a clickable \(usedID) toggle", in: editorForm) {
            usedToggle = usedCandidates.first { $0.exists && $0.isHittable && $0.isEnabled }
            return usedToggle != nil
        }
        try XCTUnwrap(usedToggle).click()
        expectUnused(0, in: editor, scrolling: editorForm)
        issue(replacementCode, action: "Archive and replace codes")
        expectUnused(1, in: editor, scrolling: editorForm)
        save.click()
        session.wait("Recovery entry save did not finish") {
            !save.exists && !app.sheets.firstMatch.exists && edit.isHittable
        }
        let savedForm = try detailForm()
        openSection(recoverySectionID, childID: backupWarningID, in: window, scrolling: savedForm)
        expectUnused(1, in: window, scrolling: savedForm)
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
            !search.exists && !app.sheets.firstMatch.exists && edit.isHittable
        }
        let reopenedForm = try detailForm()
        openSection(recoverySectionID, childID: backupWarningID, in: window, scrolling: reopenedForm)
        expectUnused(1, in: window, scrolling: reopenedForm)
        let retiredRevealID = "entry.recovery.retired.1.1.reveal"
        openSection("entry.recovery.retired.1.section", childID: retiredRevealID, in: window, scrolling: reopenedForm)
        let retiredReveal = window.buttons.matching(identified(retiredRevealID)).firstMatch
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
