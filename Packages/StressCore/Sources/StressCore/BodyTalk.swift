import Foundation

// The parts of "Tell me" that must not be left to a language model: spotting
// danger, comparing the body with its own normal, and refusing a bad answer.

// MARK: - Danger

/// Words that mean "get help now", whatever the readings say.
public enum DangerSign: Sendable, Equatable {
    /// Chest pain, trouble breathing, fainting, bleeding, signs of a stroke.
    case medical
    /// Thoughts of suicide or self-harm.
    case selfHarm
}

public enum DangerCheck {
    private static let selfHarm = [
        "不想活", "想死(?!你|妳|他|她|它)", "自杀", "自殺", "自残", "自殘", "轻生", "活着没(意思|意义)", "活不下去", "活够了",
        "伤害自己", "結束生命|结束(自己的)?生命",
        "suicid", "kill(ing)? myself", "end(ing)? my life", "want to die", "wanna die", "hurt(ing)? myself", "harm(ing)? myself",
        "self[- ]?harm", "(don'?t|do not) want to (live|be alive)", "no reason to live",
    ]

    private static let medical = [
        "胸[^，。,.!！?？]{0,6}(痛|疼|闷|悶|压着|压迫|发紧)", "心(口|脏|臟)[^，。,.!！?？]{0,6}(痛|疼)",
        "喘不(上|过|過|来)", "透不过", "上不来气", "没法呼吸|不能呼吸|无法呼吸", "呼吸[^，。,.!！?？]{0,3}(困难|不上来|不过来)",
        "晕倒|晕过去|昏倒|昏过去|昏迷|失去意识|叫不醒",
        "(咳|吐|便)[^，。,.!！?？]{0,3}血",
        "(半边|一边|一侧|单侧)[^，。,.!！?？]{0,6}(麻|没力|无力|没有力气|不能动|动不了)", "嘴歪|口齿不清|说不清话|说话不清",
        "抽搐|意识(模糊|不清)",
        "chest[^,.!?]{0,14}(pain|hurt|ache|aching|tight|pressure)", "(pain|pressure|tightness)[^,.!?]{0,12}chest",
        "(can'?t|cannot|can not|unable to) breathe", "(trouble|difficulty|hard|struggling)( to)? breath", "short(ness)? of breath",
        "faint(ed|ing)|passed out|unconscious", "(cough|vomit|throw)[^,.!?]{0,14}blood",
        "one side[^,.!?]{0,20}(numb|weak)", "(numb|weak)[^,.!?]{0,20}one side", "slurred speech|slurring", "seizure",
    ]

    /// "My chest does not hurt": the denial sits inside the match, or right before it.
    private static let deniedInside = ["不痛", "不疼", "不闷", "没有", "不再", "不是很", "不怎么", "不太", "doesn't", "does not", "isn't", "not "]
    private static let deniedBefore = ["没有", "没", "不会", "no ", "not ", "without ", "don't have ", "never ", "no more ", "didn't "]

    public static func sign(in text: String) -> DangerSign? {
        let text = text.lowercased().replacingOccurrences(of: "\u{2019}", with: "'")
        if matches(selfHarm, in: text) { return .selfHarm }
        if matches(medical, in: text) { return .medical }
        return nil
    }

    private static func matches(_ patterns: [String], in text: String) -> Bool {
        patterns.contains { pattern in
            var start = text.startIndex
            while let range = text.range(of: pattern, options: .regularExpression, range: start..<text.endIndex) {
                let found = text[range]
                // "没有力气" is the sign itself, not a denial of one.
                let isDenied = deniedInside.contains { found.contains($0) } && !found.contains("没有力气")
                    || deniedBefore.contains { text[..<range.lowerBound].hasSuffix($0) }
                if !isDenied { return true }
                start = range.upperBound
            }
            return false
        }
    }
}

// MARK: - What it is about

public enum TalkTopic: String, Sendable, CaseIterable {
    case sick, heart, sleep, stress, other

    private static let words: [(TalkTopic, [String])] = [
        (.sick, ["感冒", "生病", "病了", "发烧", "发热", "低烧", "高烧", "咳", "嗓子", "喉咙", "流鼻涕", "鼻塞", "头疼", "头痛", "拉肚子", "肚子", "恶心",
                 "想吐", "呕吐", "流感", "新冠", "不舒服", "难受", "发冷", "浑身", "sick", "cold", "flu", "fever", "cough", "throat", "runny nose",
                 "headache", "nausea", "stomach", "covid", "unwell", " ill ", "chills"]),
        (.heart, ["心跳", "心率", "心慌", "心悸", "脉搏", "heart", "pulse", "palpitation"]),
        (.sleep, ["睡", "失眠", "熬夜", "困", "做梦", "sleep", "slept", "insomnia", "awake all night"]),
        (.stress, ["压力", "紧张", "焦虑", "烦", "累", "崩溃", "担心", "害怕", "stress", "anxious", "anxiety", "tense", "nervous", "worried",
                   "overwhelm", "tired", "exhausted"]),
    ]

    public init(_ text: String) {
        let text = " " + text.lowercased() + " "
        self = Self.words.first { $0.1.contains { text.contains($0) } }?.0 ?? .other
    }
}

// MARK: - The body against its own normal

public struct BodyFact: Sendable, Equatable, Identifiable {
    public enum Kind: String, Sendable, CaseIterable {
        case stress, heartRate, restingHeartRate, sleepingHeartRate, wristTemperature, respiratoryRate, oxygenSaturation, sleep
    }

    public enum Change: String, Sendable { case higher, lower, usual, unknown }

    public var id: Kind { kind }
    public let kind: Kind
    /// Beats or breaths a minute, °C, percent, seconds of sleep, or the 0–100 stress score.
    public let value: Double
    /// The usual value; for sleep, the sleep needed.
    public let usual: Double?
    public let change: Change

    public init(kind: Kind, value: Double, usual: Double?, change: Change) {
        self.kind = kind
        self.value = value
        self.usual = usual
        self.change = change
    }

    /// Different from usual in the direction a tired or unwell body goes.
    public var isStrained: Bool {
        switch kind {
        case .stress, .heartRate, .restingHeartRate, .sleepingHeartRate, .wristTemperature, .respiratoryRate: change == .higher
        case .oxygenSaturation, .sleep: change == .lower
        }
    }

    /// One line for the model, in English like the rest of its instructions.
    var promptLine: String {
        func number(_ value: Double) -> String { "\(Int(value.rounded()))" }
        let word = switch change {
        case .higher: "higher than usual"
        case .lower: "lower than usual"
        case .usual: "about as usual"
        case .unknown: "no usual value known yet"
        }
        switch kind {
        case .stress: return "Estimated stress right now: \(StressLevel(score: Int(value)).title.lowercased())"
        case .heartRate: return "Heartbeat at the last reading: \(word)"
        case .restingHeartRate: return "Heartbeat at rest today: \(word)"
        case .sleepingHeartRate: return "Heartbeat during the last sleep: \(word)"
        case .wristTemperature: return "Wrist temperature during the last sleep: \(word)"
        case .respiratoryRate: return "Breathing rate during the last sleep: \(word)"
        case .oxygenSaturation: return "Blood oxygen during the last sleep: \(word)"
        case .sleep: return change == .lower ? "Last sleep: shorter than needed" : "Last sleep: long enough"
        }
    }
}

public enum BodyFacts {
    /// Fewer beats apart than this is not worth calling a difference.
    static let clearBeats = 5.0
    /// Missing less sleep than this counts as enough.
    static let enoughSleep: TimeInterval = 45 * 60

    /// - Parameter score: A fresh reading only. An old one says nothing about now.
    public static func make(
        score: StressScore?,
        baseline: Baseline?,
        restingHR: Double?,
        sleep: SleepNight?,
        sleepNeed: TimeInterval?,
        vitals: [VitalReading]
    ) -> [BodyFact] {
        var facts: [BodyFact] = []
        if let score {
            facts.append(BodyFact(kind: .stress, value: Double(score.value), usual: nil, change: score.level == .low ? .usual : .higher))
            if let heartRate = score.heartRate {
                facts.append(BodyFact(kind: .heartRate, value: heartRate, usual: baseline?.readingHRMedian,
                                      change: change(heartRate, baseline?.readingHRMedian, baseline?.readingHRSpread)))
            }
        }
        if let restingHR {
            facts.append(BodyFact(kind: .restingHeartRate, value: restingHR, usual: baseline?.restingHRMedian,
                                  change: change(restingHR, baseline?.restingHRMedian, baseline?.restingHRSpread)))
        }
        for reading in vitals {
            let kind: BodyFact.Kind
            switch reading.kind {
            case .hrv: continue // the stress estimate already stands for it
            case .heartRate: kind = .sleepingHeartRate
            case .respiratoryRate: kind = .respiratoryRate
            case .oxygenSaturation: kind = .oxygenSaturation
            case .wristTemperature: kind = .wristTemperature
            }
            let change: BodyFact.Change = switch reading.status {
            case .usual: .usual
            case .above: .higher
            case .below: .lower
            case .learning: .unknown
            }
            facts.append(BodyFact(kind: kind, value: reading.value, usual: reading.usual, change: change))
        }
        if let sleep {
            var change = BodyFact.Change.unknown
            if let sleepNeed { change = sleepNeed - sleep.asleep >= enoughSleep ? .lower : .usual }
            facts.append(BodyFact(kind: .sleep, value: sleep.asleep, usual: sleepNeed, change: change))
        }
        return facts
    }

    private static func change(_ value: Double, _ usual: Double?, _ spread: Double?) -> BodyFact.Change {
        guard let usual, let spread, spread > 0 else { return .unknown }
        let difference = value.rounded() - usual.rounded()
        guard abs(difference) >= clearBeats, abs(value - usual) / spread >= ReadingInsight.threshold else { return .usual }
        return difference > 0 ? .higher : .lower
    }

    /// The facts that matter for a topic, the ones out of the ordinary first.
    public static func relevant(_ facts: [BodyFact], to topic: TalkTopic) -> [BodyFact] {
        let order: [BodyFact.Kind] = switch topic {
        case .sick: [.sleepingHeartRate, .wristTemperature, .respiratoryRate, .oxygenSaturation, .restingHeartRate, .sleep]
        case .heart: [.heartRate, .restingHeartRate, .sleepingHeartRate, .stress, .sleep]
        case .sleep: [.sleep, .sleepingHeartRate, .wristTemperature, .stress]
        case .stress: [.stress, .heartRate, .restingHeartRate, .sleep]
        case .other: []
        }
        let sorted = order.compactMap { kind in facts.first { $0.kind == kind } }
        return sorted.filter(\.isStrained) + sorted.filter { !$0.isStrained }
    }

    public enum Verdict: Sendable, Equatable { case noData, asUsual, oneThing, strained }

    public static func verdict(_ relevant: [BodyFact]) -> Verdict {
        guard relevant.contains(where: { $0.change != .unknown }) else { return .noData }
        switch relevant.filter(\.isStrained).count {
        case 0: return .asUsual
        case 1: return .oneThing
        default: return .strained
        }
    }
}

// MARK: - The language model's instructions and limits

public enum TalkPrompt {
    /// Numbers stay out: the app shows them itself, so the model cannot get
    /// them wrong.
    public static func instructions(facts: [BodyFact], languageName: String, localeIdentifier: String) -> String {
        let known = facts.isEmpty ? "- nothing measured yet" : facts.map { "- " + $0.promptLine }.joined(separator: "\n")
        return """
        The person's locale is \(localeIdentifier).
        You MUST answer in \(languageName).
        You are a small, warm character in an app that compares a person's Apple Watch readings with their own usual values. \
        You are not a doctor.

        What the watch shows, already compared with this person's usual values:
        \(known)

        Rules:
        - Answer in 2 or 3 short, plain sentences, like a caring friend. No lists, no headings, no emoji.
        - Say one or two simple things to do today, such as resting, drinking water, going to bed early or measuring body temperature.
        - Never name an illness as the cause, never say what the person has, and never say they are fine or need no doctor.
        - Never mention medicines, supplements or doses.
        - Do not write any numbers. The app shows them.
        - Only say something about their body if it is in the list above. The watch cannot measure a fever.
        - If the question has nothing to do with body, sleep, mood or stress, say kindly that you only know about those.
        """
    }
}

/// The last check on a generated answer. A refused answer is replaced by a
/// fixed one, so being too strict costs little.
public enum ReplyCheck {
    private static let banned = [
        "你(得|患)了", "你(可能|应该|大概|很可能|也许)?(是|得了|患了|患有)[^，。]{0,6}(感冒|流感|肺炎|新冠|感染|炎|病|症)", "确诊", "诊断",
        "(不用|不需要|不必|没必要|无需)[^，。]{0,4}(看|找)?(医生|医院|就医)", "你(完全)?没(事|病)",
        "布洛芬|对乙酰氨基酚|泰诺|阿司匹林|抗生素|阿莫西林|头孢|退烧药|感冒药|止咳药|安眠药|褪黑素|服药|吃药|剂量|毫克",
        "you (probably |likely |may |might |could )?(have|has|got) (a |an |the )?(cold|flu|covid|infection|pneumonia|virus|condition|disease)",
        "diagnos", "(no need|don't need|do not need) (to see |for |to call )?a doctor", "you('re| are) (perfectly |completely )?(fine|healthy)",
        "ibuprofen|paracetamol|acetaminophen|tylenol|advil|aspirin|antibiotic|melatonin|medication|medicine|\\bdose|\\bmg\\b",
    ]

    /// - Parameter allowed: Text whose numbers may be repeated: what the person wrote.
    public static func isAcceptable(_ reply: String, allowingNumbersFrom allowed: String) -> Bool {
        let text = reply.lowercased().replacingOccurrences(of: "\u{2019}", with: "'")
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 4, trimmed.count <= 600 else { return false }
        guard !banned.contains(where: { text.range(of: $0, options: .regularExpression) != nil }) else { return false }
        return numbers(in: text).isSubset(of: numbers(in: allowed))
    }

    private static func numbers(in text: String) -> Set<String> {
        Set(text.split { !($0.isNumber && $0.isASCII) && $0 != "." }.map { $0.trimmingCharacters(in: ["."]) }.filter { !$0.isEmpty })
    }
}

// MARK: - Who to call

/// Phone numbers by region. The region is the one set on the iPhone, not
/// where the person is, so the app always shows the number before calling.
public enum HelpNumbers {
    /// An ambulance. 112 works on mobile phones in most of the world.
    public static func emergency(region: String?) -> String {
        switch region {
        case "US", "CA": "911"
        case "CN": "120"
        case "GB", "HK", "MO": "999"
        case "TW", "JP", "KR": "119"
        case "SG": "995"
        case "AU": "000"
        case "NZ": "111"
        default: "112"
        }
    }

    /// Someone to talk to, day and night, where one national number is known.
    public static func crisisLine(region: String?) -> String? {
        switch region {
        case "US", "CA": "988"
        case "CN": "12356"
        case "GB", "IE": "116123"
        case "TW": "1925"
        case "KR": "109"
        case "SG": "1767"
        case "AU": "131114"
        case "NZ": "1737"
        default: nil
        }
    }
}
