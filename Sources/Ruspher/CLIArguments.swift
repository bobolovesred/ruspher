import Foundation

/// Pure parser for headless CLI flags. Validation lives here so `main.swift`
/// can report usage errors instead of silently falling back to the GUI.
enum CLIArguments {
    struct Snapshot: Equatable {
        let path: String
        let mode: String
        let seconds: Double
        let level: Float
    }

    enum Action: Equatable {
        case axDump
        case snapshot(Snapshot)
        case modelInfo
        case transcribe(path: String)
        case insert(text: String)
        /// Preview is a GUI mode; validated here and executed by DesignPreviewRunner.
        case preview(mode: String)
        case gui
    }

    enum ParseError: Error, Equatable {
        case missingValue(flag: String)
        case unknownPreviewMode(String)

        var message: String {
            switch self {
            case .missingValue(let flag):
                return "missing required value for \(flag)"
            case .unknownPreviewMode(let mode):
                return "unknown preview mode '\(mode)'"
            }
        }
    }

    static let previewModes = [
        "recording",
        "transcribing",
        "message",
        "settings",
        "models",
        "onboarding"
    ]

    static func usage(program: String = "Ruspher") -> String {
        """
        Usage: \(program) [options]
          --ax-dump
          --model-info
          --snapshot <path> [mode] [seconds] [level]
          --transcribe <audio-file>
          --insert <text>
          --preview <mode> (\(previewModes.joined(separator: "|")))
        """
    }

    static func errorMessage(for error: ParseError, program: String = "Ruspher") -> String {
        "\(program): \(error.message)\n\(usage(program: program))\n"
    }

    static func parse(_ arguments: [String]) throws -> Action {
        // `CommandLine.arguments` includes the executable path; accept arrays
        // both with and without it so the parser is easy to test.
        let args: [String]
        if let first = arguments.first, !first.hasPrefix("--"), arguments.count > 1 {
            args = Array(arguments.dropFirst())
        } else {
            args = arguments
        }

        if args.contains("--ax-dump") {
            return .axDump
        }

        if let index = args.firstIndex(of: "--snapshot") {
            guard let path = requiredValue(for: "--snapshot", after: index, in: args, allowEmpty: false) else {
                throw ParseError.missingValue(flag: "--snapshot")
            }
            var mode = "recording"
            var seconds = 3.0
            var level: Float = 0
            var cursor = index + 2
            func nextOptional() -> String? {
                guard cursor < args.count, !args[cursor].hasPrefix("--") else { return nil }
                defer { cursor += 1 }
                return args[cursor]
            }
            if let value = nextOptional() { mode = value }
            if let value = nextOptional(), let parsed = Double(value) { seconds = parsed }
            if let value = nextOptional(), let parsed = Float(value) { level = parsed }
            return .snapshot(Snapshot(path: path, mode: mode, seconds: seconds, level: level))
        }

        if args.contains("--model-info") {
            return .modelInfo
        }

        if let index = args.firstIndex(of: "--transcribe") {
            guard let path = requiredValue(for: "--transcribe", after: index, in: args, allowEmpty: false) else {
                throw ParseError.missingValue(flag: "--transcribe")
            }
            return .transcribe(path: path)
        }

        if let index = args.firstIndex(of: "--insert") {
            guard let text = requiredValue(for: "--insert", after: index, in: args, allowEmpty: true) else {
                throw ParseError.missingValue(flag: "--insert")
            }
            return .insert(text: text)
        }

        if let index = args.firstIndex(of: "--preview") {
            guard let mode = requiredValue(for: "--preview", after: index, in: args, allowEmpty: false) else {
                throw ParseError.missingValue(flag: "--preview")
            }
            guard previewModes.contains(mode) else {
                throw ParseError.unknownPreviewMode(mode)
            }
            return .preview(mode: mode)
        }

        return .gui
    }

    private static func requiredValue(
        for flag: String,
        after index: Int,
        in args: [String],
        allowEmpty: Bool
    ) -> String? {
        let valueIndex = index + 1
        guard valueIndex < args.count else { return nil }
        let value = args[valueIndex]
        if value.hasPrefix("--") { return nil }
        if !allowEmpty && value.isEmpty { return nil }
        return value
    }
}
