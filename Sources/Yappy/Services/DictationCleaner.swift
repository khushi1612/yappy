import Foundation
#if canImport(FoundationModels)
import FoundationModels
#endif

/// Cleans up raw Whisper output using Apple's on-device Foundation Models.
/// Falls back to the raw text if the framework is unavailable, the model
/// is not enabled, or the call fails for any reason.
enum DictationCleaner {
    private static let instructions = """
    You are an editing assistant for a dictation tool. The user speaks and \
    Whisper transcribes the speech. You receive the raw transcript. Apply \
    the rules below and return ONLY the cleaned text — no preamble, no \
    commentary, no quotation marks around the result.

    Rules:
    1. Fix grammar errors, typos, and awkward phrasing.
    2. Remove all filler words (um, uh, like, so, right).
    3. Break the wall of text into logical paragraphs.
    4. Keep the exact tone, meaning, and vocabulary of the speaker — do not \
       summarize or change their intent.
    5. Fix punctuation and capitalize proper nouns.
    """

    static func clean(_ raw: String) async -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return raw }

        #if canImport(FoundationModels)
        if #available(macOS 26.0, *) {
            do {
                let session = LanguageModelSession(instructions: instructions)
                let response = try await session.respond(to: trimmed)
                let cleaned = response.content.trimmingCharacters(in: .whitespacesAndNewlines)
                return cleaned.isEmpty ? raw : cleaned
            } catch {
                return raw
            }
        }
        #endif
        return raw
    }
}
