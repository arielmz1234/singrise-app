import XCTest

@MainActor
class SingriseUITest: XCTestCase {
    let app = XCUIApplication()
    let phone = XCUIApplication(bundleIdentifier: "com.apple.springboard")

    override func setUp() async throws { continueAfterFailure = false }

    func shot(_ name: String) {
        let a = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        a.name = name
        a.lifetime = .keepAlways
        add(a)
    }

    func start(_ options: String...) {
        app.launchArguments = options
        app.launch()
    }

    /// Goes through the app's own permissions screen.
    func allowEverything() {
        let setup = app.buttons["setup"]
        guard setup.waitForExistence(timeout: 5) else { return }
        setup.tap()
        XCTAssert(app.buttons["allow"].waitForExistence(timeout: 5))
        shot("setup")
        app.buttons["allow"].tap()
        for _ in 0..<5 {
            let yes = phone.alerts.buttons.matching(NSPredicate(format: "label IN {'Allow', 'OK'}")).firstMatch
            guard yes.waitForExistence(timeout: 6) else { break }
            yes.tap()
            sleep(1)
        }
    }
}

final class LooksTests: SingriseUITest {
    func testScreens() {
        start("-fresh", "-demo")
        XCTAssert(app.buttons["new-alarm"].waitForExistence(timeout: 20))
        shot("home")
        app.buttons["new-alarm"].tap()
        XCTAssert(app.buttons["save-alarm"].waitForExistence(timeout: 5))
        shot("alarm")
        let wheels = app.pickerWheels
        wheels.element(boundBy: 0).adjust(toPickerWheelValue: "11")
        wheels.element(boundBy: 1).adjust(toPickerWheelValue: "45")
        if wheels.count > 2 { wheels.element(boundBy: 2).adjust(toPickerWheelValue: "PM") }
        sleep(1)
        shot("alarm-night")
        XCTAssert((wheels.element(boundBy: 0).value as? String ?? "").hasPrefix("11"), "The hour jumped back")
        XCTAssert((wheels.element(boundBy: 1).value as? String ?? "").hasPrefix("45"), "The minutes jumped back")
        app.buttons["Cancel"].tap()
        XCTAssertFalse(app.buttons["allow"].waitForExistence(timeout: 2), "Cancel must not ask for permissions")
        app.buttons["songs"].tap()
        XCTAssert(app.buttons["add-song"].waitForExistence(timeout: 5))
        shot("songs")
        // The home screen behind the list shows the same name.
        let song = app.staticTexts.matching(identifier: "When the Saints Go Marching In").allElementsBoundByIndex.first { $0.isHittable }
        XCTAssertNotNil(song)
        song?.tap()
        XCTAssert(app.buttons["try-song"].waitForExistence(timeout: 5))
        shot("song")
    }

    func testEmptyHome() {
        start("-fresh")
        XCTAssert(app.buttons["new-alarm"].waitForExistence(timeout: 20))
        shot("home-empty")
        start("-fresh", "-night")
        XCTAssert(app.buttons["new-alarm"].waitForExistence(timeout: 20))
        shot("home-night")
    }

    func testPracticeEndsWhenSung() {
        start("-fresh", "-fake-singer")
        XCTAssert(app.buttons["new-alarm"].waitForExistence(timeout: 20))
        app.buttons["new-alarm"].tap()
        let practice = app.buttons["practice"]
        XCTAssert(practice.waitForExistence(timeout: 5))
        practice.tap()
        XCTAssert(app.buttons["sing-now"].waitForExistence(timeout: 5))
        sleep(2)
        shot("sing-song")
        app.buttons["sing-now"].tap()
        sleep(1)
        shot("sing-countdown")
        XCTAssert(app.descendants(matching: .any)["your-turn"].waitForExistence(timeout: 8))
        sleep(4)
        shot("sing-turn")
        XCTAssert(app.staticTexts["Getting your video ready"].waitForExistence(timeout: 40))
        shot("sing-won")
        XCTAssert(app.buttons["done"].waitForExistence(timeout: 15))
        XCTAssert(app.buttons["share"].exists, "It didn't offer to share the video")
        sleep(1)
        shot("sing-share")
        // The edge of the circle, not only the picture in the middle.
        XCTAssertEqual(app.buttons["sound"].label, "Sound on")
        app.buttons["sound"].coordinate(withNormalizedOffset: CGVector(dx: 0.12, dy: 0.5)).tap()
        sleep(1)
        XCTAssertEqual(app.buttons["sound"].label, "Sound off", "The sound button didn't take the tap")
        shot("sing-share-loud")
        shareMenuOffersAVideo("share-sheet-first")
        let close = app.buttons.matching(NSPredicate(format: "label IN {'Close', 'close'}")).allElementsBoundByIndex.last
        if let close, close.isHittable { close.tap() } else { app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.08)).tap() }
        sleep(2)
        shareMenuOffersAVideo("share-sheet-second")
        app.terminate()
    }

    private func shareMenuOffersAVideo(_ name: String) {
        // The buttons wait until the screen has slid in.
        sleep(2)
        app.buttons["share"].tap()
        let save = app.descendants(matching: .any).matching(NSPredicate(format: "label == 'Save Video'")).firstMatch
        let offered = save.waitForExistence(timeout: 25)
        shot(name)
        XCTAssert(offered, "The share menu didn't offer to save it as a video")
    }

    /// In the dark, and with a last line the phone never understands.
    func testHebrewSongAndSharing() {
        start("-fresh", "-fake-singer", "-dark", "-mumble")
        XCTAssert(app.buttons["songs"].waitForExistence(timeout: 20))
        app.buttons["songs"].tap()
        let song = app.staticTexts["עמק הפרחים"].firstMatch
        XCTAssert(song.waitForExistence(timeout: 5))
        for _ in 0..<3 where !song.isHittable { app.swipeUp() }
        song.tap()
        XCTAssert(app.buttons["try-song"].waitForExistence(timeout: 5))
        shot("hebrew-song")
        app.buttons["pick-lines"].tap()
        sleep(1)
        shot("hebrew-lines")
        app.buttons["try-song"].tap()
        XCTAssert(app.buttons["sing-now"].waitForExistence(timeout: 5))
        XCTAssert(app.descendants(matching: .any)["too-dark"].exists, "It didn't say the room is dark")
        shot("hebrew-dark")
        app.buttons["sing-now"].tap()
        XCTAssert(app.descendants(matching: .any)["your-turn"].waitForExistence(timeout: 8))
        sleep(3)
        shot("hebrew-turn")
        XCTAssert(app.buttons["share"].waitForExistence(timeout: 40))
        shareMenuOffersAVideo("share-sheet")
    }
}

/// Real alarms. About 26 seconds after a ring the simulator's home screen crashes in Apple's own alarm
/// sound code, so these stay in the app, act fast and never ask the home screen anything after a ring.
/// tools/check_rings.py then checks the phone's log for what iOS really rang.
final class RingTests: SingriseUITest {
    private func waitForTheRing(_ options: String...) {
        start("-fresh", "-demo")
        XCTAssert(app.buttons["new-alarm"].waitForExistence(timeout: 20))
        allowEverything()
        app.terminate()
        app.launchArguments = ["-fresh", "-ring-soon"] + options
        app.launch()
        XCTAssert(app.buttons["new-alarm"].waitForExistence(timeout: 20))
        shot("ring-armed")
        XCTAssert(app.buttons["sing-now"].waitForExistence(timeout: 110), "The singing screen didn't open")
    }

    func testRingsThenSingingStopsItForGood() {
        waitForTheRing("-fake-singer")
        app.buttons["sing-now"].tap()
        XCTAssert(app.buttons["done"].waitForExistence(timeout: 60), "Singing didn't stop the alarm")
        shot("ring-won")
        // Two follow-ups would have rung by now.
        sleep(260)
    }

    func testLeavingWithoutSingingRingsAgain() {
        waitForTheRing()
        // Killing the app is the worst someone can do.
        app.terminate()
        // Opened again as anyone would, with its alarms as they were.
        app.launchArguments = []
        sleep(128)
        app.activate()
        XCTAssert(app.buttons["sing-now"].waitForExistence(timeout: 15), "Opening the app by hand must also ask for the song")
    }
}
