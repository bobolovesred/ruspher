import AppKit
import Foundation

func applyCLILanguage() {
    let settings = SettingsStore(defaults: .standard).load()
    L10n.configure(language: settings.appLanguage)
}

let cliAction: CLIArguments.Action
do {
    cliAction = try CLIArguments.parse(CommandLine.arguments)
} catch let error as CLIArguments.ParseError {
    let program = CommandLine.arguments.first.map { URL(fileURLWithPath: $0).lastPathComponent } ?? "Ruspher"
    FileHandle.standardError.write(CLIArguments.errorMessage(for: error, program: program).data(using: .utf8)!)
    Log.flush()
    _exit(2)
} catch {
    FileHandle.standardError.write("Ruspher: \(error)\n".data(using: .utf8)!)
    Log.flush()
    _exit(2)
}

switch cliAction {
// Accessibility diagnostics: focus the target field first.
case .axDump:
    applyCLILanguage()
    TextInserter.dumpFocusedElement()
    fflush(stdout)
    Log.flush()
    _exit(0)

// Headless Metal frame renderer, useful for shader work and visual QA:
//   dist/Ruspher.app/Contents/MacOS/Ruspher --snapshot /tmp/orb.png recording 3 0.35
case .snapshot(let options):
    applyCLILanguage()
    do {
        try CrystalSnapshot.run(
            path: options.path,
            modeName: options.mode,
            seconds: options.seconds,
            level: options.level
        )
        Log.flush()
        _exit(0)
    } catch {
        FileHandle.standardError.write("Ruspher: snapshot failed: \(error)\n".data(using: .utf8)!)
        Log.flush()
        _exit(1)
    }

// Model diagnostics: useful when tuning the recording limit or the backend.
case .modelInfo:
    applyCLILanguage()
    let engine = TranscriptionEngine()
    do {
        try engine.loadModelSync(at: ModelManager.shared.modelURL.path)
        if let limits = engine.limits {
            let modelMax = limits.modelMaxAudioSeconds > 0
                ? String(format: "%.1f s", limits.modelMaxAudioSeconds)
                : "unbounded"
            let sessionMax = limits.sessionMaxAudioSeconds > 0
                ? String(format: "%.1f s", limits.sessionMaxAudioSeconds)
                : "unbounded"
            print("model max: \(modelMax) · session max: \(sessionMax) · long-form: \(limits.supportsLongForm ? "yes" : "no")")
        }
        fflush(stdout)
        Log.flush()
        _exit(0)
    } catch {
        FileHandle.standardError.write("Ruspher: model info failed: \(error)\n".data(using: .utf8)!)
        Log.flush()
        _exit(1)
    }

// Headless CLI mode, handy for testing the engine without the UI:
//   .build/debug/Ruspher --transcribe path/to/audio.wav
case .transcribe(let path):
    applyCLILanguage()
    let engine = TranscriptionEngine()
    do {
        let started = Date()
        try engine.loadModelSync(at: ModelManager.shared.modelURL.path)
        let audio = try AudioFile.load(url: URL(fileURLWithPath: path))
        let text = try engine.transcribeSync(audio)
        let elapsed = Date().timeIntervalSince(started)
        print(text)
        let seconds = Double(audio.count) / 16_000.0
        let message = String(
            format: "Ruspher: %.2f s total · %.2f s audio · %.0fx realtime\n",
            elapsed, seconds, seconds / max(elapsed, 0.0001)
        )
        FileHandle.standardError.write(message.data(using: .utf8)!)
        fflush(stdout)
        Log.flush()
        // ggml's Metal teardown asserts in static destructors; skip them.
        _exit(0)
    } catch {
        FileHandle.standardError.write("Ruspher: \(error)\n".data(using: .utf8)!)
        Log.flush()
        _exit(1)
    }

// Insertion self-test (same bundle, so it uses the app's Accessibility grant):
//   dist/Ruspher.app/Contents/MacOS/Ruspher --insert "проверка вставки"
// Focus a text field first, then run it.
case .insert(let text):
    applyCLILanguage()
    let ok = TextInserter.insert(text)
    FileHandle.standardError.write("Ruspher: insert returned \(ok)\n".data(using: .utf8)!)
    RunLoop.main.run(until: Date().addingTimeInterval(1.5))
    fflush(stdout)
    Log.flush()
    _exit(0)

// `--preview` is validated above and handled by DesignPreviewRunner once the GUI starts.
case .preview, .gui:
    break
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
