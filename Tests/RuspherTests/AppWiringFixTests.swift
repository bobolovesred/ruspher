import AppKit
import Foundation
import XCTest
@testable import Ruspher

private final class SpyCommandTarget: NSObject, AppCommandTarget {
    var calls: [String] = []

    func toggleDictation() { calls.append("dictate") }
    func toggleTranslateDictation() { calls.append("translate") }
    func toggleCommandMode() { calls.append("command") }
    func pasteLastTranscript() { calls.append("paste-last") }
    func toggleQuickHistory() { calls.append("quick-history") }
    func toggleScratchpad() { calls.append("scratchpad") }
    func openSettings() { calls.append("settings") }
    func openStats() { calls.append("stats") }
    func openModels() { calls.append("models") }
    func transcribeAudioFile() { calls.append("transcribe-file") }
}

final class AppWiringFixTests: XCTestCase {
    // MARK: - Panels only toggle while idle

    func testPanelAccessPolicyOnlyAllowsIdlePhase() {
        XCTAssertTrue(AppCommandRouter.canTogglePanel(phase: .idle))
        XCTAssertFalse(AppCommandRouter.canTogglePanel(phase: .recording))
        XCTAssertFalse(AppCommandRouter.canTogglePanel(phase: .transcribing))
    }

    // MARK: - URL command dispatch

    func testURLDispatchReachesMatchingTargetMethod() throws {
        let cases: [(String, String)] = [
            ("ruspher://dictate", "dictate"),
            ("ruspher://translate", "translate"),
            ("ruspher://command", "command"),
            ("ruspher://paste-last", "paste-last"),
            ("ruspher://quick-history", "quick-history"),
            ("ruspher://scratchpad", "scratchpad"),
            ("ruspher://settings", "settings"),
            ("ruspher://stats", "stats"),
            ("ruspher://models", "models"),
            ("ruspher://transcribe-file", "transcribe-file")
        ]

        for (raw, expected) in cases {
            let url = try XCTUnwrap(URL(string: raw))
            let parsed = try XCTUnwrap(AppURLRouter.parse(url))
            let command = try XCTUnwrap(parsed.command, raw)
            let spy = SpyCommandTarget()
            AppURLRouter.dispatch(command, to: spy)
            XCTAssertEqual(spy.calls, [expected], raw)
        }
    }

    func testURLDispatchCoversEveryCommand() {
        let expected = Set(AppCommandTargetSpyMethod.allCases.map(\.rawValue))
        let commands: [AppCommand] = [
            .dictate, .translate, .command, .pasteLast, .quickHistory,
            .scratchpad, .settings, .stats, .models, .transcribeFile
        ]
        let spy = SpyCommandTarget()
        for command in commands {
            AppURLRouter.dispatch(command, to: spy)
        }
        XCTAssertEqual(spy.calls.count, commands.count)
        XCTAssertEqual(Set(spy.calls), expected)
    }

    // MARK: - Preview argument handling

    func testDesignPreviewSelectionAcceptsKnownModes() {
        for mode in DesignPreviewMode.allCases {
            let selection = DesignPreviewSelection.parse(arguments: ["Ruspher", "--preview", mode.rawValue])
            XCTAssertEqual(selection, .mode(mode))
            XCTAssertEqual(selection.mode, mode)
            XCTAssertTrue(selection.isPreviewing)
        }
    }

    func testDesignPreviewSelectionRejectsMissingOrUnknownMode() {
        XCTAssertEqual(DesignPreviewSelection.parse(arguments: []), .none)
        XCTAssertFalse(DesignPreviewSelection.parse(arguments: []).isPreviewing)
        XCTAssertEqual(DesignPreviewSelection.parse(arguments: ["Ruspher", "--other"]), .none)

        let missing = DesignPreviewSelection.parse(arguments: ["Ruspher", "--preview"])
        XCTAssertEqual(missing, .invalid(nil))
        XCTAssertFalse(missing.isPreviewing)
        XCTAssertNil(missing.mode)

        let unknown = DesignPreviewSelection.parse(arguments: ["Ruspher", "--preview", "bogus"])
        XCTAssertEqual(unknown, .invalid("bogus"))
        XCTAssertFalse(unknown.isPreviewing)
        XCTAssertNil(unknown.mode)

        let flagAsMode = DesignPreviewSelection.parse(arguments: ["Ruspher", "--preview", "--snapshot"])
        XCTAssertEqual(flagAsMode, .invalid("--snapshot"))
        XCTAssertFalse(flagAsMode.isPreviewing)
    }

    // MARK: - AppComposition defaults wiring

    func testAppCompositionPassesDefaultsToStateAndPreferences() {
        let (defaults, _) = makeTestDefaults(self)
        let historyDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("ruspher-wiring-tests-\(UUID().uuidString)", isDirectory: true)
        addTeardownBlock {
            try? FileManager.default.removeItem(at: historyDirectory)
            L10n.overrideLanguage = .system
        }

        let standardBefore = UserDefaults.standard.data(forKey: SettingsStore.storageKey)
        let composition = AppComposition(
            arguments: [],
            defaults: defaults,
            secretStore: TestSecretStore(),
            historyDirectory: historyDirectory,
            loadInputDevices: false
        )

        XCTAssertFalse(composition.isPreviewing)
        XCTAssertFalse(composition.preferences.didCompleteOnboarding)
        XCTAssertNotNil(defaults.data(forKey: SettingsStore.storageKey))

        composition.state.settings.playSound = false
        composition.preferences.didCompleteOnboarding = true

        let reloaded = SettingsStore(defaults: defaults).load()
        XCTAssertFalse(reloaded.playSound)
        XCTAssertTrue(defaults.bool(forKey: "didCompleteOnboarding"))
        XCTAssertEqual(UserDefaults.standard.data(forKey: SettingsStore.storageKey), standardBefore)
    }

    func testAppCompositionPreviewFlagOnlySetForValidMode() {
        let (defaults, _) = makeTestDefaults(self)
        let historyDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("ruspher-wiring-tests-\(UUID().uuidString)", isDirectory: true)
        addTeardownBlock {
            try? FileManager.default.removeItem(at: historyDirectory)
            L10n.overrideLanguage = .system
        }

        let invalid = AppComposition(
            arguments: ["Ruspher", "--preview", "bogus"],
            defaults: defaults,
            secretStore: TestSecretStore(),
            historyDirectory: historyDirectory,
            loadInputDevices: false
        )
        XCTAssertFalse(invalid.isPreviewing)

        let valid = AppComposition(
            arguments: ["Ruspher", "--preview", "settings"],
            defaults: defaults,
            secretStore: TestSecretStore(),
            historyDirectory: historyDirectory,
            loadInputDevices: false
        )
        XCTAssertTrue(valid.isPreviewing)
    }

    // MARK: - Status menu rules

    private func snapshot(
        updateVersion: String? = nil,
        hasLastText: Bool = false,
        hasLastAudio: Bool = false,
        hasPendingRecovery: Bool = false,
        isIdle: Bool = true,
        modelBusy: Bool = false,
        modelReady: Bool = true,
        translatorEnabled: Bool = true
    ) -> StatusMenuSnapshot {
        StatusMenuSnapshot(
            updateVersion: updateVersion,
            hasLastText: hasLastText,
            hasLastAudio: hasLastAudio,
            hasPendingRecovery: hasPendingRecovery,
            isIdle: isIdle,
            modelBusy: modelBusy,
            modelReady: modelReady,
            translatorEnabled: translatorEnabled
        )
    }

    func testStatusMenuSnapshotEmptyStateDisablesActions() {
        let snap = snapshot(modelReady: false, translatorEnabled: false)
        XCTAssertFalse(snap.updateVisible)
        XCTAssertFalse(snap.copyLastEnabled)
        XCTAssertFalse(snap.pasteLastEnabled)
        XCTAssertFalse(snap.translateLastVisible)
        XCTAssertFalse(snap.translateLastEnabled)
        XCTAssertFalse(snap.recoverVisible)
        XCTAssertFalse(snap.recoverEnabled)
        XCTAssertFalse(snap.retranscribeLastEnabled)
        XCTAssertFalse(snap.transcribeFileEnabled)
    }

    func testStatusMenuSnapshotReadyIdleEnablesAvailableActions() {
        let snap = snapshot(
            updateVersion: "1.2.3",
            hasLastText: true,
            hasLastAudio: true,
            hasPendingRecovery: true
        )
        XCTAssertTrue(snap.updateVisible)
        XCTAssertEqual(snap.updateVersion, "1.2.3")
        XCTAssertTrue(snap.copyLastEnabled)
        XCTAssertTrue(snap.pasteLastEnabled)
        XCTAssertTrue(snap.translateLastVisible)
        XCTAssertTrue(snap.translateLastEnabled)
        XCTAssertTrue(snap.recoverVisible)
        XCTAssertTrue(snap.recoverEnabled)
        XCTAssertTrue(snap.retranscribeLastEnabled)
        XCTAssertTrue(snap.transcribeFileEnabled)
        XCTAssertTrue(snap.retranscribeModelEnabled)
    }

    func testStatusMenuSnapshotBusyOrNonIdleBlocksOperations() {
        for snap in [
            snapshot(hasLastText: true, hasPendingRecovery: true, isIdle: false),
            snapshot(hasLastText: true, hasPendingRecovery: true, modelBusy: true)
        ] {
            XCTAssertTrue(snap.copyLastEnabled)
            XCTAssertTrue(snap.pasteLastEnabled)
            // Model loading does not block translation; only a non-idle phase does.
            XCTAssertEqual(snap.translateLastEnabled, snap.isIdle)
            XCTAssertTrue(snap.recoverVisible)
            XCTAssertFalse(snap.recoverEnabled)
            XCTAssertFalse(snap.retranscribeLastEnabled)
            XCTAssertFalse(snap.transcribeFileEnabled)
            XCTAssertFalse(snap.retranscribeModelEnabled)
        }
    }

    func testStatusMenuSnapshotRequiresReadyModelForRecoveryAndFileTranscription() {
        let snap = snapshot(hasLastAudio: true, hasPendingRecovery: true, modelReady: false)
        XCTAssertTrue(snap.recoverVisible)
        XCTAssertFalse(snap.recoverEnabled)
        XCTAssertFalse(snap.transcribeFileEnabled)
        XCTAssertTrue(snap.retranscribeLastEnabled)
    }

    func testStatusMenuSnapshotTranslatorHiddenWhenDisabled() {
        let snap = snapshot(hasLastText: true, translatorEnabled: false)
        XCTAssertFalse(snap.translateLastVisible)
        XCTAssertFalse(snap.translateLastEnabled)
    }

    // MARK: - WindowRouter onboarding

    private func makeWindowRouter(preferences: OnboardingPreferences) -> WindowRouter {
        let (defaults, _) = makeTestDefaults(self)
        let state = AppState(defaults: defaults, secretStore: TestSecretStore(), loadInputDevices: false)
        let history = HistoryStore(directory: FileManager.default.temporaryDirectory
            .appendingPathComponent("ruspher-window-tests-\(UUID().uuidString)", isDirectory: true))
        let overlay = OverlayController()
        let engine = TranscriptionEngine()
        let models = ModelCoordinator(
            state: state,
            engine: engine,
            overlay: overlay,
            canSwitchModel: { true },
            onMenuRefresh: {},
            onFirstRunReady: {}
        )
        return WindowRouter(
            state: state,
            history: history,
            overlay: overlay,
            models: models,
            preferences: preferences,
            isPreviewing: true
        )
    }

    func testWindowRouterIgnoresForeignWindowCloseNotification() {
        let (defaults, _) = makeTestDefaults(self)
        let preferences = UserDefaultsOnboardingPreferences(defaults: defaults)
        let router = makeWindowRouter(preferences: preferences)
        var closeCallbacks = 0
        router.onOnboardingWindowClosed = { closeCallbacks += 1 }

        let foreignWindow = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 100, height: 100),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: true
        )
        router.windowWillClose(Notification(name: NSWindow.willCloseNotification, object: foreignWindow))

        XCTAssertEqual(closeCallbacks, 0)
        XCTAssertFalse(preferences.didCompleteOnboarding)
    }

    func testWindowRouterClosingOnboardingMarksCompleteAndFiresCallback() {
        let (defaults, _) = makeTestDefaults(self)
        let preferences = UserDefaultsOnboardingPreferences(defaults: defaults)
        let router = makeWindowRouter(preferences: preferences)
        var closeCallbacks = 0
        router.onOnboardingWindowClosed = { closeCallbacks += 1 }

        _ = NSApplication.shared
        router.showOnboarding()
        XCTAssertFalse(preferences.didCompleteOnboarding)

        router.closeOnboarding()

        XCTAssertTrue(preferences.didCompleteOnboarding)
        XCTAssertEqual(closeCallbacks, 1)
    }
}

private enum AppCommandTargetSpyMethod: String, CaseIterable {
    case dictate
    case translate
    case command
    case pasteLast = "paste-last"
    case quickHistory = "quick-history"
    case scratchpad
    case settings
    case stats
    case models
    case transcribeFile = "transcribe-file"
}
