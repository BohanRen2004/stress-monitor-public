import Foundation
import StressCore
#if canImport(FoundationModels)
import FoundationModels
#endif

/// Something that can answer in its own words.
protocol TalkAnswering: Sendable {
    func answer(_ message: String) async throws -> String
}

/// The language model that comes with iOS. It runs on the iPhone: neither the
/// messages nor the health data leave it, and no key or account is needed.
/// It needs iOS 26 and an iPhone with Apple Intelligence; every other iPhone
/// gets fixed answers (`TalkModel`).
enum TalkEngine {
    enum Status {
        case ready
        /// The iPhone could, but Apple Intelligence is off in Settings.
        case turnedOff
        /// Still downloading, or briefly unavailable.
        case notReady
        case unsupported
    }

    /// The language the app is showing, in which the answer must be.
    private static var isChinese: Bool {
        switch AppLanguage.current {
        case .simplifiedChinese: true
        case .english: false
        case .system: Bundle.main.preferredLocalizations.first?.hasPrefix("zh") ?? false
        }
    }

    private static var localeIdentifier: String { isChinese ? "zh_CN" : "en_US" }

    static var status: Status {
        // Demo data shows the screen as on a supported iPhone; its answers are fixed.
        if DemoLaunch.isEnabled { return .ready }
        #if canImport(FoundationModels)
        if #available(iOS 26.0, *) {
            let model = SystemLanguageModel.default
            guard model.supportsLocale(Locale(identifier: localeIdentifier)) else { return .unsupported }
            switch model.availability {
            case .available: return .ready
            case .unavailable(.appleIntelligenceNotEnabled): return .turnedOff
            case .unavailable(.modelNotReady): return .notReady
            case .unavailable: return .unsupported
            }
        }
        #endif
        return .unsupported
    }

    /// A new conversation that knows how the body compares with usual, or nil
    /// where there is no model.
    static func makeSession(facts: [BodyFact]) -> TalkAnswering? {
        guard !DemoLaunch.isEnabled, status == .ready else { return nil }
        #if canImport(FoundationModels)
        if #available(iOS 26.0, *) {
            return OnDeviceTalk(instructions: TalkPrompt.instructions(
                facts: facts,
                languageName: isChinese ? "Simplified Chinese" : "English",
                localeIdentifier: localeIdentifier
            ))
        }
        #endif
        return nil
    }
}

#if canImport(FoundationModels)
@available(iOS 26.0, *)
private final class OnDeviceTalk: TalkAnswering {
    private let session: LanguageModelSession

    init(instructions: String) {
        session = LanguageModelSession(instructions: instructions)
    }

    func answer(_ message: String) async throws -> String {
        let options = GenerationOptions(temperature: 0.4, maximumResponseTokens: 300)
        return try await session.respond(to: message, options: options).content
    }
}
#endif
