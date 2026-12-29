import XCTest

final class UITests: XCTestCase {
    let app = XCUIApplication()
    let site = "http://127.0.0.1:8932"
    override func setUp() { continueAfterFailure = true; XCUIDevice.shared.orientation = .portrait }

    /// Which part breaks animations?
    func testX() {
        for (n, x, a) in [("none", "", [String]()), ("nocards", "v", []), ("notoast", "t", []), ("neither", "vt", []), ("none2", "", [])] {
            app.launchEnvironment["BA_X"] = x
            start(a); tap("Search or address"); sleep(3); shot("x-\(n)"); app.terminate()
        }
    }
    func start(_ args: [String] = [], keep: Bool = false) {
        app.launchEnvironment["BA_FRESH"] = keep ? "0" : "1"
        app.launchArguments = ["-ap.language", "en", "-ap.autoupdate", "<false/>", "-ap.pwfaceid", "<false/>"] + args
        app.launchEnvironment["BA_LOG"] = "1"
        app.launch()
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 20))
        sleep(2)
    }
    func shot(_ n: String) {
        let a = XCTAttachment(screenshot: XCUIScreen.main.screenshot()); a.name = n; a.lifetime = .keepAlways; add(a)
    }
    func open(_ u: String) { app.open(URL(string: "browsera://open?url=" + u.addingPercentEncoding(withAllowedCharacters: .alphanumerics)!)!); sleep(4) }
    @discardableResult
    func tap(_ n: String, wait: Double = 5) -> Bool {
        let q = app.buttons.matching(NSPredicate(format: "label ==[c] %@ OR label BEGINSWITH[c] %@", n, n))
        guard q.firstMatch.waitForExistence(timeout: wait) else { XCTFail("no button \(n)"); shot("missing-\(n)"); return false }
        let e = q.allElementsBoundByIndex.first { $0.isHittable } ?? q.firstMatch
        e.tap(); sleep(1); return true
    }

    func menu(_ n: String) { tap("Menu"); app.swipeUp(); sleep(1); tap(n); sleep(1) }

    /// The first page and the first HTTPS connection of a fresh simulator take ages.
    func test0Warm() {
        start(); open("https://example.com"); _ = app.webViews.staticTexts.firstMatch.waitForExistence(timeout: 120)
        open("https://threejs.org/"); sleep(15); shot("00-warm")
    }

    func test1Start() {
        start()
        shot("01-start")
        if !app.buttons["Search or address"].firstMatch.waitForExistence(timeout: 3) { tap("Tabs"); app.buttons["New tab"].firstMatch.tap(); sleep(2); shot("01-new-tab") }
        tap("Search or address"); sleep(3)
        shot("02-search"); sleep(10); shot("02-search-later")
        app.typeText("127.0.0.1:8932/light\n"); sleep(4)
        shot("03-light-darkened")
        app.swipeUp(); sleep(1); shot("04-collapsed")
        app.swipeDown(); app.swipeDown(); sleep(1); shot("05-expanded")
        tap("Menu"); shot("06-menu")
        app.swipeUp(); sleep(1); shot("07-menu-full")
        tap("Customize & settings"); shot("08-settings")
        for n in ["Colours & background", "Address bar", "Liquid Glass", "Start page", "Tabs", "Dark Mode", "Desktop modes & page"] {
            let b = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", n)).firstMatch
            if b.waitForExistence(timeout: 3) { b.tap(); sleep(1); shot("09-" + n); app.navigationBars.buttons.firstMatch.tap(); sleep(1) } else { XCTFail(n) }
        }
        app.swipeUp(); sleep(1); shot("10-settings-end")
    }

    func test2Tabs() {
        start()
        open(site + "/light"); app.swipeUp(); sleep(1); shot("04-collapsed"); app.swipeDown(); sleep(1); shot("05-expanded"); open("https://example.com"); open("https://en.wikipedia.org/wiki/Liquid"); sleep(3)
        shot("20-wikipedia")
        tap("Tabs"); sleep(1); shot("21-tabs"); sleep(8); shot("21-tabs-later")
        sleep(3); app.terminate(); start(keep: true); sleep(6); shot("22-restored")
        XCTAssertTrue(app.state == .runningForeground)
    }

    func test3Video() {
        start()
        open(site + "/video"); sleep(12)
        shot("30-video-page")
        if tap("Player", wait: 90) { sleep(2); shot("31-player"); XCUIDevice.shared.orientation = .landscapeLeft; sleep(3); app.tap(); sleep(1); shot("32-player-landscape"); XCUIDevice.shared.orientation = .portrait; sleep(3)
            app.coordinate(withNormalizedOffset: .init(dx: 0.5, dy: 0.3)).tap(); sleep(1); shot("33-player-tap")
            if !app.buttons["Mini player"].isHittable { app.coordinate(withNormalizedOffset: .init(dx: 0.5, dy: 0.3)).tap(); sleep(1) }
            tap("Mini player"); sleep(3); shot("34-mini") }
        XCTAssertTrue(app.state == .runningForeground)
    }

    func test4Game() {
        start(["-ap.gamepad", "<true/>", "-ap.gamefps", "<true/>"])
        open(site + "/game"); sleep(3)
        shot("40-game-page")
        if tap("Play in full screen", wait: 8) || tap("Game mode", wait: 1) { sleep(4); shot("41-game")
            XCUIDevice.shared.orientation = .landscapeLeft; sleep(4); shot("42-game-landscape"); sleep(8); shot("42-game-landscape-later")
            app.coordinate(withNormalizedOffset: .init(dx: 0.12, dy: 0.65)).press(forDuration: 0.6); sleep(1); shot("43-game-keys")
            tap("Game menu"); shot("44-game-menu"); XCUIDevice.shared.orientation = .portrait; sleep(2) }
        XCTAssertTrue(app.state == .runningForeground)
    }

    func test5Download() {
        start(["-ap.dlunzip", "<true/>"])
        open(site + "/file")
        app.webViews.links.firstMatch.tap(); sleep(5); shot("50-after-download")
        menu("Downloads"); sleep(1); shot("51-downloads")
        app.segmentedControls.buttons["Files"].tap(); sleep(2); shot("52-files")
        app.segmentedControls.buttons["Torrents"].tap(); sleep(1)
        let f = app.textFields["Magnet link"]
        if f.waitForExistence(timeout: 3) { f.tap(); f.typeText("magnet:?xt=urn:btih:dd8255ecdc7ca55fb0bbf81323d87062db1f6d1c&dn=Big+Buck+Bunny&tr=udp%3A%2F%2Ftracker.opentrackr.org%3A1337&tr=udp%3A%2F%2Fexplodie.org%3A6969"); tap("Add"); sleep(25); shot("53-torrent") }
        XCTAssertTrue(app.state == .runningForeground)
    }

    func test6Vault() {
        start()
        open("https://webauthn.io/"); sleep(4)
        let u = app.webViews.textFields.firstMatch
        if u.waitForExistence(timeout: 15) {
            u.tap(); u.typeText("ba\(Int.random(in: 10000...99999))"); sleep(2)
            app.webViews.buttons["Register"].firstMatch.tap(); sleep(3); shot("60-passkey-ask")
            tap("Create"); sleep(4); shot("61-passkey-made")
            XCTAssertTrue(app.webViews.staticTexts.matching(NSPredicate(format: "label CONTAINS[c] 'success'")).firstMatch.waitForExistence(timeout: 5), "registered")
            app.webViews.buttons["Authenticate"].firstMatch.tap(); sleep(3); shot("62-passkey-use")
            app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'ba'")).firstMatch.tap(); sleep(4); shot("63-passkey-in")
        } else { shot("60-no-field"); XCTFail("webauthn.io") }
        open("https://the-internet.herokuapp.com/login"); sleep(3)
        let n = app.webViews.textFields.firstMatch
        if n.waitForExistence(timeout: 15) {
            n.tap(); n.typeText("tomsmith"); let p = app.webViews.secureTextFields.firstMatch; p.tap(); p.typeText("SuperSecretPassword!\n"); sleep(4); shot("64-login-saved")
            open("https://the-internet.herokuapp.com/login"); sleep(4); shot("65-login-filled")
        }
        menu("Passwords"); sleep(2); shot("66-passwords")
        XCTAssertTrue(app.state == .runningForeground)
    }

    func test7Nuke() {
        start()
        open("https://example.com")
        menu("Cleaner"); sleep(4); shot("70-cleaner"); app.swipeUp(); sleep(1); shot("71-cleaner-end")
        tap("Nuke"); sleep(1); shot("72-nuke-ask")
        app.alerts.buttons["Delete everything"].tap(); sleep(3); shot("73-nuked")
        tap("Done"); shot("74-empty")
        XCTAssertTrue(app.state == .runningForeground)
    }

    func test9Addons() {
        app.launchEnvironment["BA_ADDONS"] = ["ext.zip", "style.user.css", "yes.user.js", "no.user.js"].map { site + "/" + $0 }.joined(separator: " ")
        start(); sleep(12); app.launchEnvironment["BA_ADDONS"] = nil
        open(site + "/light"); sleep(5); shot("90-addons")
        menu("Add-ons"); shot("91-addon-list")
        let b = app.buttons.matching(NSPredicate(format: "label CONTAINS[c] 'menu' OR label CONTAINS[c] 'ellipsis' OR label CONTAINS[c] 'Test extension'")).firstMatch
        if b.exists { b.tap(); sleep(3); shot("92-popup") }
        app.terminate(); start(); open(site + "/light"); sleep(5); shot("93-after-restart")
        app.terminate(); start(["-ap.autoupdate", "<false/>"]); menu("Customize & settings"); app.buttons["Wallpaper"].firstMatch.tap(); sleep(10); shot("94-wallpaper")
    }

    func test8Looks() {
        start(["-ap.barstyle", "dockedTop", "-ap.theme", "lava", "-ap.glasspages", "<true/>", "-ap.darkwhen", "off"])
        shot("80-docked-top"); open("https://example.com"); shot("81-glass-page")
        app.terminate()
        start(["-ap.devicemode", "windows", "-ap.barstyle", "floatingTop", "-ap.barrounded", "<true/>"])
        open("https://www.whatismybrowser.com/"); sleep(4); shot("82-desktop")
        app.terminate()
        start(["-ap.barstyle", "dockedBottom", "-ap.theme", "rain"]); open("https://www.youtube.com"); sleep(5); shot("83-youtube")
        open("https://www.google.com/search?q=three.js"); sleep(3); shot("84-google")
    }
}
