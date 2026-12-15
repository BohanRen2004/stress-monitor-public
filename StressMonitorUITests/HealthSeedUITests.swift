import XCTest

/// Runs the hidden diagnostics mode against the Simulator's real HealthKit
/// store: launches the app with `-seedHealth YES` (see HealthSeed.swift),
/// taps through the Health permission sheet, waits for the seed to finish and
/// then opens the diagnostics screens with the recorded data. The workflow
/// collects Documents/seed from the app container afterwards and checks it
/// with scripts/verify_seed.py.
final class HealthSeedUITests: XCTestCase {
    private var app: XCUIApplication!
    private let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")

    override func setUp() {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments = ["-seedHealth", "YES", "-tab", "settings", "-diagnostics", "YES"]
    }

    func testSeedHealthAndRecordDiagnostics() {
        app.launch()

        let status = app.staticTexts["seedStatus"]
        let deadline = Date().addingTimeInterval(300)
        var last = "(banner never appeared)"
        while Date() < deadline {
            answerHealthSheet()
            if status.exists { last = status.label }
            if last.hasPrefix("seed: done") || last.hasPrefix("seed: failed") { break }
            sleep(1)
        }
        save(screenshot: "iphone-real-0-seeded")
        XCTAssertTrue(last.hasPrefix("seed: done"), "seeding did not finish: \(last)")

        // Diagnostics was opened by -diagnostics YES; a refresh shows the recorded data.
        let refresh = app.buttons["diagnosticsRefresh"]
        XCTAssertTrue(refresh.waitForExistence(timeout: 10), "diagnostics screen not open")
        refresh.tap()
        sleep(5)
        save(screenshot: "iphone-real-1-top")
        app.swipeUp()
        save(screenshot: "iphone-real-2-latency")
        app.swipeUp()
        save(screenshot: "iphone-real-3-permissions")

        // Rows of a Form only exist in the accessibility tree once scrolled into view.
        let rawLink = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Raw samples ('")).firstMatch
        for _ in 0..<6 where !rawLink.exists {
            app.swipeUp()
        }
        XCTAssertTrue(rawLink.waitForExistence(timeout: 10), "raw samples link not found")
        XCTAssertNotEqual(rawLink.label, "Raw samples (0)", "no samples were recorded")

        rawLink.tap()
        sleep(2)
        save(screenshot: "iphone-real-4-raw")
        app.navigationBars.buttons.element(boundBy: 0).tap()

        let callbacks = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Observer callbacks ('")).firstMatch
        XCTAssertTrue(callbacks.waitForExistence(timeout: 10))
        callbacks.tap()
        sleep(2)
        save(screenshot: "iphone-real-5-callbacks")
    }

    /// The Health permission sheet: "Turn On All", then "Allow". It is hosted
    /// by the app, but springboard is checked too in case iOS moves it.
    /// The Health permission sheet is shown by a system service, not the app.
    /// Its wording moves between iOS versions, so match several labels, and
    /// if nothing matched for a while, print what is on screen once so the
    /// next run's log shows the real labels.
    private lazy var healthHosts: [XCUIApplication] = [
        app!, springboard, XCUIApplication(bundleIdentifier: "com.apple.HealthPrivacyService"),
    ]
    private var sheetPolls = 0
    private var dumpedSheet = false

    private func answerHealthSheet() {
        var tapped = false
        for host in healthHosts {
            let turnOn = host.descendants(matching: .any)
                .matching(NSPredicate(format: "label IN {'Turn On All', 'Allow All', 'All Categories On', 'Turn All Categories On'}"))
                .firstMatch
            if turnOn.exists, turnOn.isHittable {
                turnOn.tap()
                tapped = true
                sleep(1)
            }
            let allow = host.buttons
                .matching(NSPredicate(format: "label IN {'Allow', 'Done', 'Continue', 'Next'}"))
                .firstMatch
            if allow.exists, allow.isHittable, allow.isEnabled {
                allow.tap()
                tapped = true
                sleep(1)
            }
        }
        sheetPolls = tapped ? 0 : sheetPolls + 1
        if sheetPolls == 10, !dumpedSheet {
            dumpedSheet = true
            for host in healthHosts {
                print("HEALTH-SHEET-DUMP \(host.description):\n\(host.debugDescription)")
            }
        }
    }

    /// Saves a PNG where the workflow can pick it up (TEST_RUNNER_SEED_OUTPUT),
    /// and attaches it to the test result either way.
    private func save(screenshot name: String) {
        let shot = XCUIScreen.main.screenshot()
        let attachment = XCTAttachment(screenshot: shot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
        guard let folder = ProcessInfo.processInfo.environment["SEED_OUTPUT"] else { return }
        let url = URL(fileURLWithPath: folder, isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        try? shot.pngRepresentation.write(to: url.appendingPathComponent("\(name).png"))
    }
}
