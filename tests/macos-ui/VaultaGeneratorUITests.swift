import XCTest

final class VaultaGeneratorUITests: XCTestCase {
    @MainActor
    func testGeneratorOptionsAndApply() throws {
        continueAfterFailure = false
        let session = try WorkspaceTestSession(test: self)
        let app = session.app
        session.launch()

        func labelled(_ name: String) -> NSPredicate {
            NSPredicate(format: "identifier == %@ OR label == %@ OR title == %@ OR placeholderValue == %@",
                        name, name, name, name)
        }

        app.typeKey("n", modifierFlags: .command)
        session.type("Generator Fixture", into: session.visible("entry.title"))
        let editor = app.sheets.containing(.button, identifier: "entry.save").firstMatch
        let editorForm = editor.scrollViews.firstMatch
        let openButton = editor.buttons.matching(identifier: "entry.generator.open").firstMatch
        let generatorSheets = app.sheets.containing(labelled("Regenerate"))
        let regenerate = app.buttons.matching(labelled("Regenerate")).firstMatch

        func scrollEditor(to control: XCUIElement, delta: CGFloat) {
            for _ in 0..<7 {
                if control.isHittable || !editorForm.exists { break }
                editorForm.scroll(byDeltaX: 0, deltaY: delta)
            }
            session.wait("Expected an accessible editor control") { control.isHittable }
        }

        func openGenerator() throws -> XCUIElement {
            scrollEditor(to: openButton, delta: -120)
            openButton.click()
            session.wait("Expected the credential generator sheet") { generatorSheets.firstMatch.exists }
            // The parent editor can also match when AX nests the generator sheet beneath it.
            return try XCTUnwrap(generatorSheets.allElementsBoundByIndex.last, "Missing generator sheet")
        }

        var generator = try openGenerator()
        let entropyPrefix = "Estimated entropy · "
        let entropySuffix = " bits"

        func generatorText(_ identifier: String) -> XCUIElement {
            generator.staticTexts.matching(identifier: identifier).firstMatch
        }

        func applyButton(_ title: String) -> XCUIElement {
            generator.buttons.matching(identifier: "generator.apply").matching(labelled(title)).firstMatch
        }

        func axText(_ element: XCUIElement) -> String {
            let value = element.value
            let text = (value as? NSAttributedString)?.string ?? (value as? String)
            if let text, !text.isEmpty { return text }
            let label = element.label
            return label.isEmpty ? element.title : label
        }

        func preview(_ context: String, apply title: String = "Use password",
                     bitsMatch: (Int) -> Bool) -> (value: String, bits: Int) {
            let apply = applyButton(title)
            let estimate = generatorText("generator.entropy")
            let output = generatorText("generator.preview")
            var result = (value: "", bits: 0)
            session.wait("Expected a generated preview and entropy for \(context)") {
                guard estimate.exists, apply.exists, apply.isEnabled, output.exists else { return false }
                let caption = axText(estimate)
                guard caption.hasPrefix(entropyPrefix), caption.hasSuffix(entropySuffix),
                      let bits = Int(caption.dropFirst(entropyPrefix.count).dropLast(entropySuffix.count)),
                      bitsMatch(bits) else { return false }
                let value = axText(output)
                guard !value.isEmpty else { return false }
                result = (value, bits)
                return true
            }
            return result
        }

        func selectKind(_ name: String) {
            let picker = generator.descendants(matching: .any).matching(identifier: "generator.kind").firstMatch
            let segment = picker.descendants(matching: .any).matching(labelled(name)).firstMatch
            session.wait("Expected the \(name) generator segment") { segment.isHittable }
            segment.click()
        }

        func step(increment: Bool) {
            let arrowType: XCUIElement.ElementType = increment ? .incrementArrow : .decrementArrow
            let arrow = generator.descendants(matching: arrowType).firstMatch
            if arrow.exists && arrow.isHittable {
                arrow.click()
                return
            }
            // Some AX snapshots expose the native stepper without separate arrow children.
            let stepper = generator.steppers.firstMatch
            session.wait("Expected a generator stepper") { stepper.isHittable }
            stepper.coordinate(withNormalizedOffset: .init(dx: 0.8, dy: increment ? 0.25 : 0.75)).click()
        }

        func toggle(_ name: String) {
            let checkbox = generator.checkBoxes.matching(labelled(name)).firstMatch
            let control = checkbox.exists ? checkbox : generator.switches.matching(labelled(name)).firstMatch
            session.wait("Expected the \(name) generator toggle") { control.isHittable }
            control.click()
        }

        func setText(_ value: String, in name: String) {
            let field = generator.textFields.matching(labelled(name)).firstMatch
            session.wait("Expected the \(name) generator field") { field.isHittable }
            session.type(value, into: field, replacing: true)
        }

        func selectCase(_ name: String) {
            let popup = generator.popUpButtons.firstMatch
            let menu = generator.menuButtons.firstMatch
            let button = generator.buttons.matching(labelled("Letter case")).firstMatch
            session.wait("Expected the Letter case picker") { popup.isHittable || menu.isHittable || button.isHittable }
            if popup.isHittable { popup.click() }
            else if menu.isHittable { menu.click() }
            else { button.click() }
            let item = app.menuItems.matching(labelled(name)).firstMatch
            session.wait("Expected the \(name) letter-case choice") { item.exists }
            item.click()
        }

        let lower: ClosedRange<UInt8> = 97...122
        let upper: ClosedRange<UInt8> = 65...90
        let digits: ClosedRange<UInt8> = 48...57
        let symbols = Set("!\"#$%&'()*+,-./:;<=>?@[\\]^_`{|}~".utf8)

        // E01 and E05: length and required groups, then an impossible exclusion and recovery.
        let initial = preview("default password") { $0 > 0 }
        XCTAssertTrue(initial.value.utf8.count == 20, "Default password length was incorrect")
        XCTAssertTrue(initial.value.utf8.contains(where: lower.contains)
                      && initial.value.utf8.contains(where: upper.contains)
                      && initial.value.utf8.contains(where: digits.contains)
                      && initial.value.utf8.contains(where: symbols.contains), "A required password group was missing")
        XCTAssertTrue(initial.value.utf8.allSatisfy {
            lower.contains($0) || upper.contains($0) || digits.contains($0) || symbols.contains($0)
        }, "Password contained characters outside its enabled groups")

        step(increment: true)
        let longer = preview("longer password") { $0 > initial.bits }
        XCTAssertTrue(longer.value.utf8.count == 21, "Password length did not follow the stepper")
        let exclusions = "0123456789abcdefghijklmnopqrstuvwxyABCDEFGHIJKLMNOPQRSTUVWXY"
        let exclusionField = generator.textFields.matching(identifier: "generator.exclude").firstMatch
        session.wait("Expected the Excluded characters field") { exclusionField.isHittable }
        session.type(exclusions, into: exclusionField, replacing: true)
        session.wait("The Excluded characters field must contain the complete exclusion string") {
            exclusionField.exists && exclusionField.value as? String == exclusions
        }

        let error = generatorText("generator.error")
        let errorMessage = "Cannot generate with these settings. Check the length, groups and exclusions."
        let usePassword = applyButton("Use password")
        let output = generatorText("generator.preview")
        let estimate = generatorText("generator.entropy")
        session.wait("Expected the generator error for impossible exclusions") {
            error.exists && axText(error) == errorMessage
        }
        session.wait("Use password must be disabled while the generator shows an error") {
            error.exists && usePassword.exists && !usePassword.isEnabled
        }
        session.wait("The generated preview must be absent while the generator shows an error") {
            error.exists && !output.exists
        }
        session.wait("The entropy caption must be absent while the generator shows an error") {
            error.exists && !estimate.exists
        }

        toggle("0–9")
        func checkRestrictedPassword(_ value: String) {
            let permittedLetters = Set("zZ".utf8)
            XCTAssertTrue(value.utf8.count == 21 && permittedLetters.isSubset(of: value.utf8)
                          && value.utf8.contains(where: symbols.contains)
                          && value.utf8.allSatisfy { permittedLetters.contains($0) || symbols.contains($0) },
                          "Password did not honor its exclusions and remaining required groups")
        }
        let restricted = preview("password with exclusions") { $0 > 0 && $0 < longer.bits }
        checkRestrictedPassword(restricted.value)
        XCTAssertFalse(error.exists, "Valid password settings still show an error")

        // E04: username digits start independently of the password digits toggle.
        selectKind("Username")
        let defaultUsername = preview("default username", apply: "Use username") { $0 == Int(12 * log2(36.0)) }
        XCTAssertTrue(defaultUsername.value.utf8.count == 12 && defaultUsername.value.utf8.allSatisfy {
            lower.contains($0) || digits.contains($0)
        }, "Default username did not use its own length and character options")
        let prefix = "qa-"
        let suffix = "-ci"
        setText(prefix, in: "Prefix")
        setText(suffix, in: "Suffix")
        selectCase("Upper")
        toggle("Include digits")
        step(increment: true)

        func checkUsername() -> String {
            let username = preview("uppercase username", apply: "Use username") { $0 == Int(13 * log2(26.0)) }.value
            let body = username.dropFirst(prefix.count).dropLast(suffix.count)
            XCTAssertTrue(username.hasPrefix(prefix) && username.hasSuffix(suffix)
                          && body.utf8.count == 13 && body.utf8.allSatisfy(upper.contains),
                          "Username did not honor its affixes, length, case, and digits settings")
            return username
        }
        _ = checkUsername()

        func checkPIN(length: Int) {
            let pin = preview("PIN") { $0 == Int(Double(length) * log2(10.0)) }.value
            XCTAssertTrue(pin.utf8.count == length && pin.utf8.allSatisfy(digits.contains),
                          "PIN did not match the selected digit count")
        }
        selectKind("PIN")
        checkPIN(length: 6)
        step(increment: true)
        checkPIN(length: 7)

        selectKind("Passphrase")
        let defaultPhrase = preview("default passphrase") { $0 == Int(6 * log2(7_772.0)) }.value
        let defaultWords = defaultPhrase.components(separatedBy: "-")
        XCTAssertTrue(defaultWords.count == 6 && defaultWords.allSatisfy {
            !$0.isEmpty && $0.utf8.allSatisfy(lower.contains)
        }, "Passphrase did not retain its own word count, separator, and letter case")

        selectKind("Password")
        checkRestrictedPassword(preview("restored password settings") { $0 == restricted.bits }.value)
        selectKind("PIN")
        checkPIN(length: 7)
        selectKind("Username")
        let username = checkUsername()
        applyButton("Use username").click()
        session.wait("Expected the generator to close after applying the username") { !regenerate.exists }
        let usernameField = session.element("entry.username")
        scrollEditor(to: usernameField, delta: 120)
        session.wait("Editor username did not match the generated preview") {
            usernameField.exists && axText(usernameField) == username
        }

        // E02: apply a configured passphrase and compare through the detail's Reveal control.
        generator = try openGenerator()
        selectKind("Passphrase")
        let separator = "::"
        setText(separator, in: "Separator")
        selectCase("Title")
        step(increment: false)
        let phrase = preview("configured passphrase") { $0 == Int(5 * log2(7_772.0)) }.value
        let words = phrase.components(separatedBy: separator)
        XCTAssertTrue(words.count == 5 && words.allSatisfy { word in
            guard let first = word.utf8.first else { return false }
            return upper.contains(first) && word.utf8.dropFirst().allSatisfy(lower.contains)
        }, "Passphrase did not honor the word count, separator, and title case")
        applyButton("Use password").click()
        session.wait("Expected the generator to close after applying the passphrase") { !regenerate.exists }
        session.visible("entry.save").click()
        let reveal = session.visible("entry.reveal")
        session.wait("Expected the saved passphrase to be concealed") {
            !session.element("entry.save").exists && reveal.isHittable
                && app.staticTexts.matching(labelled("Hidden")).firstMatch.exists
        }
        reveal.click()
        session.wait("Saved password did not match the generated passphrase") {
            // Keep the generated value out of XCUI query descriptions and failure messages.
            guard let snapshot = try? app.windows.firstMatch.snapshot() else { return false }
            var pending = snapshot.children
            while let node = pending.popLast() {
                let value = (node.value as? NSAttributedString)?.string ?? (node.value as? String)
                if node.elementType == .staticText,
                   [node.label, node.title, value ?? ""].contains(phrase) { return true }
                pending.append(contentsOf: node.children)
            }
            return false
        }
        reveal.click()
    }
}
