import XCTest

final class InvestFlowUITests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    func testDemoLoginSearchAndBuyFlow() {
        let app = XCUIApplication()
        app.launchArguments = ["-uitesting"]
        app.launch()

        app.buttons["demoButton"].tap()
        XCTAssertTrue(app.staticTexts["totalValue"].waitForExistence(timeout: 5))

        app.tabBars.buttons["Markets"].tap()
        app.otherElements["row-AMZN"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["detailPrice"].waitForExistence(timeout: 5))

        app.buttons["buyButton"].tap()
        let input = app.textFields["tradeInput"]
        XCTAssertTrue(input.waitForExistence(timeout: 3))
        input.tap(); input.typeText("100")
        app.buttons["tradeSubmit"].tap()
        XCTAssertTrue(app.otherElements["tradeSuccess"].waitForExistence(timeout: 5))
    }

    func testRejectsInvalidLogin() {
        let app = XCUIApplication()
        app.launchArguments = ["-uitesting"]
        app.launch()
        app.textFields["emailField"].tap(); app.textFields["emailField"].typeText("x@y.com")
        app.secureTextFields["passwordField"].tap(); app.secureTextFields["passwordField"].typeText("badpassword1")
        app.buttons["submitButton"].tap()
        XCTAssertTrue(app.staticTexts["Incorrect email or password."].waitForExistence(timeout: 3))
    }
}
