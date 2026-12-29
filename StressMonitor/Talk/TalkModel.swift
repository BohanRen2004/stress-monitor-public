import Foundation
import Observation
import StressCore

/// One conversation. It lives as long as its screen: nothing is saved.
///
/// The app itself spots danger, compares the body with its usual and says when
/// to see a doctor. The language model only adds a few kind words in between,
/// and those are checked before anyone sees them.
@MainActor
@Observable
final class TalkModel {
    struct Turn: Identifiable {
        let id = UUID()
        let question: String
        let topic: TalkTopic
        /// Set on the first message about a topic.
        var headline: String?
        var facts: [BodyFact] = []
        /// Nil while thinking.
        var answer: String?
        var care: String?
    }

    private(set) var turns: [Turn] = []
    /// Set by a message that needs help instead of an answer.
    private(set) var danger: DangerSign?
    private(set) var isThinking = false

    private var session: TalkAnswering?
    /// Whether the session has answered before, so a failure may come from a
    /// conversation grown too long.
    private var sessionTurns = 0

    /// Long enough for any description; a small model reads no more anyway.
    static let messageLimit = 300
    private static let patience: Duration = .seconds(25)

    /// - Parameter loadFacts: Reads the body facts, waiting for Health if needed.
    func send(_ message: String, loadFacts: () async -> [BodyFact]) async {
        let message = String(message.trimmingCharacters(in: .whitespacesAndNewlines).prefix(Self.messageLimit))
        guard !message.isEmpty, !isThinking else { return }

        if let sign = DangerCheck.sign(in: message) {
            danger = sign
            return
        }

        isThinking = true
        defer { isThinking = false }
        let topic = TalkTopic(message)
        let isNewTopic = topic != .other && !turns.contains { $0.topic == topic }
        turns.append(Turn(question: message, topic: topic))
        let index = turns.count - 1

        let all = await loadFacts()
        let relevant = BodyFacts.relevant(all, to: topic)
        let verdict = BodyFacts.verdict(relevant)
        let words = await generate(message, facts: all)

        // Everything at once, so the page does not jump while it is read.
        if isNewTopic {
            turns[index].headline = Self.headline(verdict)
            turns[index].facts = Array(relevant.filter { $0.change != .unknown }.prefix(3))
            turns[index].care = Self.care(topic, verdict: verdict)
        }
        turns[index].answer = words ?? Self.fixedAnswer(topic)
    }

    func dismissDanger() { danger = nil }

    // MARK: The language model

    /// Nil without a model, when it fails, and when its answer is not fit to show.
    private func generate(_ message: String, facts: [BodyFact]) async -> String? {
        if session == nil {
            session = TalkEngine.makeSession(facts: facts)
            sessionTurns = 0
        }
        guard let current = session else { return nil }
        var reply = await Self.ask(current, message)
        if reply == nil, sessionTurns > 0, let fresh = TalkEngine.makeSession(facts: facts) {
            // Most likely the conversation outgrew the model: start over.
            session = fresh
            sessionTurns = 0
            reply = await Self.ask(fresh, message)
        }
        guard let reply else {
            session = nil
            return nil
        }
        let written = turns.map(\.question).joined(separator: " ")
        guard ReplyCheck.isAcceptable(reply, allowingNumbersFrom: written) else {
            // The refused answer must not colour the next one.
            session = nil
            return nil
        }
        sessionTurns += 1
        return reply.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// The answer, or nil after an error or too long a wait.
    private static func ask(_ session: TalkAnswering, _ message: String) async -> String? {
        await withTaskGroup(of: String?.self) { group in
            group.addTask { try? await session.answer(message) }
            group.addTask {
                try? await Task.sleep(for: patience)
                return nil
            }
            let first = await group.next() ?? nil
            group.cancelAll()
            return first
        }
    }

    // MARK: Fixed words

    private static func headline(_ verdict: BodyFacts.Verdict) -> String {
        switch verdict {
        case .noData: tr("I don’t have readings to compare yet")
        case .asUsual: tr("Your body looks about the same as usual")
        case .oneThing: tr("One thing is different than usual")
        case .strained: tr("Your body is working harder than usual")
        }
    }

    private static func fixedAnswer(_ topic: TalkTopic) -> String {
        switch topic {
        case .sick: tr("Skip exercise today, drink plenty of water, and go to bed early. I can’t check for a fever, so please use a thermometer.")
        case .heart: tr("Exercise, coffee, nerves, or a short night can all speed up your heart. Sit down for a few minutes, then check again.")
        case .sleep: tr("Take it easy today, skip the afternoon coffee, and go to bed early tonight.")
        case .stress: tr("Put down what you’re doing and breathe slowly with me for a minute. If something can wait today, let it wait.")
        case .other: tr("I didn’t quite get that. Tell me what feels wrong, or how you slept.")
        }
    }

    /// When to see a doctor. Always the app's own words, never the model's.
    private static func care(_ topic: TalkTopic, verdict: BodyFacts.Verdict) -> String? {
        switch topic {
        case .sick:
            let doctor = tr("If a high fever doesn’t come down, or you keep feeling worse, see a doctor.")
            guard verdict == .asUsual || verdict == .noData else { return doctor }
            return tr("Trust how you feel over my numbers.") + " " + doctor
        case .heart: return tr("If it stays fast while you’re resting, or you feel dizzy, see a doctor.")
        case .sleep: return tr("If you keep sleeping badly for weeks, see a doctor.")
        case .stress: return tr("If this goes on for days, talk to someone you trust or see a doctor.")
        case .other: return nil
        }
    }
}
