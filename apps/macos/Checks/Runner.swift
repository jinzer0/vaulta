@main struct Runner {
    static func main() async throws {
        try await verifyDesktop()
        print("Desktop model checks passed")
    }
}
