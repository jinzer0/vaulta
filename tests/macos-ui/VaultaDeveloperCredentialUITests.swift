import XCTest

final class VaultaDeveloperCredentialUITests: XCTestCase {
    private struct Credential {
        let title: String
        let kind: String
        let secretLabel: String
        let secret: String
        let service: String
        var scope: String
        let expiry: String

        var metadata: [(label: String, value: String)] {
            [("Service", service), ("Scope", scope), ("Expiry", expiry)]
        }
    }

    @MainActor
    func testDeveloperCredentialFieldsAndMasking() throws {
        continueAfterFailure = false
        let api = Credential(title: "G18 Atlas", kind: "Api", secretLabel: "API key", secret: "SyntheticG18Api47",
                             service: "Atlas fixture gateway", scope: "atlas-artifacts-read", expiry: "2035-03-14")
        var token = Credential(title: "G18 Beacon", kind: "Token", secretLabel: "Token", secret: "SyntheticG18Token82",
                               service: "Beacon fixture issuer", scope: "beacon-events-read", expiry: "2036-06-25")
        let databasePassword = "SyntheticG18Db65"
        let database = Credential(title: "G18 Quarry", kind: "Database", secretLabel: "Database URL",
                                  secret: "postgresql://fixture:\(databasePassword)@quarry.invalid/g18",
                                  service: "Quarry fixture store", scope: "quarry-reports-query", expiry: "2037-11-09")
        let fixtures = [api, database, token]
        let secrets = fixtures.map(\.secret) + [databasePassword]
        let session = try WorkspaceTestSession(test: self)
        let app = session.app
        let window = app.windows.firstMatch
        let editor = app.sheets.containing(.button, identifier: "entry.save").firstMatch
        let picker = editor.popUpButtons["entry.kind"].firstMatch
        let title = editor.textFields["entry.title"].firstMatch
        let password = editor.secureTextFields["entry.password"].firstMatch
        let edit = window.buttons["entry.edit"].firstMatch
        let reveal = window.buttons["entry.reveal"].firstMatch
        let secretText = window.staticTexts["entry.value.password"].firstMatch

        func stringValue(_ value: Any?) -> String? {
            (value as? NSAttributedString)?.string ?? (value as? String)
        }

        func snapshotNodes(_ root: XCUIElementSnapshot) -> [XCUIElementSnapshot] {
            var pending = [root]
            var nodes: [XCUIElementSnapshot] = []
            while let node = pending.popLast() {
                nodes.append(node)
                pending.append(contentsOf: node.children)
            }
            return nodes
        }

        func snapshotText(_ node: XCUIElementSnapshot) -> [String] {
            [node.label, node.title, stringValue(node.value) ?? ""]
        }

        func showsSecretText(_ text: String) -> Bool {
            secretText.exists && [secretText.label, secretText.title, stringValue(secretText.value)].contains(text)
        }

        func assertSecretsConcealed(_ anchor: String, line: UInt = #line) throws {
            let root = try XCTUnwrap(try? app.snapshot(), "Accessibility snapshot unavailable", line: line)
            let nodes = snapshotNodes(root)
            XCTAssertTrue(nodes.contains { $0.identifier == anchor },
                          "Expected control missing from accessibility snapshot", line: line)
            let exposed = nodes.contains { node in
                let text = snapshotText(node) + [node.identifier, node.placeholderValue ?? ""]
                return text.contains { attribute in secrets.contains { attribute.contains($0) } }
            }
            XCTAssertFalse(exposed, "Credential secret exposed in accessibility snapshot", line: line)
        }

        func waitForKind(_ kind: String, line: UInt = #line) {
            session.wait("Expected the selected credential type \(kind)", line: line) {
                picker.exists && [stringValue(picker.value), picker.title, picker.label].contains(kind)
            }
        }

        func metadataField(_ label: String, line: UInt = #line) -> XCUIElement {
            let field = editor.textFields["entry.developer." + label.lowercased()].firstMatch
            let form = editor.scrollViews.firstMatch
            session.wait("Expected the credential editor form", line: line) { form.exists || field.isHittable }
            // Metadata follows the common fields. Visit it in form order.
            for _ in 0..<8 {
                if field.isHittable || !form.exists { break }
                form.scroll(byDeltaX: 0, deltaY: -120)
            }
            session.wait("Expected the credential editor's \(label) field", line: line) { field.isHittable }
            return field
        }

        func save(line: UInt = #line) {
            session.visible("entry.save", line: line).click()
            session.wait("Credential save did not finish", line: line) {
                !app.sheets.firstMatch.exists && !editor.exists && !window.staticTexts["Working…"].firstMatch.exists
            }
        }

        func checkMaskedDetail(_ fixture: Credential, line: UInt = #line) throws {
            session.wait("Expected masked \(fixture.kind) credential detail", line: line) {
                edit.isHittable && reveal.isHittable && showsSecretText("Hidden")
                    && window.staticTexts[fixture.secretLabel].firstMatch.exists
            }
            try assertSecretsConcealed("entry.reveal", line: line)
        }

        func checkReopenedDetail(_ fixture: Credential, line: UInt = #line) throws {
            try checkMaskedDetail(fixture, line: line)
            for (label, value) in fixture.metadata {
                let field = window.staticTexts["entry.developer." + label.lowercased()].firstMatch
                session.wait("Saved \(fixture.kind) \(label) was missing from the detail", line: line) {
                    field.exists && [field.label, field.title, stringValue(field.value)].contains(value)
                }
            }
            reveal.click()
            session.wait("Revealed \(fixture.kind) credential did not match", line: line) {
                showsSecretText(fixture.secret)
            }
            reveal.click()
            try checkMaskedDetail(fixture, line: line)
        }

        func openFromQuickSearch(_ fixture: Credential, line: UInt = #line) throws {
            app.typeKey("k", modifierFlags: .command)
            let search = session.visible("quick.search", line: line)
            session.type(fixture.title, into: search)
            let results = app.descendants(matching: .any).matching(identifier: "quick.result")
            session.wait("Expected one exact \(fixture.kind) result in Quick Search", line: line) {
                guard results.count == 1, let root = try? results.firstMatch.snapshot() else { return false }
                return snapshotNodes(root).flatMap(snapshotText).contains { text in
                    // EntryLine can combine its title and kind into a single AX label.
                    text.split { $0 == "," || $0.isNewline }.contains {
                        $0.trimmingCharacters(in: .whitespaces) == fixture.title
                    }
                }
            }
            try assertSecretsConcealed("quick.result", line: line)
            app.typeKey(.return, modifierFlags: [])
            session.wait("Quick Search did not close", line: line) { !search.exists && !app.sheets.firstMatch.exists }
        }

        session.launch()
        for fixture in fixtures {
            app.typeKey("n", modifierFlags: .command)
            session.wait("Expected the new credential title field") { title.isHittable }
            session.type(fixture.title, into: title)
            session.wait("Expected the Type picker") { picker.isHittable }
            picker.click()
            let option = app.menuItems[fixture.kind].firstMatch
            session.wait("Expected \(fixture.kind) in the Type menu") { option.exists }
            option.click()
            waitForKind(fixture.kind)
            session.wait("Expected the secure credential field") { password.isHittable }
            session.type(fixture.secret, into: password)
            for (label, value) in fixture.metadata {
                session.type(value, into: metadataField(label))
            }
            save()
            try checkMaskedDetail(fixture)
        }

        // Edit the last saved entry, then verify the replacement after a fresh launch.
        edit.click()
        waitForKind(token.kind)
        XCTAssertTrue(stringValue(title.value) == token.title, "Unexpected credential in the editor")
        let oldScope = metadataField("Scope")
        XCTAssertTrue(stringValue(oldScope.value) == token.scope, "Original Token scope did not match")
        token.scope = "beacon-events-read-write"
        session.type(token.scope, into: oldScope, replacing: true)
        save()
        try checkMaskedDetail(token)

        session.reopen()
        try assertSecretsConcealed("vault.search")
        for fixture in [api, token, database] {
            try openFromQuickSearch(fixture)
            try checkReopenedDetail(fixture)

            // Check the field association in the editor as well as the read-only detail values.
            edit.click()
            waitForKind(fixture.kind)
            session.wait("Reopened \(fixture.kind) title did not match") {
                title.exists && stringValue(title.value) == fixture.title
            }
            session.wait("Expected a secure field in the reopened credential editor") { password.exists }
            try assertSecretsConcealed("entry.password")
            for (label, value) in fixture.metadata {
                let field = metadataField(label)
                XCTAssertTrue(stringValue(field.value) == value, "Reopened \(fixture.kind) \(label) did not match")
            }
            app.typeKey(.escape, modifierFlags: [])
            session.wait("Credential editor did not close") { !editor.exists && !app.sheets.firstMatch.exists }
        }
    }
}
