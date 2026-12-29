import AppIntents
import Foundation
import Presentation

/// Shortcuts action: NFC-normalize a string. Pure text — touches no files.
/// Useful in pipelines that build filenames or compare strings from mixed
/// sources (e.g. names copied off an old Mac vs. typed input).
struct ComposeTextIntent: AppIntent {
    static let title: LocalizedStringResource = "Compose Text"
    static let description = IntentDescription(
        "Converts text to precomposed (NFC) Unicode form. Does not touch any files.")
    static let openAppWhenRun = false

    @Parameter(title: "Text")
    var text: String

    static var parameterSummary: some ParameterSummary {
        Summary("Compose \(\.$text)")
    }

    func perform() async throws -> some IntentResult & ReturnsValue<String> {
        .result(value: ConversionDirection.compose.convert(text))
    }
}

/// Shortcuts action: the inverse — NFD-decompose a string.
struct DecomposeTextIntent: AppIntent {
    static let title: LocalizedStringResource = "Decompose Text"
    static let description = IntentDescription(
        "Converts text to decomposed (NFD) Unicode form. Does not touch any files.")
    static let openAppWhenRun = false

    @Parameter(title: "Text")
    var text: String

    static var parameterSummary: some ParameterSummary {
        Summary("Decompose \(\.$text)")
    }

    func perform() async throws -> some IntentResult & ReturnsValue<String> {
        .result(value: ConversionDirection.decompose.convert(text))
    }
}
