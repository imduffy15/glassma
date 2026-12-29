import XCTest

/// Walks through the app against `fake_server.py`. Run with `mise run test-ui`.
@MainActor
final class GlassMAUITests: XCTestCase {
    private let server = "http://127.0.0.1:18095"
    private var app: XCUIApplication!

    override func setUp() async throws {
        continueAfterFailure = false
        app = XCUIApplication()
        // An empty saved server makes every run start at onboarding.
        app.launchArguments = ["-server_url", "", "-sendspin_url", ""]
        app.launch()
    }

    func testHomeAssistantSignInAndTour() async throws {
        capture("01-welcome")
        openSignIn()
        capture("02-sign-in")

        app.buttons["Continue with Home Assistant"].tap()
        let consent = XCUIApplication(bundleIdentifier: "com.apple.springboard").buttons["Continue"]
        if consent.waitForExistence(timeout: 10) { consent.tap() }
        let logIn = app.webViews.links["Log in"]
        XCTAssertTrue(logIn.waitForExistence(timeout: 30))
        logIn.tap()

        XCTAssertTrue(app.staticTexts["Pair your glasses"].waitForExistence(timeout: 20))
        capture("03-glasses")
        app.buttons["Not Now"].tap()

        XCTAssertTrue(tab("Players").waitForExistence(timeout: 10))
        tab("Players").tap()
        XCTAssertTrue(app.staticTexts["Kitchen"].waitForExistence(timeout: 10))
        app.staticTexts["Kitchen"].tap()
        tab("Listen").tap()
        XCTAssertTrue(app.staticTexts["Amber Hour"].firstMatch.waitForExistence(timeout: 10))
        try await Task.sleep(for: .seconds(2))
        capture("04-listen")

        tab("Library").tap()
        XCTAssertTrue(app.staticTexts["Morning Walk"].waitForExistence(timeout: 10))
        try await Task.sleep(for: .seconds(2))
        capture("05-library")

        tab("Players").tap()
        XCTAssertTrue(app.staticTexts["Living Room"].waitForExistence(timeout: 10))
        capture("06-players")

        tab("Settings").tap()
        capture("07-settings")
        app.staticTexts["Server"].tap()
        XCTAssertTrue(app.staticTexts["Version, 2.11.2"].waitForExistence(timeout: 5))

        // Cut the sockets the way iOS does to a suspended app. The app must repair them unaided.
        _ = try await URLSession.shared.data(from: XCTUnwrap(URL(string: server + "/drop")))
        try await Task.sleep(for: .seconds(3))
        XCTAssertTrue(app.staticTexts["Version, 2.11.2"].waitForExistence(timeout: 10))
        tab("Listen").tap()
        app.buttons["Pause"].tap()
        XCTAssertTrue(app.buttons["Play"].waitForExistence(timeout: 10))

        tab("Settings").tap()
        app.buttons["Sign Out"].firstMatch.tap()
        // The dialog covers the row, so its button is the only one that can be tapped.
        try await Task.sleep(for: .seconds(1))
        let confirm = app.buttons.matching(identifier: "Sign Out").allElementsBoundByIndex.first { $0.isHittable }
        try XCTUnwrap(confirm).tap()
        XCTAssertTrue(app.buttons["Get Started"].waitForExistence(timeout: 10))
    }

    func testRejectedTokenExplainsItself() {
        openSignIn()
        app.staticTexts["Access token"].tap()
        let field = app.secureTextFields["Token"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        field.typeText("nope")
        app.buttons["Use Token"].tap()
        XCTAssertTrue(app.staticTexts["Your sign-in has expired"].waitForExistence(timeout: 10))
    }

    /// iPad shows the tabs at the top, outside a tab bar element.
    private func tab(_ name: String) -> XCUIElement {
        UIDevice.current.userInterfaceIdiom == .pad ? app.buttons[name].firstMatch : app.tabBars.buttons[name]
    }

    private func openSignIn() {
        app.buttons["Get Started"].tap()
        let address = app.textFields["Server address"]
        XCTAssertTrue(address.waitForExistence(timeout: 10))
        address.tap()
        address.typeText(server + "\n")
        XCTAssertTrue(app.buttons["Continue with Home Assistant"].waitForExistence(timeout: 20))
    }

    private func capture(_ name: String) {
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }
}
