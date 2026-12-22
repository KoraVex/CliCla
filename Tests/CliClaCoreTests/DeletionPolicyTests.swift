import XCTest
@testable import CliClaCore

/// Every case here was a real refusal or a wrong target in 1.16.1.
final class DeletionPolicyTests: XCTestCase {
    private var home = ""
    private let fm = FileManager.default
    private var executor: ActionExecutor!

    override func setUpWithError() throws {
        let raw = fm.temporaryDirectory.appendingPathComponent("clicla-policy-" + UUID().uuidString).path
        try fm.createDirectory(atPath: raw, withIntermediateDirectories: true)
        let real = try XCTUnwrap(realpath(raw, nil))
        defer { free(real) }
        home = String(cString: real)
        executor = ActionExecutor(safetyGuard: SafetyGuard(homeDirectory: home),
                                  auditLogger: AuditLogger(logFilePath: home + "/audit"),
                                  ignoreStore: IgnoreListStore(filePath: home + "/ignore.json"))
    }

    override func tearDownWithError() throws { try fm.removeItem(atPath: home) }

    @discardableResult
    private func write(_ relative: String, bytes: Int = 4096) throws -> String {
        let path = home + "/" + relative
        try fm.createDirectory(atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        try Data(count: bytes).write(to: URL(fileURLWithPath: path))
        return path
    }

    private func run(_ finding: Finding) async -> CleanupItemResult? {
        await executor.execute(findings: [finding], dryRun: true) { .init(openPaths: [("/other", "test")]) }.first
    }

    private func pick(_ relative: String) async -> Bool {
        let path = home + "/" + relative
        let finding = Finding.manualTrash(path: path, name: "", category: "", bytes: 1, explanation: "",
                                          identity: FileIdentity(path: path))
        return await run(finding)?.succeeded == true
    }

    // MARK: Ollama

    func testOllamaNameKeepsAuthorAndRegistry() {
        let name = LocalAIModelsScanner.ollamaName
        XCTAssertEqual(name("registry.ollama.ai/library/llama3/latest"), "llama3:latest")
        XCTAssertEqual(name("registry.ollama.ai/someone/llama3/latest"), "someone/llama3:latest")
        XCTAssertEqual(name("hf.co/bartowski/Llama-GGUF/Q4"), "hf.co/bartowski/Llama-GGUF:Q4")
        XCTAssertNil(name("llama3/latest"))
        XCTAssertNil(name("registry.ollama.ai/library/llama3/.DS_Store"))
    }

    // MARK: Launch agents

    func testOnlyACertainlyMissingProgramIsBroken() {
        XCTAssertFalse(LaunchAgentsManager.isMissing("node"))
        XCTAssertFalse(LaunchAgentsManager.isMissing("/bin/sh"))
        XCTAssertFalse(LaunchAgentsManager.isMissing("/Volumes/clicla-absent-disk/tool"))
        XCTAssertTrue(LaunchAgentsManager.isMissing(home + "/gone/tool"))
    }

    func testUnloadingAnAgentThatIsNotLoadedSucceeds() {
        XCTAssertTrue(LaunchAgentsManager.unload("com.clicla.test." + UUID().uuidString).ok)
    }

    // MARK: Stop list

    func testCloudAndContainerRootsAreProtectedButTheirFilesAreNot() throws {
        let guardrail = SafetyGuard(homeDirectory: home)
        let file = try write("Library/Mobile Documents/com~apple~CloudDocs/folder/movie.mov")
        try write("Library/CloudStorage/Dropbox/a")
        try write("Library/Containers/com.app/Data/a")
        try write("Library/Group Containers/group/a")
        try write(".config/tool/a")
        try write("Pictures/Фототека.photoslibrary/originals/a")
        for path in ["Library/Mobile Documents", "Library/Mobile Documents/com~apple~CloudDocs", "Library/CloudStorage",
                     "Library/CloudStorage/Dropbox", "Library/Containers", "Library/Group Containers", ".config",
                     "Pictures/Фототека.photoslibrary", "Pictures/Фототека.photoslibrary/originals"] {
            XCTAssertFalse(guardrail.isPathSafeToMutate(home + "/" + path).safe, path)
        }
        XCTAssertTrue(guardrail.isPathSafeToMutate(file).safe)
        XCTAssertTrue(guardrail.isPathSafeToMutate((file as NSString).deletingLastPathComponent).safe)
    }

    // MARK: Picked by hand

    func testFilesPickedByHandCanGoToTrash() async throws {
        try write("Documents/talk.key", bytes: 300_000)
        try write("Documents/base.db")
        try write("Documents/dump.sql")
        try write("Documents/disk.vmdk")
        try write("Documents/project/backup/data.sqlite")
        for path in ["talk.key", "base.db", "dump.sql", "disk.vmdk", "project"] {
            let allowed = await pick("Documents/" + path)
            XCTAssertTrue(allowed, path)
        }
    }

    func testKeysAndAppDataStayEvenWhenPickedByHand() async throws {
        try write("Documents/server.key", bytes: 1700)
        try write("Documents/work/.env")
        try write("Documents/vault/passwords.kdbx")
        try write("Documents/repo/.git/HEAD")
        try write("Library/Application Support/App/state.sqlite")
        for path in ["Documents/server.key", "Documents/work", "Documents/vault", "Documents/repo",
                     "Library/Application Support/App"] {
            let allowed = await pick(path)
            XCTAssertFalse(allowed, path)
        }
    }

    func testAPickedFileIsNeverErasedDirectly() async throws {
        let path = try write("Documents/a.mov")
        let result = await run(Finding(path: path, displayName: "", category: "", estimatedBytes: 1, risk: .review,
                                       source: .userChoice, explanation: "", consequence: "", action: .directUnlink))
        XCTAssertEqual(result?.succeeded, false)
    }

    func testVirtualMachinesCanBeRemoved() async throws {
        try write("Library/Containers/com.utmapp.UTM/Data/Documents/Linux.utm/Data/disk.qcow2", bytes: 60_000_000)
        try write("Parallels/Windows.pvm/disk.hdd", bytes: 60_000_000)
        try write("Virtual Machines.localized/Old.vmwarevm/disk.vmdk", bytes: 60_000_000)
        let scanner = VMImagesScanner()
        let machines = scanner.scan(homeDirectory: home)
        XCTAssertEqual(machines.count, 3)
        for machine in machines {
            let result = await run(scanner.buildRemovalFinding(for: machine))
            XCTAssertEqual(result?.succeeded, true, "\(machine.name): \(result?.message ?? "")")
        }
    }

    // MARK: Build folders

    func testBuildFoldersWithTheirOwnDatabasesCanGo() async throws {
        try write("code/swift/Package.swift")
        try write("code/swift/.build/build.db")
        try write("code/web/package.json")
        try write("code/web/node_modules/tls/test.pem")
        try write("code/plain/node_modules/tls/test.pem")
        try write("code/deps/Package.swift")
        try write("code/deps/.build/checkouts/lib/.git/HEAD")
        func allowed(_ relative: String) async -> Bool {
            let path = home + "/" + relative
            return await run(Finding(path: path, displayName: "", category: ProjectArtifactsScanner.category, estimatedBytes: 1,
                risk: .review, source: .deterministicRule, explanation: "", consequence: "", action: .moveToTrash))?.succeeded == true
        }
        let swift = await allowed("code/swift/.build"), web = await allowed("code/web/node_modules")
        let unmarked = await allowed("code/plain/node_modules"), checkout = await allowed("code/deps/.build")
        XCTAssertTrue(swift)
        XCTAssertTrue(web)
        XCTAssertFalse(unmarked, "No package.json next to it")
        XCTAssertFalse(checkout, "A Git checkout inside")
    }

    private func derivedData() -> [Finding] {
        RulesEngine(rules: DefaultRules.builtInRules.filter { $0.id == "cache.xcode_derived" }).evaluate(
            scannedNodes: [], scanner: DiskScanner(), enricher: ContextEnricher(), openFiles: .init(openPaths: [("/x", "x")]),
            appsGraph: InstalledAppsGraph(), home: home).findings
    }

    func testDerivedDataIsOfferedDespiteItsBuildDatabase() async throws {
        let root = ContentPolicy.derivedData
        try write(root + "/App-x/Build/Intermediates.noindex/build.db", bytes: 3_000_000)
        try write(root + "/App-x/Index.noindex/data.mdb", bytes: 3_000_000)
        var found = derivedData()
        XCTAssertEqual(found.map(\.path), [home + "/" + root])
        XCTAssertEqual(found.first?.risk, .safe)
        let result = await run(try XCTUnwrap(found.first))
        XCTAssertEqual(result?.succeeded, true, result?.message ?? "")

        // Packages are Git checkouts: only what is built next to them is offered.
        try write(root + "/App-x/SourcePackages/checkouts/lib/.git/HEAD", bytes: 3_000_000)
        found = derivedData()
        XCTAssertEqual(Set(found.map(\.path)), Set(["Build", "Index.noindex"].map { "\(home)/\(root)/App-x/\($0)" }))
        XCTAssertTrue(found.allSatisfy { $0.risk == .safe })
        for item in found {
            let part = await run(item)
            XCTAssertEqual(part?.succeeded, true, part?.message ?? "")
        }

        try write(root + "/App-x/Build/secret.pem")
        XCTAssertEqual(derivedData().first { $0.path.hasSuffix("/Build") }?.risk, .personal)
    }
}
