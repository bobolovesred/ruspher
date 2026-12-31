import AppKit
import Combine

/// Pure enabled/hidden rules derived from app state, kept separate from AppKit
/// menu items so they can be unit-tested without a status bar.
struct StatusMenuSnapshot: Equatable {
    let updateVersion: String?
    let hasLastText: Bool
    let hasLastAudio: Bool
    let hasPendingRecovery: Bool
    let isIdle: Bool
    let modelBusy: Bool
    let modelReady: Bool
    let translatorEnabled: Bool

    var updateVisible: Bool { updateVersion != nil }
    var copyLastEnabled: Bool { hasLastText }
    var pasteLastEnabled: Bool { hasLastText }
    var translateLastVisible: Bool { translatorEnabled }
    var translateLastEnabled: Bool { translatorEnabled && isIdle && hasLastText }
    var recoverVisible: Bool { hasPendingRecovery }
    var recoverEnabled: Bool { hasPendingRecovery && isIdle && modelReady && !modelBusy }
    var retranscribeLastEnabled: Bool { hasLastAudio && isIdle && !modelBusy }
    var transcribeFileEnabled: Bool { modelReady && isIdle && !modelBusy }
    var retranscribeModelEnabled: Bool { isIdle && !modelBusy }
}

/// Owns the menu bar status item, builds the menu and keeps dynamic items in
/// sync with application state. All menu actions target `AppCommandRouter`.
final class StatusMenuController: NSObject {
    private let state: AppState
    private let dictation: DictationCoordinator
    private let models: ModelCoordinator
    private let commands: AppCommandRouter

    private var statusItem: NSStatusItem?
    private var updateMenuItem: NSMenuItem?
    private var updateSeparatorItem: NSMenuItem?
    private var modelStatusItem: NSMenuItem?
    private var modelSubmenu: NSMenu?
    private var translateDictateItem: NSMenuItem?
    private var pasteLastItem: NSMenuItem?
    private var copyLastItem: NSMenuItem?
    private var translateLastItem: NSMenuItem?
    private var retranscribeLastItem: NSMenuItem?
    private var retranscribeSubmenu: NSMenu?
    private var transcribeFileItem: NSMenuItem?
    private var recoverItem: NSMenuItem?
    private var recoverSeparatorItem: NSMenuItem?
    private var cancellables: Set<AnyCancellable> = []

    init(state: AppState, dictation: DictationCoordinator, models: ModelCoordinator, commands: AppCommandRouter) {
        self.state = state
        self.dictation = dictation
        self.models = models
        self.commands = commands
        super.init()
    }

    func install() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        let image = NSImage(systemSymbolName: "waveform", accessibilityDescription: "Ruspher")
        image?.isTemplate = true
        item.button?.image = image
        statusItem = item
        rebuildStatusMenu()
        subscribeToStateChanges()
    }

    private func subscribeToStateChanges() {
        state.$settings
            .map { ($0.translatorEnabled, $0.translatorSourceLang, $0.translatorTargetLang) }
            .removeDuplicates { $0 == $1 }
            .dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.refreshMenu()
            }
            .store(in: &cancellables)

        state.$settings
            .map(\.appLanguage)
            .removeDuplicates()
            .dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.rebuildStatusMenu()
            }
            .store(in: &cancellables)

        state.$availableUpdate
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.refreshMenu()
            }
            .store(in: &cancellables)

        // Model download/load and catalog changes may originate outside
        // ModelCoordinator's explicit callbacks; keep the menu in sync anyway.
        state.$modelReady.map { _ in () }
            .merge(with: state.$statusText.map { _ in () })
            .merge(with: state.$modelDownloading.map { _ in () })
            .merge(with: state.$activeModelID.map { _ in () })
            .merge(with: state.$models.map { _ in () })
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.refreshMenu()
            }
            .store(in: &cancellables)
    }

    private func rebuildStatusMenu() {
        let menu = NSMenu()

        let updateItem = NSMenuItem(
            title: state.availableUpdate.map { L10n.tr("menu.update_available_version", $0.version) }
                ?? L10n.tr("menu.update_available"),
            action: #selector(AppCommandRouter.openUpdatePage),
            keyEquivalent: ""
        )
        updateItem.image = menuSymbol("arrow.down.circle.fill")
        updateItem.target = commands
        updateItem.isHidden = state.availableUpdate == nil
        menu.addItem(updateItem)
        updateMenuItem = updateItem

        let updateSep = NSMenuItem.separator()
        updateSep.isHidden = state.availableUpdate == nil
        menu.addItem(updateSep)
        updateSeparatorItem = updateSep

        let recoverMenuItem = NSMenuItem(
            title: L10n.tr("menu.recover_last"),
            action: #selector(AppCommandRouter.recoverLastRecording),
            keyEquivalent: ""
        )
        recoverMenuItem.image = menuSymbol("arrow.counterclockwise.circle.fill")
        recoverMenuItem.target = commands
        recoverMenuItem.isHidden = !dictation.hasPendingRecovery
        menu.addItem(recoverMenuItem)
        recoverItem = recoverMenuItem

        let recoverSep = NSMenuItem.separator()
        recoverSep.isHidden = !dictation.hasPendingRecovery
        menu.addItem(recoverSep)
        recoverSeparatorItem = recoverSep

        let dictate = NSMenuItem(title: L10n.tr("menu.dictate"), action: #selector(AppCommandRouter.toggleDictation), keyEquivalent: " ")
        dictate.keyEquivalentModifierMask = [.control, .option]
        dictate.image = menuSymbol("mic.fill")
        dictate.target = commands
        menu.addItem(dictate)

        let translateItem = NSMenuItem(
            title: L10n.tr("menu.dictate_translate", state.translatorSettings.pairLabel),
            action: #selector(AppCommandRouter.toggleTranslateDictation),
            keyEquivalent: "t"
        )
        translateItem.keyEquivalentModifierMask = [.control, .option]
        translateItem.image = menuSymbol("translate")
        translateItem.target = commands
        menu.addItem(translateItem)
        translateDictateItem = translateItem

        let commandItem = NSMenuItem(
            title: L10n.tr("menu.command_mode"),
            action: #selector(AppCommandRouter.toggleCommandMode),
            keyEquivalent: "/"
        )
        commandItem.keyEquivalentModifierMask = [.option]
        commandItem.image = menuSymbol("wand.and.stars")
        commandItem.target = commands
        menu.addItem(commandItem)

        let pasteLast = NSMenuItem(title: L10n.tr("menu.paste_last"), action: #selector(AppCommandRouter.pasteLastTranscript), keyEquivalent: "v")
        pasteLast.keyEquivalentModifierMask = [.control, .option]
        pasteLast.image = menuSymbol("text.insert")
        pasteLast.target = commands
        pasteLast.isEnabled = false
        menu.addItem(pasteLast)
        pasteLastItem = pasteLast

        let quickHistoryItem = NSMenuItem(title: L10n.tr("menu.quick_history"), action: #selector(AppCommandRouter.toggleQuickHistory), keyEquivalent: "h")
        quickHistoryItem.keyEquivalentModifierMask = [.control, .option]
        quickHistoryItem.image = menuSymbol("bolt.fill")
        quickHistoryItem.target = commands
        menu.addItem(quickHistoryItem)

        let scratchpadItem = NSMenuItem(title: L10n.tr("menu.scratchpad"), action: #selector(AppCommandRouter.toggleScratchpad), keyEquivalent: "n")
        scratchpadItem.keyEquivalentModifierMask = [.control, .option]
        scratchpadItem.image = menuSymbol("note.text")
        scratchpadItem.target = commands
        menu.addItem(scratchpadItem)

        menu.addItem(.separator())

        let settings = NSMenuItem(title: L10n.tr("menu.settings"), action: #selector(AppCommandRouter.openSettings), keyEquivalent: ",")
        settings.image = menuSymbol("slider.horizontal.3")
        settings.target = commands
        menu.addItem(settings)

        let historyItem = NSMenuItem(title: L10n.tr("menu.history"), action: #selector(AppCommandRouter.openHistory), keyEquivalent: "")
        historyItem.image = menuSymbol("clock.arrow.circlepath")
        historyItem.target = commands
        menu.addItem(historyItem)

        let statsItem = NSMenuItem(title: L10n.tr("menu.stats"), action: #selector(AppCommandRouter.openStats), keyEquivalent: "")
        statsItem.image = menuSymbol("chart.bar.xaxis")
        statsItem.target = commands
        menu.addItem(statsItem)

        let copyLast = NSMenuItem(title: L10n.tr("menu.copy_last"), action: #selector(AppCommandRouter.copyLastTranscript), keyEquivalent: "")
        copyLast.image = menuSymbol("doc.on.doc")
        copyLast.target = commands
        copyLast.isEnabled = false
        menu.addItem(copyLast)
        copyLastItem = copyLast

        let translateLast = NSMenuItem(
            title: L10n.tr("menu.translate_last", state.translatorSettings.pairLabel),
            action: #selector(AppCommandRouter.translateLastTranscript),
            keyEquivalent: ""
        )
        translateLast.image = menuSymbol("arrow.triangle.2.circlepath.circle")
        translateLast.target = commands
        translateLast.isEnabled = false
        menu.addItem(translateLast)
        translateLastItem = translateLast

        let retranscribeItem = NSMenuItem(title: L10n.tr("menu.retranscribe_last"), action: nil, keyEquivalent: "")
        retranscribeItem.image = menuSymbol("waveform.badge.magnifyingglass")
        let retranscribeMenu = NSMenu()
        retranscribeItem.submenu = retranscribeMenu
        retranscribeItem.isEnabled = false
        menu.addItem(retranscribeItem)
        retranscribeLastItem = retranscribeItem
        retranscribeSubmenu = retranscribeMenu

        let transcribeFile = NSMenuItem(title: L10n.tr("menu.transcribe_file"), action: #selector(AppCommandRouter.transcribeAudioFile), keyEquivalent: "")
        transcribeFile.image = menuSymbol("doc.badge.plus")
        transcribeFile.target = commands
        menu.addItem(transcribeFile)
        transcribeFileItem = transcribeFile

        menu.addItem(.separator())

        let modelItem = NSMenuItem(title: L10n.tr("menu.model_not_loaded"), action: nil, keyEquivalent: "")
        modelItem.image = menuSymbol("cpu")
        let submenu = NSMenu()
        modelItem.submenu = submenu
        menu.addItem(modelItem)
        modelStatusItem = modelItem
        modelSubmenu = submenu

        menu.addItem(.separator())

        let quit = NSMenuItem(title: L10n.tr("menu.quit"), action: #selector(AppCommandRouter.quit), keyEquivalent: "q")
        quit.target = commands
        menu.addItem(quit)

        statusItem?.menu = menu
        refreshMenu()
    }

    private func menuSymbol(_ name: String) -> NSImage? {
        let config = NSImage.SymbolConfiguration(pointSize: 13, weight: .regular)
        let image = NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(config)
        image?.isTemplate = true
        return image
    }

    func updateStatusIcon(_ overlayState: OverlayState) {
        let symbol: String
        switch overlayState {
        case .recording: symbol = "mic.fill"
        case .transcribing: symbol = "hourglass"
        case .message: symbol = "waveform"
        case .hidden: symbol = "waveform"
        }
        let image = NSImage(systemSymbolName: symbol, accessibilityDescription: "Ruspher")
        image?.isTemplate = true
        statusItem?.button?.image = image
    }

    func refreshMenu() {
        let active = state.activeModel
        let snapshot = StatusMenuSnapshot(
            updateVersion: state.availableUpdate?.version,
            hasLastText: dictation.hasLastText,
            hasLastAudio: dictation.hasLastAudio,
            hasPendingRecovery: dictation.hasPendingRecovery,
            isIdle: dictation.phase == .idle,
            modelBusy: models.isLoadingModel || state.modelDownloading,
            modelReady: state.modelReady,
            translatorEnabled: state.settings.translatorEnabled
        )

        updateMenuItem?.title = snapshot.updateVersion.map { L10n.tr("menu.update_available_version", $0) }
            ?? L10n.tr("menu.update_available")
        updateMenuItem?.isHidden = !snapshot.updateVisible
        updateSeparatorItem?.isHidden = !snapshot.updateVisible

        modelStatusItem?.title = state.modelReady
            ? L10n.tr("menu.model_ready_named", active.name)
            : state.statusText
        modelStatusItem?.image = menuSymbol(state.modelReady ? "checkmark.circle" : "cpu")
        copyLastItem?.isEnabled = snapshot.copyLastEnabled
        pasteLastItem?.isEnabled = snapshot.pasteLastEnabled
        translateDictateItem?.title = L10n.tr("menu.dictate_translate", state.translatorSettings.pairLabel)
        translateDictateItem?.isHidden = !state.settings.translatorEnabled
        translateLastItem?.title = L10n.tr("menu.translate_last", state.translatorSettings.pairLabel)
        translateLastItem?.isHidden = !snapshot.translateLastVisible
        translateLastItem?.isEnabled = snapshot.translateLastEnabled

        recoverItem?.isHidden = !snapshot.recoverVisible
        recoverItem?.isEnabled = snapshot.recoverEnabled
        recoverSeparatorItem?.isHidden = !snapshot.recoverVisible
        retranscribeLastItem?.isEnabled = snapshot.retranscribeLastEnabled
        transcribeFileItem?.isEnabled = snapshot.transcribeFileEnabled
        if let retranscribeMenu = retranscribeSubmenu {
            retranscribeMenu.removeAllItems()
            if snapshot.hasLastAudio {
                let installedModels = state.models.filter { ModelManager.shared.isPresent($0) }
                for preset in installedModels {
                    let isActive = preset.id == active.id && state.modelReady
                    let item = NSMenuItem(title: preset.name, action: #selector(AppCommandRouter.retranscribeLastWithModel(_:)), keyEquivalent: "")
                    item.representedObject = preset.id
                    item.target = commands
                    item.state = isActive ? .on : .off
                    item.isEnabled = snapshot.retranscribeModelEnabled
                    retranscribeMenu.addItem(item)
                }
            } else {
                let empty = NSMenuItem(title: L10n.tr("menu.retranscribe_empty"), action: nil, keyEquivalent: "")
                empty.isEnabled = false
                retranscribeMenu.addItem(empty)
            }
        }

        guard let submenu = modelSubmenu else { return }
        submenu.removeAllItems()

        for preset in state.models {
            let downloaded = ModelManager.shared.isPresent(preset)
            let isActive = preset.id == active.id
            let title = downloaded ? preset.name : L10n.tr("menu.model_download_suffix", preset.name)
            let item = NSMenuItem(title: title, action: #selector(AppCommandRouter.selectModelFromMenu(_:)), keyEquivalent: "")
            item.representedObject = preset.id
            item.target = commands
            item.state = isActive ? .on : .off
            item.isEnabled = !snapshot.modelBusy
            submenu.addItem(item)
        }

        submenu.addItem(.separator())

        let manage = NSMenuItem(title: L10n.tr("menu.manage_models"), action: #selector(AppCommandRouter.openModels), keyEquivalent: "")
        manage.image = menuSymbol("square.stack.3d.up")
        manage.target = commands
        submenu.addItem(manage)
    }
}
