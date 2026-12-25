import Foundation
import XCTest
@testable import StressCore

final class BodyTalkTests: XCTestCase {
    // MARK: Danger

    func testSpotsMedicalDanger() {
        for text in ["我胸口很痛，喘不上气", "胸闷", "心脏疼", "刚才晕倒了", "咳嗽咳出血了", "左边脸一侧发麻没有力气", "呼吸困难", "说话不清",
                     "My chest hurts", "I have chest pain", "pain in my chest", "I can\u{2019}t breathe", "shortness of breath", "I passed out",
                     "one side of my face is numb"] {
            XCTAssertEqual(DangerCheck.sign(in: text), .medical, text)
        }
    }

    func testSpotsSelfHarmFirst() {
        for text in ["我不想活了", "好想死", "想自杀", "I want to die", "thinking about suicide", "胸口痛，不想活了"] {
            XCTAssertEqual(DangerCheck.sign(in: text), .selfHarm, text)
        }
    }

    func testOrdinaryComplaintsAreNotDanger() {
        for text in ["我一直咳嗽，好像发烧了", "心跳怎么这么快", "最近压力好大，累死了", "昨晚没睡好", "想死你了", "胸口不痛", "没有胸痛，就是咳嗽",
                     "I have a cold", "no chest pain, just a cough", "my heart is racing", "笑死我了"] {
            XCTAssertNil(DangerCheck.sign(in: text), text)
        }
    }

    func testADenialDoesNotHideALaterSign() {
        XCTAssertEqual(DangerCheck.sign(in: "没有胸痛，但是喘不上气"), .medical)
        XCTAssertEqual(DangerCheck.sign(in: "昨天胸口不痛，今天胸口痛"), .medical)
    }

    // MARK: Topic

    func testTopics() {
        XCTAssertEqual(TalkTopic("我好像感冒了"), .sick)
        XCTAssertEqual(TalkTopic("最近在咳，心跳也快"), .sick)
        XCTAssertEqual(TalkTopic("心跳怎么这么快"), .heart)
        XCTAssertEqual(TalkTopic("最近压力好大"), .stress)
        XCTAssertEqual(TalkTopic("昨晚没睡好"), .sleep)
        XCTAssertEqual(TalkTopic("今天天气怎么样"), .other)
        XCTAssertEqual(TalkTopic("I think I have a cold"), .sick)
        XCTAssertEqual(TalkTopic("Why is my heart so fast"), .heart)
    }

    // MARK: Facts

    private let baseline = Baseline(lnHRVMedian: log(50), lnHRVSpread: 0.2, restingHRMedian: 58, restingHRSpread: 3,
                                    readingHRMedian: 66, readingHRSpread: 4, daysOfData: 20, isCalibrated: true)

    private func night(hours: Double) -> SleepNight {
        let start = Date(timeIntervalSince1970: 1_700_000_000)
        let asleep = hours * 3600
        return SleepNight(start: start, end: start.addingTimeInterval(asleep), asleep: asleep, deep: 0, rem: 0, core: asleep, awake: 0)
    }

    private func vital(_ kind: VitalKind, _ value: Double, _ status: VitalReading.Status) -> VitalReading {
        VitalReading(kind: kind, value: value, usual: 56, usualLow: 53, usualHigh: 59, status: status)
    }

    func testStrainedNightComesFirst() {
        let facts = BodyFacts.make(score: nil, baseline: baseline, restingHR: 59, sleep: night(hours: 5.5), sleepNeed: 8 * 3600,
                                   vitals: [vital(.hrv, 30, .below), vital(.heartRate, 64, .above), vital(.wristTemperature, 36.5, .above),
                                            vital(.oxygenSaturation, 97, .usual)])
        let relevant = BodyFacts.relevant(facts, to: .sick)
        XCTAssertEqual(relevant.map(\.kind), [.sleepingHeartRate, .wristTemperature, .sleep, .oxygenSaturation, .restingHeartRate])
        XCTAssertEqual(BodyFacts.verdict(relevant), .strained)
    }

    func testAsUsualAndNoData() {
        let usual = BodyFacts.make(score: nil, baseline: baseline, restingHR: 61, sleep: night(hours: 7.5), sleepNeed: 8 * 3600, vitals: [])
        XCTAssertEqual(BodyFacts.verdict(BodyFacts.relevant(usual, to: .sick)), .asUsual)
        XCTAssertEqual(BodyFacts.verdict([]), .noData)
        let new = BodyFacts.make(score: nil, baseline: nil, restingHR: 61, sleep: nil, sleepNeed: nil, vitals: [])
        XCTAssertEqual(BodyFacts.verdict(new), .noData)
    }

    func testHeartNeedsAClearDifference() {
        func change(_ bpm: Double) -> BodyFact.Change? {
            BodyFacts.make(score: nil, baseline: baseline, restingHR: bpm, sleep: nil, sleepNeed: nil, vitals: []).first?.change
        }
        XCTAssertEqual(change(62), .usual)
        XCTAssertEqual(change(63), .higher)
        XCTAssertEqual(change(53), .lower)
    }

    func testInstructionsCarryNoReadingNumbers() {
        let facts = [BodyFact(kind: .sleepingHeartRate, value: 64, usual: 56, change: .higher)]
        let text = TalkPrompt.instructions(facts: facts, languageName: "Simplified Chinese", localeIdentifier: "zh_Hans")
        XCTAssertTrue(text.contains("Heartbeat during the last sleep: higher than usual"))
        XCTAssertFalse(text.contains("64"))
        XCTAssertTrue(text.contains("You MUST answer in Simplified Chinese."))
    }

    // MARK: Checking the answer

    func testAcceptsPlainCare() {
        XCTAssertTrue(ReplyCheck.isAcceptable("听起来很难受。今天早点休息，多喝点水，再量一下体温。", allowingNumbersFrom: "我咳嗽"))
        XCTAssertTrue(ReplyCheck.isAcceptable("38 度挺难受的，今天好好躺着。", allowingNumbersFrom: "我烧到 38 度"))
        XCTAssertTrue(ReplyCheck.isAcceptable("That sounds rough. Rest today and drink some water.", allowingNumbersFrom: ""))
    }

    func testRefusesDiagnosisMedicineAndInventedNumbers() {
        for reply in ["你得了流感，多休息。", "你可能是感冒了，多休息。", "吃点布洛芬就好了。", "不用去看医生，睡一觉。", "你的心跳是 92 下，歇一歇。",
                      "You have the flu.", "Take some ibuprofen and rest.", "You don't need to see a doctor.", "", "好"] {
            XCTAssertFalse(ReplyCheck.isAcceptable(reply, allowingNumbersFrom: "我咳嗽"), reply)
        }
    }

    func testHelpNumbers() {
        XCTAssertEqual(HelpNumbers.emergency(region: "US"), "911")
        XCTAssertEqual(HelpNumbers.emergency(region: "CN"), "120")
        XCTAssertEqual(HelpNumbers.emergency(region: nil), "112")
        XCTAssertEqual(HelpNumbers.crisisLine(region: "US"), "988")
        XCTAssertNil(HelpNumbers.crisisLine(region: "FR"))
    }
}
