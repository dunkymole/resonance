import XCTest

final class OvernightUITests: XCTestCase {
    @MainActor func testUnratedSavedPaceWithoutStrap() {
        #if DEBUG && targetEnvironment(simulator)
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-inhale","3","-exhale","7"]
        app.launchEnvironment["CALIBRATION_UI_TEST"] = """
        {"started":"2026-01-01T12:00:00Z","ratings":{},"stages":[
          {"rate":6,"pattern":[4,0,6,0],"outcome":"completed","analysis":{"eligible":true,"amplitude":4,"concentration":0.4,"coverage":1}},
          {"rate":5,"pattern":[4.8,0,7.2,0],"outcome":"completed","analysis":{"eligible":true,"amplitude":6,"concentration":0.6,"coverage":1}}
        ]}
        """
        app.launch()
        func tap(_ label: String) {
            let button = app.buttons[label]
            XCTAssertTrue(button.waitForExistence(timeout: 5))
            for _ in 0..<3 where !button.isHittable { app.swipeUp() }
            button.tap()
        }
        tap("Calibrated")
        let dial = app.descendants(matching:.any)["splitDial"].firstMatch
        XCTAssertTrue(dial.waitForExistence(timeout:5))
        XCTAssertEqual(dial.label,"Inhale and exhale ratio")
        XCTAssertTrue(app.staticTexts["Locked · 5 breaths/min"].exists)
        XCTAssertTrue(app.staticTexts["4.8 s in · 7.2 s out"].exists)
        XCTAssertTrue(app.buttons["Start practice"].isHittable)
        XCTAssertTrue(app.buttons["Preview one breath"].isHittable)
        XCTAssertFalse(app.buttons["Recheck pace with this split"].exists)
        tap("Increase inhale by one point")
        XCTAssertEqual(dial.value as? String,"41 percent in, 59 percent out")
        tap("Decrease inhale by one point")
        XCTAssertEqual(dial.value as? String,"40 percent in, 60 percent out")
        func setSplit() {
            dial.coordinate(withNormalizedOffset:CGVector(dx:0.5,dy:0.106)).tap()
            XCTAssertEqual(dial.value as? String,"50 percent in, 50 percent out")
            dial.coordinate(withNormalizedOffset:CGVector(dx:0.5,dy:0.106)).press(forDuration:0.1,
                thenDragTo:dial.coordinate(withNormalizedOffset:CGVector(dx:0.732,dy:0.181)))
        }
        setSplit()
        XCTAssertFalse(app.buttons["Increase inhale by one point"].isEnabled)
        XCTAssertFalse(app.staticTexts["Choose a practice pace"].exists)
        XCTAssertTrue(app.staticTexts["6 s in · 6 s out"].waitForExistence(timeout: 5))
        tap("Calibration details")
        tap("Reset to tested split")
        XCTAssertTrue(app.staticTexts["4.8 s in · 7.2 s out"].exists)
        tap("Calibration details")
        app.swipeDown()
        tap("Manual")
        XCTAssertTrue(app.staticTexts["3 s in · 7 s out"].exists)
        tap("Calibrated")
        setSplit()
        XCTAssertTrue(app.staticTexts["Same pace, different split"].exists)
        XCTAssertTrue(app.staticTexts["Locked · 5 breaths/min"].exists)
        tap("Calibration details")
        tap("Recheck pace with this split")
        XCTAssertTrue(app.staticTexts["Recheck · 50:50"].exists)
        XCTAssertFalse(app.buttons["Start recheck"].isEnabled)
        tap("Use Practice without a strap")
        tap("Calibration details")
        tap("Reset to tested split")
        XCTAssertTrue(app.staticTexts["4.8 s in · 7.2 s out"].exists)
        let change = app.descendants(matching:.any)["changePace"].firstMatch
        if !change.isHittable { app.swipeUp() }
        change.tap()
        let five = app.buttons["practiceRate-5.0"]
        let six = app.buttons["practiceRate-6.0"]
        XCTAssertTrue(five.waitForExistence(timeout:3))
        XCTAssertTrue(five.isSelected)
        six.tap()
        XCTAssertTrue(six.isSelected)
        XCTAssertFalse(five.isSelected)
        XCTAssertTrue(app.staticTexts["4 s in · 6 s out"].exists)
        five.tap()
        XCTAssertTrue(five.isSelected)
        tap("Start practice")
        tap("Stop")
        #endif
    }

    @MainActor func testTimedPracticeFinishesLastHold() {
        #if DEBUG && targetEnvironment(simulator)
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-useSavedPace","NO","-minutes","1","-inhale","5",
                               "-holdIn","1","-exhale","6","-holdOut","2","-completionChime","NO"]
        app.launch()
        app.buttons["Start practice"].tap()
        XCTAssertTrue(app.buttons["Pause"].waitForExistence(timeout:8))
        let final = app.staticTexts["Final breath"]
        XCTAssertTrue(final.waitForExistence(timeout:65))
        app.buttons["Pause"].tap()
        let frozen = final.value as? String
        XCTAssertNotNil(frozen)
        Thread.sleep(forTimeInterval:1.2)
        XCTAssertEqual(final.value as? String,frozen)
        app.buttons["Resume"].tap()
        XCTAssertTrue(app.staticTexts["Hold out"].waitForExistence(timeout:17))
        XCTAssertTrue(app.staticTexts["Practice complete"].waitForExistence(timeout:6))
        XCTAssertFalse(app.buttons["Stop"].exists)
        #endif
    }

    @MainActor func testGuidedPracticeWithoutStrap() {
        #if DEBUG && targetEnvironment(simulator)
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launch()

        func tap(_ label: String) {
            let button = app.buttons[label].firstMatch
            XCTAssertTrue(button.waitForExistence(timeout: 5), "Missing " + label)
            if !button.isHittable { app.swipeUp() }
            button.tap()
        }

        tap("Preview one breath")
        tap("Stop preview")
        tap("Start practice")
        tap("Pause")
        tap("Resume")
        tap("Stop")
        XCTAssertTrue(app.buttons["Start practice"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Preview one breath"].exists)
        #endif
    }

    @MainActor func testOvernightFromPractice() {
        #if DEBUG && targetEnvironment(simulator)
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["OVERNIGHT_UI_TEST"] = UUID().uuidString
        app.launch()
        let experiment = app.buttons["Overnight experiment"]
        for _ in 0..<4 where !experiment.isHittable { app.swipeUp() }
        experiment.tap()
        app.buttons["Evening check-in"].tap()
        app.buttons["Save check-in"].tap()
        app.buttons["Start silent recording"].tap()
        let stop = app.buttons["Stop recording"]
        XCTAssertTrue(stop.waitForExistence(timeout: 5))
        app.buttons["Capture upright pose"].tap()
        XCTAssertTrue(app.staticTexts["captureRejection"].waitForExistence(timeout: 3))
        if !stop.isHittable { app.swipeUp() }
        stop.tap()
        app.buttons["Skip check-in"].tap()
        let row = app.buttons["nightRow"].firstMatch
        if !row.isHittable { app.swipeUp() }
        row.tap()
        XCTAssertTrue(app.buttons["Export recording to Files"].waitForExistence(timeout: 5))
        app.navigationBars["Recording"].buttons.firstMatch.tap()
        app.buttons["Weekly review"].tap()
        XCTAssertTrue(app.buttons["Previous seven days"].waitForExistence(timeout: 5))
        app.navigationBars["Weekly review"].buttons.firstMatch.tap()
        row.swipeLeft()
        app.buttons["Delete"].firstMatch.tap()
        XCTAssertTrue(row.waitForNonExistence(timeout: 5))
        #endif
    }
}

extension OvernightUITests {
    @MainActor func testOptInAndReviewSyntheticAudioWithoutMicPermission() {
        #if DEBUG && targetEnvironment(simulator)
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["OVERNIGHT_UI_TEST"] = UUID().uuidString
        app.launchEnvironment["OVERNIGHT_AUDIO_UI_TEST"] = "1"
        app.launch()
        let experiment = app.buttons["Overnight experiment"]
        for _ in 0..<4 where !experiment.isHittable { app.swipeUp() }
        experiment.tap()
        let audioToggle = app.switches["captureSleepAudio"]
        XCTAssertTrue(audioToggle.waitForExistence(timeout: 5))
        XCTAssertEqual(audioToggle.value as? String, "0")
        if !audioToggle.isHittable { app.swipeUp() }
        audioToggle.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)).tap()
        XCTAssertEqual(audioToggle.value as? String, "1")
        let startWithMic = app.buttons["Start recording with microphone"]
        for _ in 0..<2 where !startWithMic.isHittable { app.swipeUp() }
        XCTAssertTrue(startWithMic.exists)
        for _ in 0..<2 where !audioToggle.isHittable { app.swipeDown() }
        audioToggle.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)).tap()
        XCTAssertEqual(audioToggle.value as? String, "0")
        XCTAssertTrue(app.buttons["Start silent recording"].exists)
        let row = app.buttons["nightRow"].firstMatch
        for _ in 0..<4 where !row.isHittable { app.swipeUp() }
        row.tap()
        let library = app.buttons["sleepAudioLibrary"]
        XCTAssertTrue(library.waitForExistence(timeout: 5))
        library.tap()
        let segment = app.buttons["sleepAudioSegment"].firstMatch
        XCTAssertTrue(segment.waitForExistence(timeout: 5))
        segment.tap()
        let play = app.buttons["sleepAudioPlay"]
        XCTAssertTrue(play.waitForExistence(timeout: 5))
        play.tap()
        XCTAssertTrue(app.buttons["sleepAudioPlay"].exists)
        if play.label == "Pause" { play.tap() }
        let back = app.buttons["Back 15 seconds"]
        back.tap()
        let clip = app.buttons["Prepare 30-second clip from here"]
        for _ in 0..<3 where !clip.isHittable { app.swipeUp() }
        clip.tap()
        XCTAssertTrue(app.buttons["Share prepared clip"].waitForExistence(timeout: 12))
        #endif
    }
}
