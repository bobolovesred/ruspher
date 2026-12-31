import XCTest
@testable import Ruspher

final class ModelFixTests: XCTestCase {
    private func makeTempDirectory(_ testCase: XCTestCase) throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("ruspher-modelfix-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        testCase.addTeardownBlock {
            try? FileManager.default.removeItem(at: dir)
        }
        return dir
    }

    private func makeValidGGUF(size: Int = 4_096) -> Data {
        Data("GGUF".utf8) + Data(repeating: 0x42, count: max(0, size - 4))
    }

    // MARK: - Path traversal

    func testAddCustomModelSanitizesEncodedPathTraversal() throws {
        let dir = try makeTempDirectory(self)
        let (defaults, _) = makeTestDefaults(self)
        let manager = ModelManager(defaults: defaults, modelsDirectory: dir)

        let preset = try manager.addCustomModel(
            name: "Evil",
            urlString: "https://example.com/..%2F..%2F..%2F..%2Fevil.gguf"
        )

        XCTAssertFalse(preset.fileName.contains("/"))
        XCTAssertFalse(preset.fileName.contains("\\"))
        XCTAssertFalse(preset.fileName.contains(".."))
        XCTAssertEqual(preset.fileName, "evil.gguf")
        let resolved = manager.url(for: preset)
        XCTAssertTrue(ModelManager.isPathInside(resolved, root: dir))
        XCTAssertEqual(
            resolved.standardizedFileURL.path,
            dir.appendingPathComponent("evil.gguf").standardizedFileURL.path
        )

        XCTAssertEqual(
            ModelManager.sanitizedFileName(from: "../../../../evil.gguf", fallback: "fallback.gguf"),
            "evil.gguf"
        )
        XCTAssertEqual(ModelManager.sanitizedFileName(from: "..", fallback: "fallback.gguf"), "fallback.gguf")
        XCTAssertEqual(ModelManager.sanitizedFileName(from: ".", fallback: "fallback.gguf"), "fallback.gguf")
        XCTAssertEqual(ModelManager.sanitizedFileName(from: "", fallback: "fallback.gguf"), "fallback.gguf")
        XCTAssertEqual(ModelManager.sanitizedFileName(from: "a\\b.gguf", fallback: "fallback.gguf"), "b.gguf")
        XCTAssertFalse(ModelManager.isSafeFileName("../evil.gguf"))
        XCTAssertFalse(ModelManager.isSafeFileName("dir/evil.gguf"))
    }

    func testModelOperationsNeverEscapeModelsDirectory() throws {
        let base = try makeTempDirectory(self)
        let models = base.appendingPathComponent("models", isDirectory: true)
        try FileManager.default.createDirectory(at: models, withIntermediateDirectories: true)
        let outside = base.appendingPathComponent("outside.gguf")
        let sentinel = Data("OUTSIDE-SECRET".utf8)
        try sentinel.write(to: outside)
        try FileManager.default.createSymbolicLink(
            at: models.appendingPathComponent("link.gguf"),
            withDestinationURL: outside
        )

        let (defaults, _) = makeTestDefaults(self)
        let manager = ModelManager(defaults: defaults, modelsDirectory: models)

        let symlinkPreset = ModelPreset(
            id: "evil-link",
            name: "Link",
            subtitle: "",
            sizeLabel: "",
            fileName: "link.gguf",
            remoteURLString: "https://example.com/link.gguf",
            isCustom: false
        )
        XCTAssertNil(manager.resolvedFileURL(for: "link.gguf"))
        XCTAssertFalse(manager.isPresent(symlinkPreset))
        manager.delete(symlinkPreset)
        XCTAssertEqual(try Data(contentsOf: outside), sentinel)

        let traversalPreset = ModelPreset(
            id: "evil-traversal",
            name: "Traversal",
            subtitle: "",
            sizeLabel: "",
            fileName: "../../outside.gguf",
            remoteURLString: "https://example.com/outside.gguf",
            isCustom: false
        )
        let resolved = manager.url(for: traversalPreset)
        XCTAssertTrue(ModelManager.isPathInside(resolved, root: models))
        manager.delete(traversalPreset)
        XCTAssertEqual(try Data(contentsOf: outside), sentinel)
    }

    // MARK: - URLSession callback matching

    func testStaleDownloadCallbacksAreRejected() {
        XCTAssertTrue(
            ModelManager.isCurrentDownloadCallback(
                callbackTaskIdentifier: 7,
                callbackModelID: "model-a",
                currentTaskIdentifier: 7,
                currentModelID: "model-a"
            )
        )
        XCTAssertFalse(
            ModelManager.isCurrentDownloadCallback(
                callbackTaskIdentifier: 7,
                callbackModelID: "model-a",
                currentTaskIdentifier: 8,
                currentModelID: "model-a"
            )
        )
        XCTAssertFalse(
            ModelManager.isCurrentDownloadCallback(
                callbackTaskIdentifier: 7,
                callbackModelID: "model-a",
                currentTaskIdentifier: 7,
                currentModelID: "model-b"
            )
        )
        XCTAssertFalse(
            ModelManager.isCurrentDownloadCallback(
                callbackTaskIdentifier: 7,
                callbackModelID: nil,
                currentTaskIdentifier: 7,
                currentModelID: "model-a"
            )
        )
        XCTAssertFalse(
            ModelManager.isCurrentDownloadCallback(
                callbackTaskIdentifier: 7,
                callbackModelID: "model-a",
                currentTaskIdentifier: nil,
                currentModelID: "model-a"
            )
        )
        XCTAssertFalse(
            ModelManager.isCurrentDownloadCallback(
                callbackTaskIdentifier: 7,
                callbackModelID: "model-a",
                currentTaskIdentifier: 7,
                currentModelID: nil
            )
        )
    }

    func testStaleCoordinatorDownloadCallbacksAreRejected() {
        XCTAssertTrue(
            ModelCoordinator.shouldAcceptDownloadCallback(
                generation: 2,
                expectedGeneration: 2,
                modelID: "model-a",
                currentDownloadingModelID: "model-a"
            )
        )
        XCTAssertFalse(
            ModelCoordinator.shouldAcceptDownloadCallback(
                generation: 1,
                expectedGeneration: 2,
                modelID: "model-a",
                currentDownloadingModelID: "model-a"
            )
        )
        XCTAssertFalse(
            ModelCoordinator.shouldAcceptDownloadCallback(
                generation: 2,
                expectedGeneration: 2,
                modelID: "model-a",
                currentDownloadingModelID: "model-b"
            )
        )
        XCTAssertFalse(
            ModelCoordinator.shouldAcceptDownloadCallback(
                generation: 2,
                expectedGeneration: 2,
                modelID: "model-a",
                currentDownloadingModelID: nil
            )
        )
    }

    // MARK: - Load failure rollback

    func testRollbackTargetRestoresPreviousOnlyWhenEngineIsReady() {
        let previous = ModelPreset.builtIn[0]
        let failed = ModelPreset.builtIn[1]

        XCTAssertEqual(
            ModelCoordinator.rollbackTarget(previousModel: previous, failedModel: failed, engineReady: true)?.id,
            previous.id
        )
        XCTAssertNil(
            ModelCoordinator.rollbackTarget(previousModel: previous, failedModel: failed, engineReady: false)
        )
        XCTAssertNil(
            ModelCoordinator.rollbackTarget(previousModel: failed, failedModel: failed, engineReady: true)
        )
        XCTAssertNil(
            ModelCoordinator.rollbackTarget(previousModel: nil, failedModel: failed, engineReady: true)
        )
    }

    // MARK: - Local import collisions and minimum sizes

    func testImportLocalModelDoesNotOverwriteBuiltInOrExistingCustomFiles() throws {
        let base = try makeTempDirectory(self)
        let models = base.appendingPathComponent("models", isDirectory: true)
        let sources = base.appendingPathComponent("sources", isDirectory: true)
        try FileManager.default.createDirectory(at: models, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: sources, withIntermediateDirectories: true)
        let (defaults, _) = makeTestDefaults(self)
        let manager = ModelManager(defaults: defaults, modelsDirectory: models)

        let builtIn = ModelPreset.builtIn[0]
        let builtInFile = models.appendingPathComponent(builtIn.fileName)
        let builtInSentinel = Data("ORIGINAL-BUILTIN".utf8)
        try builtInSentinel.write(to: builtInFile)

        let source = sources.appendingPathComponent(builtIn.fileName)
        let sourceData = makeValidGGUF(size: 5_000)
        try sourceData.write(to: source)

        let imported = try manager.importLocalModel(from: source)
        XCTAssertNotEqual(imported.fileName, builtIn.fileName)
        XCTAssertTrue(ModelManager.isPathInside(manager.url(for: imported), root: models))
        XCTAssertEqual(try Data(contentsOf: builtInFile), builtInSentinel)
        XCTAssertEqual(try Data(contentsOf: manager.url(for: imported)), sourceData)
        XCTAssertEqual(
            manager.allModels.first(where: { $0.id == builtIn.id })?.fileName,
            builtIn.fileName
        )

        let dupSource = sources.appendingPathComponent("dup.gguf")
        let firstData = makeValidGGUF(size: 3_000)
        try firstData.write(to: dupSource)
        let first = try manager.importLocalModel(from: dupSource)
        XCTAssertEqual(try Data(contentsOf: manager.url(for: first)), firstData)

        let secondData = Data("GGUF".utf8) + Data(repeating: 0x24, count: 2_996)
        try secondData.write(to: dupSource)
        let second = try manager.importLocalModel(from: dupSource)

        XCTAssertNotEqual(first.fileName, second.fileName)
        XCTAssertNotEqual(second.fileName, builtIn.fileName)
        XCTAssertEqual(try Data(contentsOf: manager.url(for: first)), firstData)
        XCTAssertEqual(try Data(contentsOf: manager.url(for: second)), secondData)
        XCTAssertEqual(try Data(contentsOf: builtInFile), builtInSentinel)
    }

    func testLocallyImportedSmallModelIsPresentButSmallRemoteModelsAreNot() throws {
        let base = try makeTempDirectory(self)
        let models = base.appendingPathComponent("models", isDirectory: true)
        let sources = base.appendingPathComponent("sources", isDirectory: true)
        try FileManager.default.createDirectory(at: models, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: sources, withIntermediateDirectories: true)
        let (defaults, _) = makeTestDefaults(self)
        let manager = ModelManager(defaults: defaults, modelsDirectory: models)

        let source = sources.appendingPathComponent("small.gguf")
        try makeValidGGUF(size: 4_096).write(to: source)
        let imported = try manager.importLocalModel(from: source)
        XCTAssertTrue(manager.isPresent(imported))

        let builtIn = ModelPreset.builtIn[0]
        try makeValidGGUF(size: 4_096).write(to: models.appendingPathComponent(builtIn.fileName))
        XCTAssertFalse(manager.isPresent(builtIn))

        let custom = try manager.addCustomModel(
            name: "Remote Small",
            urlString: "https://example.com/remote-small.gguf"
        )
        try makeValidGGUF(size: 4_096).write(to: manager.url(for: custom))
        XCTAssertFalse(manager.isPresent(custom))
    }

    // MARK: - Redirect and verification policy

    func testRedirectPolicyAllowsOnlyHTTPS() throws {
        XCTAssertTrue(
            ModelManager.isAllowedRedirectURL(try XCTUnwrap(URL(string: "https://cdn.example.com/model.gguf")))
        )
        XCTAssertTrue(
            ModelManager.isAllowedRedirectURL(try XCTUnwrap(URL(string: "https://huggingface.co/other/model.gguf")))
        )
        XCTAssertFalse(
            ModelManager.isAllowedRedirectURL(try XCTUnwrap(URL(string: "http://cdn.example.com/model.gguf")))
        )
        XCTAssertFalse(
            ModelManager.isAllowedRedirectURL(try XCTUnwrap(URL(string: "ftp://cdn.example.com/model.gguf")))
        )
        XCTAssertFalse(
            ModelManager.isAllowedRedirectURL(try XCTUnwrap(URL(string: "file:///tmp/model.gguf")))
        )
        XCTAssertFalse(
            ModelManager.isAllowedRedirectURL(try XCTUnwrap(URL(string: "https://user:pass@example.com/model.gguf")))
        )
    }

    func testVerifyModelFileWithinDirectoryRejectsEscapingPath() throws {
        let base = try makeTempDirectory(self)
        let root = base.appendingPathComponent("models", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let outside = base.appendingPathComponent("outside.gguf")
        try makeValidGGUF(size: 1_000).write(to: outside)

        XCTAssertThrowsError(
            try ModelManager.verifyModelFile(
                at: outside,
                fileName: "outside.gguf",
                minBytes: 10,
                within: root
            )
        ) { error in
            guard case ModelManagerError.invalidURL = error else {
                XCTFail("Expected invalidURL, got \(error)")
                return
            }
        }

        let inside = root.appendingPathComponent("inside.gguf")
        try makeValidGGUF(size: 1_000).write(to: inside)
        XCTAssertNoThrow(
            try ModelManager.verifyModelFile(
                at: inside,
                fileName: "inside.gguf",
                minBytes: 10,
                within: root
            )
        )
    }

    // MARK: - Partial bundle reuse

    func testCompletedBundleFilesAreReusedAndIncompleteOnesRedownloaded() throws {
        let dir = try makeTempDirectory(self)
        let completeGGUF = ModelRemoteFile(
            fileName: "complete.gguf",
            remoteURLString: "https://example.com/complete.gguf",
            isGzip: false,
            sha256: nil,
            minBytes: 10
        )
        let smallGGUF = ModelRemoteFile(
            fileName: "small.gguf",
            remoteURLString: "https://example.com/small.gguf",
            isGzip: false,
            sha256: nil,
            minBytes: 10
        )
        let completeGzip = ModelRemoteFile(
            fileName: "complete.bin",
            remoteURLString: "https://example.com/complete.bin.gz",
            isGzip: true,
            sha256: "ignored-for-gzip-size-check",
            minBytes: 10
        )

        try makeValidGGUF(size: 64).write(to: dir.appendingPathComponent("complete.gguf"))
        try Data("GGUF".utf8).write(to: dir.appendingPathComponent("small.gguf"))
        try Data(repeating: 0x11, count: 64).write(to: dir.appendingPathComponent("complete.bin"))

        XCTAssertTrue(
            ModelManager.isCompletedDownloadFile(
                at: dir.appendingPathComponent("complete.gguf"),
                file: completeGGUF
            )
        )
        XCTAssertFalse(
            ModelManager.isCompletedDownloadFile(
                at: dir.appendingPathComponent("small.gguf"),
                file: smallGGUF
            )
        )
        XCTAssertTrue(
            ModelManager.isCompletedDownloadFile(
                at: dir.appendingPathComponent("complete.bin"),
                file: completeGzip
            )
        )

        let plan = [completeGGUF, completeGzip, smallGGUF]
        XCTAssertEqual(ModelManager.firstIncompleteDownloadIndex(in: plan, directory: dir), 2)
        XCTAssertNil(ModelManager.firstIncompleteDownloadIndex(in: [completeGGUF, completeGzip], directory: dir))

        let traversalPlan = [
            ModelRemoteFile(
                fileName: "../../outside.gguf",
                remoteURLString: "https://example.com/outside.gguf",
                isGzip: false,
                sha256: nil,
                minBytes: 10
            )
        ]
        XCTAssertEqual(ModelManager.firstIncompleteDownloadIndex(in: traversalPlan, directory: dir), 0)
    }

    // MARK: - Deletion phase guard

    func testDeletionIsBlockedOnlyForActiveModelDuringDictation() {
        XCTAssertFalse(ModelCoordinator.deletionAllowed(isActive: true, canSwitchModel: false))
        XCTAssertTrue(ModelCoordinator.deletionAllowed(isActive: true, canSwitchModel: true))
        XCTAssertTrue(ModelCoordinator.deletionAllowed(isActive: false, canSwitchModel: false))
    }

    // MARK: - Persistence serialization

    func testConcurrentCustomModelPersistenceDoesNotLoseUpdates() throws {
        let dir = try makeTempDirectory(self)
        let (defaults, _) = makeTestDefaults(self)
        let manager = ModelManager(defaults: defaults, modelsDirectory: dir)

        let count = 20
        DispatchQueue.concurrentPerform(iterations: count) { index in
            _ = try? manager.addCustomModel(
                name: "Model \(index)",
                urlString: "https://example.com/model-\(index).gguf"
            )
        }

        XCTAssertEqual(manager.customModels.count, count)
        let storedData = try XCTUnwrap(defaults.data(forKey: "customModels"))
        let stored = try JSONDecoder().decode([ModelPreset].self, from: storedData)
        XCTAssertEqual(stored.map(\.id), manager.customModels.map(\.id))

        let reloaded = ModelManager(defaults: defaults, modelsDirectory: dir)
        XCTAssertEqual(reloaded.customModels.map(\.id), manager.customModels.map(\.id))

        let ids = manager.customModels.map(\.id)
        XCTAssertFalse(ids.isEmpty)
        DispatchQueue.concurrentPerform(iterations: 40) { index in
            manager.activeModelID = ids[index % ids.count]
        }
        XCTAssertEqual(defaults.string(forKey: "activeModelID"), manager.activeModelID)

        let reloadedActive = ModelManager(defaults: defaults, modelsDirectory: dir)
        XCTAssertEqual(reloadedActive.activeModelID, manager.activeModelID)
    }
}
