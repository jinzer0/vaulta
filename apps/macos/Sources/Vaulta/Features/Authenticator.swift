import SwiftUI
import CoreImage
import Vision

enum AuthQR {
    static func encode(_ value: String) -> CGImage? {
        guard let filter = CIFilter(name: "CIQRCodeGenerator") else { return nil }
        filter.setValue(Data(value.utf8), forKey: "inputMessage")
        filter.setValue("M", forKey: "inputCorrectionLevel")
        guard let output = filter.outputImage else { return nil }
        return CIContext().createCGImage(output, from: output.extent)
    }

    static func decode(_ image: CGImage) throws -> String {
        let request = VNDetectBarcodesRequest()
        request.symbologies = [.qr]
        try VNImageRequestHandler(cgImage: image).perform([request])
        guard request.results?.count == 1, let content = request.results?.first?.payloadStringValue else {
            throw Failure.invalid
        }
        return content
    }

    static func read(_ data: Data) throws -> String {
        guard let image = LocalFile.image(data) else { throw Failure.invalid }
        return try decode(image)
    }

    static func label(_ uri: String) -> String {
        // A bare Base32 seed is also accepted by the core. Its path is the secret.
        guard uri.hasPrefix("otpauth://") || uri.hasPrefix("motp://"),
              let path = URLComponents(string: uri)?.path, path.hasPrefix("/") else { return "" }
        return String(path.dropFirst())
    }
}

extension VaultModel {
    func currentOTP(
        id: String, copyCode: Bool = false, now: () -> Int = { Int(Date().timeIntervalSince1970) }
    ) async -> (code: String, remaining: Int)? {
        let selection = selectionToken
        // Anchor the response to the requested second. One retry covers a rotation
        // while waiting for the vault queue without looping on a stalled request.
        for _ in 0..<2 {
            let start = now()
            guard detail?.id == id, !Task.isCancelled, start >= 0,
                  let reply = try? await request("otp", ["id": id, "unix": start]),
                  !Task.isCancelled, selectionToken == selection, detail?.id == id,
                  let code = reply["code"] as? String, !code.isEmpty,
                  let remaining = reply["remaining"] as? Int else { return nil }
            let elapsed = now() - start
            guard elapsed >= 0, elapsed < remaining else { continue }
            if copyCode { copy(code) }
            return (code, remaining - elapsed)
        }
        return nil
    }
}

struct Authenticator: View {
    @Binding var entry: Entry
    let editing: Bool
    @ObservedObject var model: VaultModel
    @FeatureState private var enrolling = false
    @FeatureState private var qr = false
    @FeatureState private var code = ""
    @FeatureState private var remaining = 0

    var body: some View {
        if editing || !entry.otp.isEmpty {
            Section("One-time password") {
                if editing {
                    HStack {
                        Button(entry.otp.isEmpty ? "Set up code…" : "Replace code…") { enrolling = true }
                            .accessibilityIdentifier("entry.otp.setup")
                        if !entry.otp.isEmpty {
                            Button("Remove", role: .destructive) { entry.otp = "" }
                        }
                    }.sheet(isPresented: $enrolling) { Enrollment(entry: $entry, model: model) }
                } else {
                    HStack(spacing: 12) {
                        Text(code.isEmpty ? "Unavailable" : code).font(.title2.monospaced()).privacySensitive()
                            .accessibilityIdentifier("entry.otp.code")
                        Text("\(remaining)s").monospacedDigit().foregroundStyle(remaining <= 5 ? Color.orange : .secondary)
                            .accessibilityIdentifier("entry.otp.remaining")
                        Spacer()
                        Button("Copy code", systemImage: "doc.on.doc") {
                            let id = entry.id
                            Task { _ = await model.currentOTP(id: id, copyCode: true) }
                        }.labelsHidden().disabled(code.isEmpty).accessibilityIdentifier("entry.otp.copy")
                        Button("Show QR", systemImage: "qrcode") { qr = true }.labelsHidden()
                    }.task(id: entry.id) {
                        while !Task.isCancelled {
                            let result = await model.currentOTP(id: entry.id)
                            guard !Task.isCancelled else { return }
                            code = result?.code ?? ""
                            remaining = result?.remaining ?? 0
                            let delay = 1.015 - Date().timeIntervalSince1970.truncatingRemainder(dividingBy: 1)
                            try? await Task.sleep(for: .seconds(delay))
                        }
                    }.sheet(isPresented: $qr) {
                        VStack(spacing: 16) {
                            Text("Anyone scanning this QR can generate your codes.").font(.headline)
                            if let image = AuthQR.encode(entry.otp) {
                                Image(decorative: image, scale: 1).interpolation(.none).resizable()
                                    .frame(width: 310, height: 310).padding(25).background(.white)
                            } else { Text("This key cannot be encoded.") }
                            Button("Done") { qr = false }.keyboardShortcut(.cancelAction)
                        }.privacySensitive().padding(24)
                    }
                }
            }
        }
    }
}

private struct Enrollment: View {
    @Binding var entry: Entry
    @ObservedObject var model: VaultModel
    @Environment(\.dismiss) private var dismiss
    @FeatureState private var setup = OTPSetup()
    @FeatureState private var uri = ""
    @FeatureState private var manual = false
    @FeatureState private var candidates: [String] = []
    @FeatureState private var error = ""
    @FeatureState private var validation: Task<Void, Never>?

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Set up one-time password").font(.title2.bold())
            Picker("Input", selection: $manual) {
                Text("URI or QR").tag(false)
                Text("Manual").tag(true).accessibilityIdentifier("otp.enrollment.manual")
            }.pickerStyle(.segmented).labelsHidden()
            if manual {
                Picker("Format", selection: $setup.mode) {
                    Text("TOTP").tag("totp")
                    Text("Steam").tag("steam")
                    Text("mOTP").tag("motp")
                }
                SecureField(setup.mode == "motp" ? "16 hex characters" : "Base32 secret", text: $setup.secret)
                    .accessibilityIdentifier("otp.enrollment.secret")
                if setup.mode == "motp" { SecureField("4-digit PIN", text: $setup.pin) }
                if setup.mode == "totp" {
                    Picker("Algorithm", selection: $setup.algorithm) {
                        ForEach(["SHA1","SHA256","SHA512"], id: \.self) { Text($0).tag($0) }
                    }.accessibilityIdentifier("otp.enrollment.algorithm")
                    Stepper("Digits   \(setup.digits)", value: $setup.digits, in: 6...8)
                        .accessibilityIdentifier("otp.enrollment.digits")
                    Stepper("Period   \(setup.period) seconds", value: $setup.period, in: 1...3600)
                        .accessibilityIdentifier("otp.enrollment.period")
                }
            } else {
                SecureField("otpauth:// or Google Authenticator migration URI", text: $uri)
                    .onChange(of: uri) { validation?.cancel(); candidates = [] }
                Button("Read QR from PNG or JPEG…") {
                    validation?.cancel()
                    let draft = model.draftToken
                    guard let file = LocalFile.choose(), model.isEditing(draft) else { return }
                    candidates = []
                    guard let value = try? AuthQR.read(LocalFile.read(file)) else {
                        uri = ""
                        error = "Choose a local PNG or JPEG containing one readable QR code."
                        return
                    }
                    uri = value
                    error = ""
                }
                if !candidates.isEmpty {
                    Text("Choose the account to link to this entry.")
                    ScrollView {
                        ForEach(Array(candidates.enumerated()), id: \.offset) { index, value in
                            Button("\(index + 1) · \(AuthQR.label(value))") { validate(value) }
                        }
                    }.frame(maxHeight: 180)
                }
            }
            if !error.isEmpty { Text(error).foregroundStyle(.red).accessibilityIdentifier("otp.enrollment.error") }
            HStack {
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Spacer()
                Button("Continue") {
                    validate(manual ? setup.uri(label: entry.title) : uri)
                }.buttonStyle(.borderedProminent).accessibilityIdentifier("otp.enrollment.continue")
            }
        }.frame(width: 385).padding(24)
            .onChange(of: manual) { validation?.cancel(); error = "" }
            .onChange(of: setup.uri(label: entry.title)) { validation?.cancel() }
            .onDisappear { validation?.cancel() }
    }

    private func validate(_ value: String) {
        let draft = model.draftToken
        validation?.cancel()
        validation = Task {
            do {
                if value.hasPrefix("otpauth-migration://") {
                    let reply = try await model.requestForDraft("migration", ["uri":value], token: draft)
                    guard let list = reply["uris"] as? [String], !list.isEmpty else { throw Failure.invalid }
                    guard !Task.isCancelled else { return }
                    candidates = list
                    error = ""
                } else {
                    _ = try await model.requestForDraft("validateOtp", ["uri":value], token: draft)
                    guard !Task.isCancelled else { return }
                    entry.otp = value
                    if entry.title.isEmpty { entry.title = AuthQR.label(value) }
                    dismiss()
                }
            } catch {
                guard !Task.isCancelled, model.isEditing(draft) else { return }
                self.error = "Invalid secret, settings or migration data. Check the format and try again."
            }
        }
    }
}
