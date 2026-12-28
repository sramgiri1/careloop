import XCTest

private struct DemoAuthResult: Decodable {
    let accessToken: String
}

private struct DemoMembershipCircle: Decodable {
    let id: String
    let name: String
}

private struct DemoMembershipSummary: Decodable {
    let circleId: String
    let circle: DemoMembershipCircle?
}

private struct DemoCurrentUser: Decodable {
    let id: String
    let memberships: [DemoMembershipSummary]?
}

private struct DemoRecipientSummary: Decodable {
    let id: String
    let name: String
}

private struct RecordingLaunchSession {
    let token: String
    let circleId: String
}

final class CareLoopUITests: XCTestCase {
    private var testAPI: String {
        let value = ProcessInfo.processInfo.environment["CARELOOP_TEST_PORT"] ?? "3000"
        guard let port = UInt16(value), port >= 1024 else {
            preconditionFailure("Invalid loopback test port")
        }
        return "http://127.0.0.1:\(port)"
    }

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    private func launchApp(arguments: [String], environment: [String: String] = [:]) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments += arguments
        app.launchEnvironment.merge(environment) { _, new in new }
        app.launch()
        return app
    }

    private func typeText(into element: XCUIElement, text: String) {
        XCTAssertTrue(element.waitForExistence(timeout: 5))
        element.tap()
        element.typeText(text)
    }

    private func anyElement(in app: XCUIApplication, identifier: String) -> XCUIElement {
        app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier == %@", identifier))
            .firstMatch
    }

    private func waitForAnyElement(
        in app: XCUIApplication,
        identifier: String,
        timeout: TimeInterval = 5
    ) -> XCUIElement {
        let element = anyElement(in: app, identifier: identifier)
        XCTAssertTrue(element.waitForExistence(timeout: timeout), "Expected element '\(identifier)' to appear")
        return element
    }

    private func waitForStaticText(
        containing text: String,
        in app: XCUIApplication,
        timeout: TimeInterval = 5
    ) -> XCUIElement {
        let element = app.staticTexts
            .matching(NSPredicate(format: "label CONTAINS %@", text))
            .firstMatch
        XCTAssertTrue(element.waitForExistence(timeout: timeout), "Expected text containing '\(text)' to appear")
        return element
    }

    @MainActor
    private func returnToPreviousScreen(in app: XCUIApplication) {
        if app.buttons["task-board-back-to-dashboard-button"].waitForExistence(timeout: 2) {
            app.buttons["task-board-back-to-dashboard-button"].tap()
            return
        }

        if app.buttons["Back"].waitForExistence(timeout: 1) {
            app.buttons["Back"].tap()
            return
        }

        let backButton = app.navigationBars.buttons.firstMatch
        if backButton.waitForExistence(timeout: 1), backButton.isHittable {
            backButton.tap()
        }
    }

    private func waitForDisappearance(of element: XCUIElement, timeout: TimeInterval = 5) {
        let predicate = NSPredicate(format: "exists == false")
        let expectation = XCTNSPredicateExpectation(predicate: predicate, object: element)
        XCTAssertEqual(XCTWaiter.wait(for: [expectation], timeout: timeout), .completed)
    }

    @MainActor
    private func openRecipientActivationDecision(in app: XCUIApplication) {
        let managementScreen = waitForAnyElement(in: app, identifier: "receiver-management-screen", timeout: 8)
        let directButtonById = app.buttons
            .matching(NSPredicate(format: "identifier BEGINSWITH %@", "recipient-activation-path-"))
            .firstMatch
        let directButtonByLabel = app.buttons["Choose activation path"]

        for _ in 0..<5 {
            if directButtonById.exists, directButtonById.isHittable {
                directButtonById.tap()
                return
            }
            if directButtonByLabel.exists, directButtonByLabel.isHittable {
                directButtonByLabel.tap()
                return
            }
            managementScreen.swipeUp()
        }

        if directButtonById.waitForExistence(timeout: 2) {
            directButtonById.tap()
            return
        }
        if directButtonByLabel.waitForExistence(timeout: 2) {
            directButtonByLabel.tap()
            return
        }

        let actionsMenu = app.buttons
            .matching(NSPredicate(format: "identifier BEGINSWITH %@", "recipient-actions-menu-"))
            .firstMatch
        for _ in 0..<5 where !(actionsMenu.exists && actionsMenu.isHittable) {
            managementScreen.swipeDown()
        }
        XCTAssertTrue(actionsMenu.waitForExistence(timeout: 5), "Expected recipient actions menu to appear")
        actionsMenu.tap()
        XCTAssertTrue(app.buttons["Activation Options"].waitForExistence(timeout: 5))
        app.buttons["Activation Options"].tap()
    }

    private func enableInviteActionByConfirmingAdult(in app: XCUIApplication) {
        let toggle = app.switches["invite-caregiver-adult-toggle"]
        let inviteButton = app.buttons["invite-caregiver-submit-button"]

        XCTAssertTrue(toggle.waitForExistence(timeout: 5))
        XCTAssertTrue(inviteButton.waitForExistence(timeout: 5))

        // SwiftUI exposes the whole row as a switch. Tap the actual trailing control.
        if !toggle.isHittable { app.swipeUp() }
        XCTAssertTrue(toggle.isHittable)
        let thumb = toggle.coordinate(withNormalizedOffset: CGVector(dx: 1, dy: 0.5))
            .withOffset(CGVector(dx: -24, dy: 0))
        if !inviteButton.isEnabled { thumb.tap() }
        let enabled = XCTNSPredicateExpectation(predicate: NSPredicate(format: "enabled == true"), object: inviteButton)
        XCTAssertEqual(XCTWaiter.wait(for: [enabled], timeout: 5), .completed)
        XCTAssertTrue(inviteButton.isEnabled)
    }

    @MainActor
    private func requireReportLabel(_ label: String, in app: XCUIApplication,
                                    file: StaticString = #filePath, line: UInt = #line) {
        // Section headers can be uppercased and exposed as a heading rather than StaticText.
        let element = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label ==[c] %@", label)).firstMatch
        for _ in 0..<5 {
            if element.waitForExistence(timeout: 1) { return }
            app.swipeUp(velocity: .slow)
        }
        XCTAssertTrue(element.exists, "Missing report label: " + label, file: file, line: line)
    }

    @MainActor
    private func openTab(_ name: String, in app: XCUIApplication) {
        let tab = app.tabBars.buttons[name]
        XCTAssertTrue(tab.waitForExistence(timeout: 5), "Missing tab " + name)
        if !tab.isSelected { tab.tap() }
    }

    @MainActor
    private func tapQuickAction(_ identifier: String, in app: XCUIApplication) {
        switch identifier {
        case "quick-action-task-board", "quick-action-my-task-board":
            openTab("Plan", in: app)
            return
        case "quick-action-care-receivers", "quick-action-people-access", "quick-action-care-circle":
            openTab("People", in: app)
        case "quick-action-insights", "quick-action-activity", "quick-action-settings", "quick-action-upgrade-premium":
            openTab("More", in: app)
        default:
            if identifier.hasPrefix("receiver-summary-") || identifier.hasPrefix("prepare-call-") {
                openTab("People", in: app)
            }
        }
        let button = app.buttons[identifier]

        for _ in 0..<5 {
            if button.waitForExistence(timeout: 1), button.isHittable {
                button.tap()
                return
            }

            if app.scrollViews["organizer-dashboard"].exists {
                app.scrollViews["organizer-dashboard"].swipeUp()
            } else {
                app.swipeUp()
            }
        }

        XCTAssertTrue(button.waitForExistence(timeout: 5), "Expected quick action '\(identifier)' to appear")
        button.tap()
    }

    @MainActor
    private func openNewTaskComposer(in app: XCUIApplication) {
        let addButton = app.buttons["add-task-button"]
        let titleField = app.textFields["new-task-title-field"]

        for _ in 0..<3 {
            XCTAssertTrue(addButton.waitForExistence(timeout: 5), "Expected Add Task button to appear")
            if addButton.isHittable {
                addButton.tap()
            } else {
                addButton.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
            }

            if titleField.waitForExistence(timeout: 8) {
                return
            }

            if app.buttons["Cancel"].exists {
                app.buttons["Cancel"].tap()
                waitForDisappearance(of: titleField, timeout: 2)
            }
        }

        XCTAssertTrue(titleField.waitForExistence(timeout: 8), "Expected New Task composer title field to appear")
    }

    private func recordingSession() throws -> RecordingLaunchSession {
        let environment = ProcessInfo.processInfo.environment
        let token = try XCTUnwrap(environment["CARELOOP_RECORDING_ACCESS_TOKEN"])
        let circleId = try XCTUnwrap(environment["CARELOOP_RECORDING_CIRCLE_ID"])
        return RecordingLaunchSession(token: token, circleId: circleId)
    }

    private func loginDemoUser(email: String, password: String = "DemoCare123!") async throws -> DemoAuthResult {
        try await waitForAPIHealth()

        let body = try JSONSerialization.data(withJSONObject: [
            "email": email,
            "password": password
        ])
        let url = try XCTUnwrap(URL(string: "\(testAPI)/auth/login"))
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = body

        let (data, response) = try await URLSession.shared.data(for: request)
        let http = try XCTUnwrap(response as? HTTPURLResponse)
        XCTAssertEqual(http.statusCode, 200)
        return try JSONDecoder().decode(DemoAuthResult.self, from: data)
    }

    private func recordingSession(email: String, circleName: String) async throws -> RecordingLaunchSession {
        let auth = try await loginDemoUser(email: email)
        let user = try await fetchDemoCurrentUser(accessToken: auth.accessToken)
        let membership = user.memberships?.first(where: { membership in
            membership.circle?.name == circleName
        })
        let circleId = try XCTUnwrap(membership?.circleId)
        return RecordingLaunchSession(token: auth.accessToken, circleId: circleId)
    }

    @MainActor
    private func launchRecordingApp(email: String, circleName: String) async throws -> XCUIApplication {
        let session = try await recordingSession(email: email, circleName: circleName)
        return launchApp(
            arguments: ["-careloop-ui-reset-session"],
            environment: [
                "CARELOOP_DEMO_ACCESS_TOKEN": session.token,
                "CARELOOP_DEMO_CIRCLE_ID": session.circleId,
                "CARELOOP_DEMO_AUTO_ACTIVATE": "1"
            ]
        )
    }

    @MainActor
    private func reopenCircle(in app: XCUIApplication, named circleName: String) {
        _ = app.scrollViews["circle-directory-screen"].waitForExistence(timeout: 10)

        let title = app.staticTexts[circleName]
        if title.waitForExistence(timeout: 5), title.isHittable {
            title.tap()
        } else {
            let circleButton = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", circleName)).firstMatch
            if circleButton.waitForExistence(timeout: 5), circleButton.isHittable {
                circleButton.tap()
            }
        }

        _ = waitForAnyElement(in: app, identifier: "organizer-dashboard", timeout: 10)
    }

    @MainActor
    private func openCreateCircleFlow(in app: XCUIApplication) {
        let directory = app.scrollViews["circle-directory-screen"]
        XCTAssertTrue(directory.waitForExistence(timeout: 10))

        if app.buttons["create-circle-button"].waitForExistence(timeout: 2) {
            app.buttons["create-circle-button"].tap()
            return
        }

        for _ in 0..<6 {
            if app.buttons["welcome-start-circle-button"].waitForExistence(timeout: 1) {
                app.buttons["welcome-start-circle-button"].tap()
                return
            }
            if app.buttons["Next"].waitForExistence(timeout: 1) {
                app.buttons["Next"].tap()
            }
        }

        XCTFail("Unable to reach the create circle entry point from the circle directory")
    }

    private func waitForAPIHealth(timeout: TimeInterval = 30) async throws {
        let startedAt = Date()
        let healthURL = try XCTUnwrap(URL(string: "\(testAPI)/health"))

        while Date().timeIntervalSince(startedAt) < timeout {
            do {
                let (_, response) = try await URLSession.shared.data(for: URLRequest(url: healthURL))
                if let http = response as? HTTPURLResponse, http.statusCode == 200 {
                    return
                }
            } catch {
                // keep polling until timeout
            }
            try await Task.sleep(nanoseconds: 1_000_000_000)
        }

        XCTFail("CareLoop API was not healthy within \(timeout) seconds")
    }

    private func provisionDemoOrganizerSession() async throws -> DemoAuthResult {
        try await waitForAPIHealth()

        let emailToken = UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
        let payload: [String: Any] = [
            "email": "anita.ramgiri.\(emailToken.prefix(10))@example.com",
            "name": "Anita Ramgiri",
            "password": "DemoCare123!",
            "acceptedTerms": true,
            "termsVersion": "careloop-terms-2026-05-28"
        ]
        let body = try JSONSerialization.data(withJSONObject: payload)
        let url = try XCTUnwrap(URL(string: "\(testAPI)/auth/signup"))
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = body

        let (data, response) = try await URLSession.shared.data(for: request)
        let http = try XCTUnwrap(response as? HTTPURLResponse)
        XCTAssertEqual(http.statusCode, 201)
        return try JSONDecoder().decode(DemoAuthResult.self, from: data)
    }

    private func authorizedRequest(
        path: String,
        method: String = "GET",
        accessToken: String,
        jsonBody: [String: Any]? = nil
    ) throws -> URLRequest {
        let url = try XCTUnwrap(URL(string: "\(testAPI)\(path)"))
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")

        if let jsonBody {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONSerialization.data(withJSONObject: jsonBody)
        }

        return request
    }

    private func fetchDemoCurrentUser(accessToken: String) async throws -> DemoCurrentUser {
        let request = try authorizedRequest(path: "/users/me", accessToken: accessToken)
        let (data, response) = try await URLSession.shared.data(for: request)
        let http = try XCTUnwrap(response as? HTTPURLResponse)
        XCTAssertEqual(http.statusCode, 200)
        return try JSONDecoder().decode(DemoCurrentUser.self, from: data)
    }

    private func fetchDemoRecipients(circleId: String, accessToken: String) async throws -> [DemoRecipientSummary] {
        let request = try authorizedRequest(path: "/circles/\(circleId)/recipients", accessToken: accessToken)
        let (data, response) = try await URLSession.shared.data(for: request)
        let http = try XCTUnwrap(response as? HTTPURLResponse)
        XCTAssertEqual(http.statusCode, 200)
        return try JSONDecoder().decode([DemoRecipientSummary].self, from: data)
    }

    private func proxyActivateDemoRecipient(
        circleId: String,
        recipientId: String,
        userId: String,
        accessToken: String
    ) async throws {
        let request = try authorizedRequest(
            path: "/circles/\(circleId)/recipients/\(recipientId)/proxy-activate",
            method: "POST",
            accessToken: accessToken,
            jsonBody: [
                "userId": userId,
                "authorizationAttested": true,
                "consentDocumentReference": "admin-demo-video-consent"
            ]
        )
        let (_, response) = try await URLSession.shared.data(for: request)
        let http = try XCTUnwrap(response as? HTTPURLResponse)
        XCTAssertEqual(http.statusCode, 200)
    }

    private func activateRecipientForDemo(
        accessToken: String,
        circleName: String,
        recipientName: String
    ) async throws {
        let user = try await fetchDemoCurrentUser(accessToken: accessToken)

        let membership = user.memberships?.first(where: { membership in
            membership.circle?.name == circleName
        }) ?? user.memberships?.first
        let circleId = try XCTUnwrap(membership?.circleId)

        for _ in 0..<10 {
            let recipients = try await fetchDemoRecipients(circleId: circleId, accessToken: accessToken)
            if let recipient = recipients.first(where: { $0.name == recipientName }) {
                try await proxyActivateDemoRecipient(
                    circleId: circleId,
                    recipientId: recipient.id,
                    userId: user.id,
                    accessToken: accessToken
                )
                return
            }
            try await Task.sleep(nanoseconds: 500_000_000)
        }

        XCTFail("Unable to locate recipient '\(recipientName)' in demo circle '\(circleName)'")
    }

    @MainActor
    func test_launchesIntoOnboardingWhenSessionIsReset() throws {
        let app = launchApp(arguments: ["-careloop-ui-reset-session"])

        XCTAssertTrue(app.staticTexts["Welcome back"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Log in"].exists)
        XCTAssertTrue(app.buttons["Sign up"].exists)
        capturePlanner("welcome")
    }

    @MainActor
    func test_signUpTermsLinkRequiresOkAcceptance() throws {
        let app = launchApp(arguments: ["-careloop-ui-reset-session"])

        XCTAssertTrue(app.buttons["Sign up"].waitForExistence(timeout: 5))
        app.buttons["Sign up"].tap()

        let termsCheckbox = app.buttons["signup-terms-checkbox"]
        XCTAssertTrue(termsCheckbox.waitForExistence(timeout: 5))
        XCTAssertEqual(termsCheckbox.value as? String, "Not accepted")
        capturePlanner("signup")

        XCTAssertTrue(app.buttons["signup-terms-link-button"].waitForExistence(timeout: 3))
        app.buttons["signup-terms-link-button"].tap()

        XCTAssertTrue(app.otherElements["terms-conditions-screen"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["CareLoop Terms & Conditions"].exists)
        capturePlanner("terms")
        XCTAssertTrue(app.buttons["terms-conditions-ok-button"].waitForExistence(timeout: 3))
        app.buttons["terms-conditions-ok-button"].tap()

        XCTAssertEqual(termsCheckbox.value as? String, "Accepted")
    }

    @MainActor
    func test_circleDirectoryShowsSeparateCreateAndJoinActions() throws {
        let app = launchApp(arguments: ["-careloop-ui-scenario", "circle-directory"])
        let directory = app.scrollViews["circle-directory-screen"]

        XCTAssertTrue(directory.waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Your Care Circles"].exists)
        XCTAssertTrue(app.buttons["create-circle-button"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.buttons["join-circle-button"].waitForExistence(timeout: 3))
        capturePlanner("directory")
    }

    @MainActor
    func test_adminEndToEndDemoFlow() async throws {
        let session = try await provisionDemoOrganizerSession()
        let app = launchApp(
            arguments: ["-careloop-ui-reset-session", "-careloop-ui-simulate-premium-sync"],
            environment: ["CARELOOP_DEMO_ACCESS_TOKEN": session.accessToken]
        )

        let circleName = "Ramgiri Family Care"
        let recipientName = "Lakshmi Ramgiri"
        let recipientEmail = "lakshmi.ramgiri.\(UUID().uuidString.prefix(8))@example.com"
        let caregiverEmail = "meera.patel.\(UUID().uuidString.prefix(8))@example.com"
        let oneTimeTaskTitle = "Pick up prescriptions from pharmacy"
        let recurringTaskTitle = "Daily morning care check-in"

        openCreateCircleFlow(in: app)

        let circleNameField = app.textFields["create-circle-name-field"]
        typeText(into: circleNameField, text: circleName)
        app.typeText("\n")
        let recipientField = app.textFields["create-circle-recipient-field"]
        XCTAssertTrue(recipientField.waitForExistence(timeout: 5))
        app.typeText(recipientName)
        app.buttons["create-circle-submit-button"].tap()

        _ = waitForAnyElement(in: app, identifier: "organizer-dashboard", timeout: 10)
        tapQuickAction("quick-action-care-receivers", in: app)

        _ = waitForAnyElement(in: app, identifier: "receiver-management-screen")
        XCTAssertTrue(app.staticTexts[recipientName].waitForExistence(timeout: 5))
        print("STEP receiver management visible")

        openRecipientActivationDecision(in: app)
        XCTAssertTrue(anyElement(in: app, identifier: "recipient-activation-decision-screen").waitForExistence(timeout: 5))

        let directInviteButton = app.buttons
            .matching(NSPredicate(format: "identifier BEGINSWITH %@", "recipient-activation-choice-invite-"))
            .firstMatch
        XCTAssertTrue(directInviteButton.waitForExistence(timeout: 5))
        directInviteButton.tap()
        print("STEP invite sheet opened")

        let recipientInviteField = app.textFields["recipient-invite-email-field"]
        typeText(into: recipientInviteField, text: recipientEmail)
        app.buttons["recipient-invite-send-button"].tap()
        waitForDisappearance(of: recipientInviteField, timeout: 8)
        XCTAssertTrue(
            app.buttons["Revoke"].waitForExistence(timeout: 8) ||
            app.buttons["Resend Invite"].waitForExistence(timeout: 8)
        )
        print("STEP recipient invite sent")

        try await activateRecipientForDemo(
            accessToken: session.accessToken,
            circleName: circleName,
            recipientName: recipientName
        )
        XCTAssertTrue(app.buttons["Done"].waitForExistence(timeout: 5))
        app.buttons["Done"].tap()
        waitForDisappearance(of: anyElement(in: app, identifier: "receiver-management-screen"), timeout: 8)
        print("STEP recipient proxy activated")

        if app.buttons["circle-directory-button"].waitForExistence(timeout: 5) {
            app.buttons["circle-directory-button"].tap()
            reopenCircle(in: app, named: circleName)
        }

        tapQuickAction("quick-action-people-access", in: app)

        _ = waitForAnyElement(in: app, identifier: "people-access-screen")
        XCTAssertTrue(app.buttons["invite-caregiver-button"].waitForExistence(timeout: 5))
        app.buttons["invite-caregiver-button"].tap()
        let caregiverNameField = app.textFields["invite-caregiver-name-field"]
        typeText(into: caregiverNameField, text: "Meera Patel")
        typeText(into: app.textFields["invite-caregiver-email-field"], text: caregiverEmail)
        app.typeText("\n")
        enableInviteActionByConfirmingAdult(in: app)
        XCTAssertTrue(app.buttons["invite-caregiver-submit-button"].waitForExistence(timeout: 3))
        app.buttons["invite-caregiver-submit-button"].tap()
        waitForDisappearance(of: caregiverNameField, timeout: 8)
        app.buttons["Done"].tap()
        waitForDisappearance(of: anyElement(in: app, identifier: "people-access-screen"), timeout: 8)

        tapQuickAction("quick-action-task-board", in: app)

        XCTAssertTrue(app.scrollViews["task-board-screen"].waitForExistence(timeout: 5))
        openNewTaskComposer(in: app)
        typeText(into: app.textFields["new-task-title-field"], text: oneTimeTaskTitle)
        app.buttons["new-task-submit-button"].tap()
        XCTAssertTrue(app.staticTexts[oneTimeTaskTitle].waitForExistence(timeout: 8))
        openTab("Today", in: app)
        reopenCircle(in: app, named: circleName)

        tapQuickAction("quick-action-upgrade-premium", in: app)

        _ = waitForAnyElement(in: app, identifier: "receiver-paywall-screen")
        XCTAssertTrue(app.staticTexts["Unlock Premium for \(recipientName)"].waitForExistence(timeout: 5))
        app.swipeUp()
        XCTAssertTrue(app.buttons["simulate-premium-success-button"].waitForExistence(timeout: 5))
        app.buttons["simulate-premium-success-button"].tap()
        XCTAssertTrue(app.staticTexts["Premium is active for \(recipientName)"].waitForExistence(timeout: 10))
        // The enclosing success view can supply its identifier to its children.
        // Dismiss the active sheet before touching controls underneath it.
        let proceed = app.buttons.matching(NSPredicate(
            format: "identifier == %@ OR label == %@", "premium-success-continue-button", "Continue"
        )).firstMatch
        if proceed.waitForExistence(timeout: 3), proceed.isHittable {
            proceed.tap()
        } else {
            let close = app.buttons["Close"].firstMatch
            XCTAssertTrue(close.waitForExistence(timeout: 5))
            close.tap()
        }
        waitForDisappearance(of: app.staticTexts["Premium is active for \(recipientName)"], timeout: 8)
        let directory = app.buttons["circle-directory-button"]
        XCTAssertTrue(directory.waitForExistence(timeout: 5))
        directory.tap()
        reopenCircle(in: app, named: circleName)

        tapQuickAction("quick-action-task-board", in: app)
        openNewTaskComposer(in: app)
        let choice = app.buttons["board-create-for-r1"]
        if choice.waitForExistence(timeout: 1) { choice.tap() }
        typeText(into: app.textFields["new-task-title-field"], text: recurringTaskTitle)
        XCTAssertTrue(app.buttons["task-mode-repeating-button"].waitForExistence(timeout: 5))
        app.buttons["task-mode-repeating-button"].tap()
        XCTAssertFalse(app.staticTexts["Recurring schedules require premium"].exists)
        XCTAssertTrue(app.buttons["Cancel"].waitForExistence(timeout: 5))
        app.buttons["Cancel"].tap()
        openTab("Today", in: app)
        reopenCircle(in: app, named: circleName)

        tapQuickAction("quick-action-insights", in: app)
    }

    @MainActor
    func test_recordingOrganizerRealWorldJourney() async throws {
        let app = try await launchRecordingApp(
            email: "anita.ramgiri@example.com",
            circleName: "Ramgiri Family Care"
        )
        let dashboard = app.scrollViews["organizer-dashboard"]

        XCTAssertTrue(dashboard.waitForExistence(timeout: 15))
        openTab("People", in: app)
        _ = waitForStaticText(containing: "Lakshmi", in: app, timeout: 8)
        _ = waitForStaticText(containing: "Suresh", in: app, timeout: 5)

        tapQuickAction("quick-action-task-board", in: app)
        _ = waitForStaticText(containing: "Pick up prescriptions from Greenway Pharmacy", in: app, timeout: 10)
        app.swipeUp()
        _ = waitForStaticText(containing: "Install bathroom grab bars", in: app, timeout: 8)
    }

    @MainActor
    func test_recordingCaregiverRealWorldJourney() async throws {
        let app = try await launchRecordingApp(
            email: "arjun.shah@example.com",
            circleName: "Shah New Parent Support"
        )
        let dashboard = app.scrollViews["caregiver-dashboard"]

        XCTAssertTrue(dashboard.waitForExistence(timeout: 15))
        openTab("People", in: app)
        _ = waitForStaticText(containing: "Maya", in: app, timeout: 8)
        XCTAssertTrue(app.tabBars.buttons["Plan"].exists)

        tapQuickAction("quick-action-my-task-board", in: app)
        _ = waitForStaticText(containing: "Sanitize bottles", in: app, timeout: 10)
        XCTAssertTrue(app.buttons["add-task-button"].waitForExistence(timeout: 5))
        app.buttons["add-task-button"].tap()
        XCTAssertTrue(app.staticTexts["New Task"].waitForExistence(timeout: 5))
        if app.buttons["Cancel"].waitForExistence(timeout: 3) {
            app.buttons["Cancel"].tap()
        }
    }

    @MainActor
    func test_recordingCareReceiverRealWorldJourney() async throws {
        let app = try await launchRecordingApp(
            email: "elena.morris@example.com",
            circleName: "Morris Recovery Plan"
        )

        XCTAssertTrue(app.scrollViews["care-receiver-home"].waitForExistence(timeout: 15))
        _ = waitForStaticText(containing: "Lunch and recovery check-in", in: app, timeout: 8)
        XCTAssertTrue(app.buttons["receiver-next-task-primary"].waitForExistence(timeout: 5))
        app.buttons["receiver-next-task-primary"].tap()
        XCTAssertTrue(
            app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "Upload incision photo")).firstMatch.waitForExistence(timeout: 8)
            || app.buttons["View All My Tasks"].waitForExistence(timeout: 8)
        )
    }

    @MainActor
    func test_recordingMemoryCaregiverRealWorldJourney() async throws {
        let app = try await launchRecordingApp(
            email: "emma.wilson@example.com",
            circleName: "Wilson Memory Care"
        )
        let dashboard = app.scrollViews["caregiver-dashboard"]

        XCTAssertTrue(dashboard.waitForExistence(timeout: 15))
        openTab("People", in: app)
        _ = waitForStaticText(containing: "Robert", in: app, timeout: 8)
        tapQuickAction("quick-action-my-task-board", in: app)
        _ = waitForStaticText(containing: "Replace front door sensor battery", in: app, timeout: 10)
    }

    @MainActor
    private func capturePlanner(_ name: String) {
        let image = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        image.name = "Planner-" + name
        image.lifetime = .keepAlways
        add(image)
    }

    @MainActor
    func test_plannerVisualJourney() throws {
        let app = launchApp(arguments: ["-careloop-ui-scenario", "organizer-home"])
        let board = app.buttons["open-task-board-button"]
        XCTAssertTrue(board.waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["next-up-t2"].waitForExistence(timeout: 5))
        capturePlanner("home")
        board.tap()
        let week = app.segmentedControls.buttons["Week"]
        XCTAssertTrue(week.waitForExistence(timeout: 5))
        let task = app.buttons["task-card-t2"]
        XCTAssertTrue(task.waitForExistence(timeout: 5))
        capturePlanner("all")
        let list = app.scrollViews["task-board-screen"]
        list.swipeUp()
        capturePlanner("scrolled")
        week.tap()
        XCTAssertTrue(app.buttons["board-week-next"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["board-week-next"].isHittable)
        capturePlanner("agenda")
    }

    @MainActor
    func test_todayQuickAddOpensComposerAndCancelReturnsToPlan() throws {
        let app = launchApp(arguments: ["-careloop-ui-scenario", "organizer-home"])
        let menu = app.buttons["today-add-menu"]
        XCTAssertTrue(menu.waitForExistence(timeout: 5))
        XCTAssertTrue(menu.isHittable)
        menu.tap()
        let newTask = app.buttons["New task"]
        XCTAssertTrue(newTask.waitForExistence(timeout: 3))
        newTask.tap()
        let choice = app.buttons["board-create-for-r1"]
        if choice.waitForExistence(timeout: 2) { choice.tap() }
        let title = app.textFields["new-task-title-field"]
        XCTAssertTrue(title.waitForExistence(timeout: 5))
        XCTAssertTrue(title.isHittable)
        XCTAssertFalse(app.buttons["new-task-submit-button"].isEnabled)
        capturePlanner("compose")
        app.buttons["Cancel"].tap()
        XCTAssertTrue(app.scrollViews["task-board-screen"].waitForExistence(timeout: 5))
        openTab("Today", in: app)
        XCTAssertTrue(app.buttons["next-up-t2"].waitForExistence(timeout: 5))
    }

    @MainActor
    func test_plannerReceiverWeek() throws {
        let app = launchApp(arguments: ["-careloop-ui-scenario", "organizer-home"])
        tapQuickAction("receiver-summary-r1", in: app)
        let week = app.segmentedControls.buttons["Week"]
        XCTAssertTrue(week.waitForExistence(timeout: 6))
        capturePlanner("list")
        week.tap()
        let next = app.buttons["board-week-next"]
        XCTAssertTrue(next.waitForExistence(timeout: 5))
        capturePlanner("week")
        next.tap()
        capturePlanner("next-week")
        let day = app.buttons["board-week-day-0"]
        XCTAssertTrue(day.waitForExistence(timeout: 3))
        day.tap()
        XCTAssertTrue(day.isSelected)
        capturePlanner("selected-day")
        app.buttons["board-week-previous"].tap()
        app.segmentedControls.buttons["List"].tap()
        XCTAssertFalse(next.exists)
    }

    @MainActor
    func test_organizerHomeShowsReceiverCardsAndQuickActions() throws {
        let app = launchApp(arguments: ["-careloop-ui-scenario", "organizer-home"])
        let dashboard = app.scrollViews["organizer-dashboard"]

        XCTAssertTrue(dashboard.waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["today-add-menu"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["open-task-board-button"].exists)
        XCTAssertTrue(app.buttons["today-help-requests"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.tabBars.buttons["Plan"].exists)
        capturePlanner("organizer")
        openTab("People", in: app)
        XCTAssertTrue(app.staticTexts["Care Receivers"].firstMatch.waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Maya"].exists)
        capturePlanner("people")
        XCTAssertTrue(app.images["receiver-plan-badge-r1"].exists)
        XCTAssertTrue(app.images["receiver-plan-badge-r2"].exists)
        XCTAssertTrue(app.staticTexts["People & Access"].waitForExistence(timeout: 3))
    }

    @MainActor
    func test_organizerCanOpenPeopleAndAccess() throws {
        let app = launchApp(arguments: ["-careloop-ui-scenario", "organizer-home"])
        let dashboard = app.scrollViews["organizer-dashboard"]

        XCTAssertTrue(dashboard.waitForExistence(timeout: 5))
        openTab("People", in: app)
        XCTAssertTrue(app.buttons["quick-action-people-access"].waitForExistence(timeout: 3))
        app.buttons["quick-action-people-access"].tap()

        XCTAssertTrue(app.staticTexts["People & Access"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Carlos Caregiver"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.staticTexts["Nina Caregiver"].exists)
        XCTAssertTrue(app.buttons["pending-invite-resend-invite-caregiver"].exists)
        XCTAssertTrue(app.buttons["pending-invite-revoke-invite-caregiver"].exists)
    }

    @MainActor
    func test_organizerCanResendAndRevokePendingCaregiverInvite() throws {
        let app = launchApp(arguments: ["-careloop-ui-scenario", "organizer-home"])
        let dashboard = app.scrollViews["organizer-dashboard"]

        XCTAssertTrue(dashboard.waitForExistence(timeout: 5))
        openTab("People", in: app)
        XCTAssertTrue(app.buttons["quick-action-people-access"].waitForExistence(timeout: 3))
        app.buttons["quick-action-people-access"].tap()

        XCTAssertTrue(app.staticTexts["People & Access"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["pending-invite-resend-invite-caregiver"].waitForExistence(timeout: 3))
        capturePlanner("invitations")
        app.buttons["pending-invite-resend-invite-caregiver"].tap()
        XCTAssertTrue(app.staticTexts["Nina Caregiver"].waitForExistence(timeout: 3))

        XCTAssertTrue(app.buttons["pending-invite-revoke-invite-caregiver"].waitForExistence(timeout: 3))
        app.buttons["pending-invite-revoke-invite-caregiver"].tap()
        waitForDisappearance(of: app.staticTexts["Nina Caregiver"], timeout: 5)
    }

    @MainActor
    func test_organizerCanGrantAndRevokeCaregiverReceiverAccess() throws {
        let app = launchApp(arguments: ["-careloop-ui-scenario", "organizer-home"])
        let dashboard = app.scrollViews["organizer-dashboard"]

        XCTAssertTrue(dashboard.waitForExistence(timeout: 5))
        openTab("People", in: app)
        XCTAssertTrue(app.buttons["quick-action-people-access"].waitForExistence(timeout: 3))
        app.buttons["quick-action-people-access"].tap()

        XCTAssertTrue(app.staticTexts["People & Access"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Supporting Maya only."].waitForExistence(timeout: 3))
        waitForAnyElement(in: app, identifier: "manage-access-m2", timeout: 3).tap()

        XCTAssertTrue(anyElement(in: app, identifier: "caregiver-access-screen").waitForExistence(timeout: 5))
        XCTAssertTrue(app.switches["access-toggle-r2"].waitForExistence(timeout: 3))
        app.switches["access-toggle-r2"].tap()
        XCTAssertTrue(app.buttons["caregiver-access-done"].waitForExistence(timeout: 3))
        app.buttons["caregiver-access-done"].tap()

        XCTAssertTrue(app.staticTexts["Supporting Maya and David."].waitForExistence(timeout: 5))
        waitForAnyElement(in: app, identifier: "manage-access-m2", timeout: 3).tap()
        XCTAssertTrue(anyElement(in: app, identifier: "caregiver-access-screen").waitForExistence(timeout: 5))
        XCTAssertTrue(app.switches["access-toggle-r2"].waitForExistence(timeout: 3))
        app.switches["access-toggle-r2"].tap()
        app.buttons["caregiver-access-done"].tap()

        XCTAssertTrue(app.staticTexts["Supporting Maya only."].waitForExistence(timeout: 5))
    }

    @MainActor
    func test_careReceiverCanAcceptPendingInviteFromDirectory() throws {
        let app = launchApp(arguments: ["-careloop-ui-scenario", "recipient-invite"])
        let directory = app.scrollViews["circle-directory-screen"]

        XCTAssertTrue(directory.waitForExistence(timeout: 5))
        for _ in 0..<4 where !app.buttons["circle-list-invite-accept-invite-receiver"].exists {
            directory.swipeUp()
        }
        XCTAssertTrue(app.staticTexts["Your care is organized in this circle"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.buttons["circle-list-invite-accept-invite-receiver"].waitForExistence(timeout: 3))
        app.buttons["circle-list-invite-accept-invite-receiver"].tap()

        XCTAssertTrue(app.scrollViews["care-receiver-home"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Your care plan for right now"].waitForExistence(timeout: 3))
    }

    @MainActor
    func test_caregiverAcceptsInviteWithNoReceiverAccessByDefault() throws {
        let app = launchApp(arguments: ["-careloop-ui-scenario", "caregiver-invite"])
        let directory = app.scrollViews["circle-directory-screen"]

        XCTAssertTrue(directory.waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Receiver access is granted after you join."].waitForExistence(timeout: 3))
        XCTAssertTrue(app.buttons["circle-list-invite-accept-invite-caregiver"].waitForExistence(timeout: 3))
        app.buttons["circle-list-invite-accept-invite-caregiver"].tap()

        XCTAssertTrue(app.scrollViews["caregiver-dashboard"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Your caregiver dashboard"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.staticTexts["0 active care receivers"].exists)
        XCTAssertTrue(app.staticTexts["No upcoming tasks"].exists)
        XCTAssertFalse(app.staticTexts["Maya"].exists)
        XCTAssertFalse(app.staticTexts["David"].exists)
    }

    @MainActor
    func test_inviteEdgeStatesDisableResponseActions() throws {
        let app = launchApp(arguments: ["-careloop-ui-scenario", "invite-edge-states"])

        XCTAssertTrue(app.scrollViews["circle-directory-screen"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["This invitation expired. Ask the organizer to resend it."].waitForExistence(timeout: 3))
        XCTAssertTrue(app.staticTexts["This invitation is declined."].waitForExistence(timeout: 3))
        XCTAssertTrue(app.staticTexts["This invitation is revoked."].waitForExistence(timeout: 3))

        XCTAssertFalse(app.buttons["circle-list-invite-accept-invite-expired"].isEnabled)
        XCTAssertFalse(app.buttons["circle-list-invite-decline-invite-expired"].isEnabled)
        XCTAssertFalse(app.buttons["circle-list-invite-accept-invite-declined"].isEnabled)
        XCTAssertFalse(app.buttons["circle-list-invite-decline-invite-declined"].isEnabled)
        XCTAssertFalse(app.buttons["circle-list-invite-accept-invite-revoked"].isEnabled)
        XCTAssertFalse(app.buttons["circle-list-invite-decline-invite-revoked"].isEnabled)
    }

    @MainActor
    func test_organizerCanOpenCareReceiverManagement() throws {
        let app = launchApp(arguments: ["-careloop-ui-scenario", "organizer-home"])
        let dashboard = app.scrollViews["organizer-dashboard"]

        XCTAssertTrue(dashboard.waitForExistence(timeout: 5))
        openTab("People", in: app)
        XCTAssertTrue(app.buttons["quick-action-care-receivers"].waitForExistence(timeout: 3))
        app.buttons["quick-action-care-receivers"].tap()

        XCTAssertTrue(app.staticTexts["Care Receiver Management"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Activation controls task access"].exists)
        capturePlanner("profiles")
        XCTAssertTrue(app.staticTexts["UPGRADE REQUESTS"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.staticTexts["2 caregivers requested Premium for David"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.staticTexts["Latest request from Bianca Backup."].exists)
        XCTAssertTrue(app.staticTexts["David"].exists)
        XCTAssertTrue(app.staticTexts["Premium plan active"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.staticTexts["Free plan"].exists)
        XCTAssertTrue(app.buttons["Upgrade David"].exists)
        XCTAssertFalse(app.buttons["premium-request-r2"].exists)
    }

    @MainActor
    func test_addSecondReceiverShowsPremiumGateBeforeForm() throws {
        let app = launchApp(arguments: ["-careloop-ui-scenario", "organizer-home"])
        let dashboard = app.scrollViews["organizer-dashboard"]

        XCTAssertTrue(dashboard.waitForExistence(timeout: 5))
        openTab("People", in: app)
        XCTAssertTrue(app.buttons["quick-action-care-receivers"].waitForExistence(timeout: 3))
        app.buttons["quick-action-care-receivers"].tap()

        XCTAssertTrue(app.buttons["add-care-receiver-button"].waitForExistence(timeout: 5))
        app.buttons["add-care-receiver-button"].tap()

        XCTAssertTrue(app.staticTexts["Premium is required to add another care receiver"].waitForExistence(timeout: 3))
        XCTAssertFalse(app.staticTexts["Add Care Receiver"].waitForExistence(timeout: 1))
        app.buttons["Upgrade and add receiver"].tap()
        XCTAssertTrue(app.staticTexts["Add Care Receiver"].waitForExistence(timeout: 3))
    }

    @MainActor
    func test_organizerCanAddEditAndRemoveCareReceiverLocally() throws {
        let app = launchApp(arguments: ["-careloop-ui-scenario", "organizer-home"])
        let dashboard = app.scrollViews["organizer-dashboard"]

        XCTAssertTrue(dashboard.waitForExistence(timeout: 5))
        openTab("People", in: app)
        XCTAssertTrue(app.buttons["quick-action-care-receivers"].waitForExistence(timeout: 3))
        app.buttons["quick-action-care-receivers"].tap()

        XCTAssertTrue(app.buttons["add-care-receiver-button"].waitForExistence(timeout: 5))
        app.buttons["add-care-receiver-button"].tap()
        XCTAssertTrue(app.staticTexts["Premium is required to add another care receiver"].waitForExistence(timeout: 3))
        app.buttons["Upgrade and add receiver"].tap()

        typeText(into: app.textFields["recipient-editor-name-field"], text: "Aunt Priya")
        typeText(into: app.textFields["recipient-editor-relationship-field"], text: "Aunt")
        typeText(into: app.textFields["recipient-editor-notes-field"], text: "Needs weekend check-ins")
        XCTAssertTrue(app.buttons["recipient-editor-add-button"].waitForExistence(timeout: 3))
        app.buttons["recipient-editor-add-button"].tap()

        let managementScroll = waitForAnyElement(in: app, identifier: "receiver-management-screen", timeout: 8)
        for _ in 0..<3 where !app.staticTexts["Aunt Priya"].exists {
            managementScroll.swipeUp()
        }
        XCTAssertTrue(app.staticTexts["Aunt Priya"].waitForExistence(timeout: 3))

        let recipientActions = app.buttons
            .matching(NSPredicate(format: "identifier == %@ AND label == %@", "recipient-card-ui-recipient-3", "More"))
            .firstMatch
        XCTAssertTrue(recipientActions.waitForExistence(timeout: 3))
        recipientActions.tap()
        XCTAssertTrue(app.buttons["Edit Details"].waitForExistence(timeout: 3))
        app.buttons["Edit Details"].tap()

        let nameField = app.textFields["recipient-editor-name-field"]
        XCTAssertTrue(nameField.waitForExistence(timeout: 3))
        nameField.tap()
        nameField.typeText(" Updated")
        app.buttons["recipient-editor-save-button"].tap()

        XCTAssertTrue(app.staticTexts["Aunt Priya Updated"].waitForExistence(timeout: 5))
        XCTAssertTrue(recipientActions.waitForExistence(timeout: 3))
        recipientActions.tap()
        XCTAssertTrue(app.buttons["Remove"].waitForExistence(timeout: 3))
        app.buttons["Remove"].tap()
        XCTAssertTrue(app.staticTexts["Remove Aunt Priya Updated?"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.buttons["Remove Care Receiver"].waitForExistence(timeout: 3))
        app.buttons["Remove Care Receiver"].tap()
        waitForDisappearance(of: app.staticTexts["Aunt Priya Updated"], timeout: 5)
    }

    @MainActor
    func test_organizerSeesBlockedCareReceiverRemovalReason() throws {
        let app = launchApp(arguments: ["-careloop-ui-scenario", "organizer-home"])
        let dashboard = app.scrollViews["organizer-dashboard"]

        XCTAssertTrue(dashboard.waitForExistence(timeout: 5))
        openTab("People", in: app)
        XCTAssertTrue(app.buttons["quick-action-care-receivers"].waitForExistence(timeout: 3))
        app.buttons["quick-action-care-receivers"].tap()

        let managementScroll = waitForAnyElement(in: app, identifier: "receiver-management-screen", timeout: 8)
        let recipientActions = app.buttons
            .matching(NSPredicate(format: "identifier == %@ AND label == %@", "recipient-card-r2", "More"))
            .firstMatch
        for _ in 0..<3 where !recipientActions.exists {
            managementScroll.swipeUp()
        }

        XCTAssertTrue(recipientActions.waitForExistence(timeout: 3))
        recipientActions.tap()
        XCTAssertTrue(app.buttons["Remove"].waitForExistence(timeout: 3))
        app.buttons["Remove"].tap()
        XCTAssertTrue(app.staticTexts["Remove David?"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.buttons["Remove Care Receiver"].waitForExistence(timeout: 3))
        app.buttons["Remove Care Receiver"].tap()

        XCTAssertTrue(app.staticTexts["Move or archive this recipient's tasks before removing them."].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["David"].exists)
    }

    @MainActor
    func test_organizerChoosesReceiverActivationPath() throws {
        let app = launchApp(arguments: ["-careloop-ui-scenario", "organizer-home"])
        let dashboard = app.scrollViews["organizer-dashboard"]

        XCTAssertTrue(dashboard.waitForExistence(timeout: 5))
        openTab("People", in: app)
        XCTAssertTrue(app.buttons["quick-action-care-receivers"].waitForExistence(timeout: 3))
        app.buttons["quick-action-care-receivers"].tap()

        XCTAssertTrue(app.buttons["add-care-receiver-button"].waitForExistence(timeout: 5))
        app.buttons["add-care-receiver-button"].tap()
        XCTAssertTrue(app.staticTexts["Premium is required to add another care receiver"].waitForExistence(timeout: 3))
        app.buttons["Upgrade and add receiver"].tap()

        typeText(into: app.textFields["recipient-editor-name-field"], text: "Aunt Priya")
        typeText(into: app.textFields["recipient-editor-relationship-field"], text: "Aunt")
        XCTAssertTrue(app.buttons["recipient-editor-add-button"].waitForExistence(timeout: 3))
        app.buttons["recipient-editor-add-button"].tap()

        let managementScroll = waitForAnyElement(in: app, identifier: "receiver-management-screen", timeout: 8)
        let activationPathButton = app.buttons
            .matching(NSPredicate(format: "identifier == %@ AND label == %@", "recipient-card-ui-recipient-3", "Choose activation path"))
            .firstMatch
        for _ in 0..<3 where !activationPathButton.exists {
            managementScroll.swipeUp()
        }

        XCTAssertTrue(activationPathButton.waitForExistence(timeout: 3))
        activationPathButton.tap()
        XCTAssertTrue(app.staticTexts["Invite Aunt Priya directly"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.staticTexts["Record proxy authorization"].waitForExistence(timeout: 3))
        app.buttons["recipient-activation-choice-invite-ui-recipient-3"].tap()
        XCTAssertTrue(app.textFields["recipient-invite-email-field"].waitForExistence(timeout: 5))
        app.buttons["Cancel"].tap()

        XCTAssertTrue(activationPathButton.waitForExistence(timeout: 5))
        activationPathButton.tap()
        app.buttons["recipient-activation-choice-proxy-ui-recipient-3"].tap()
        typeText(into: app.textFields["recipient-proxy-consent-field"], text: "Power of attorney on file")
        let proxyActivateButton = app.buttons["recipient-proxy-activate-button"]
        XCTAssertFalse(proxyActivateButton.isEnabled)
        let attestationToggle = app.switches["recipient-proxy-attestation-toggle"]
        XCTAssertTrue(attestationToggle.waitForExistence(timeout: 3))
        attestationToggle.coordinate(withNormalizedOffset: CGVector(dx: 0.85, dy: 0.5)).tap()
        let enabledPredicate = NSPredicate(format: "isEnabled == true")
        let enabledExpectation = XCTNSPredicateExpectation(predicate: enabledPredicate, object: proxyActivateButton)
        XCTAssertEqual(XCTWaiter.wait(for: [enabledExpectation], timeout: 3), .completed)
        proxyActivateButton.tap()

        XCTAssertTrue(app.staticTexts["Proxy Active"].waitForExistence(timeout: 5))
        waitForDisappearance(of: activationPathButton, timeout: 5)
    }

    @MainActor
    func test_organizerCanOpenReceiverPremiumPaywall() throws {
        let app = launchApp(arguments: ["-careloop-ui-scenario", "organizer-home"])
        let dashboard = app.scrollViews["organizer-dashboard"]

        XCTAssertTrue(dashboard.waitForExistence(timeout: 5))
        openTab("More", in: app)
        XCTAssertTrue(app.buttons["quick-action-upgrade-premium"].waitForExistence(timeout: 3))
        app.buttons["quick-action-upgrade-premium"].tap()

        XCTAssertTrue(app.otherElements["receiver-paywall-screen"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Unlock Premium for David"].waitForExistence(timeout: 3))
        app.swipeUp()
        XCTAssertTrue(app.buttons["simulate-premium-success-button"].waitForExistence(timeout: 3))
        app.buttons["simulate-premium-success-button"].tap()

        XCTAssertTrue(app.staticTexts["Premium is active for David"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.staticTexts["Receiver-specific Premium"].exists)
        XCTAssertTrue(app.staticTexts["Recurring routines, insights, unlimited caregivers, and advanced coordination are now unlocked only for this care receiver."].exists)
    }

    @MainActor
    func test_organizerCanManagePremiumReceiverPlan() throws {
        let app = launchApp(arguments: ["-careloop-ui-scenario", "organizer-home"])
        let dashboard = app.scrollViews["organizer-dashboard"]

        XCTAssertTrue(dashboard.waitForExistence(timeout: 5))
        openTab("People", in: app)
        XCTAssertTrue(app.buttons["quick-action-care-receivers"].waitForExistence(timeout: 3))
        app.buttons["quick-action-care-receivers"].tap()

        XCTAssertTrue(app.staticTexts["Care Receiver Management"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Premium plan active"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.staticTexts["Premium receiver features active until"].exists || app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "Premium receiver features active until")).count > 0)

        XCTAssertTrue(app.buttons["manage-premium-top-button"].waitForExistence(timeout: 3))
        app.buttons["manage-premium-top-button"].tap()

        XCTAssertTrue(app.staticTexts["Manage Premium for Maya"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.staticTexts["Premium applies only to Maya's care workflow in this Care Circle."].exists)
        XCTAssertTrue(app.buttons["restore-premium-purchase-button"].waitForExistence(timeout: 3))
        XCTAssertEqual(app.buttons["restore-premium-purchase-button"].label, "Restore and sync purchase")
    }

    @MainActor
    func test_organizerSeesPremiumBillingAndRefundStates() throws {
        let app = launchApp(arguments: ["-careloop-ui-scenario", "premium-billing-states"])
        let dashboard = app.scrollViews["organizer-dashboard"]

        XCTAssertTrue(dashboard.waitForExistence(timeout: 5))
        tapQuickAction("quick-action-care-receivers", in: app)

        XCTAssertTrue(app.staticTexts["Care Receiver Management"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Billing retry plan"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "Premium billing needs attention")).firstMatch.exists)

        app.scrollViews.firstMatch.swipeUp()
        XCTAssertTrue(app.staticTexts["Refunded plan"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "Premium was refunded")).firstMatch.exists)
    }

    @MainActor
    func test_caregiverHomeShowsScopedDashboard() throws {
        let app = launchApp(arguments: ["-careloop-ui-scenario", "caregiver-home"])

        XCTAssertTrue(app.scrollViews["caregiver-dashboard"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.tabBars.buttons["Plan"].exists)
        XCTAssertTrue(app.buttons["today-help-requests"].waitForExistence(timeout: 5))
        capturePlanner("caregiver")
        openTab("People", in: app)
        XCTAssertTrue(app.staticTexts["Maya"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["David"].exists)
        XCTAssertTrue(app.images["receiver-plan-badge-r1"].exists)
        XCTAssertFalse(app.buttons["quick-action-people-access"].exists)
        openTab("More", in: app)
        XCTAssertTrue(app.buttons["quick-action-settings"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["quick-action-upgrade-premium"].exists)
    }

    @MainActor
    func test_caregiverCanOpenReceiverProgress() throws {
        let app = launchApp(arguments: ["-careloop-ui-scenario", "caregiver-home"])
        let dashboard = app.scrollViews["caregiver-dashboard"]

        XCTAssertTrue(dashboard.waitForExistence(timeout: 5))
        tapQuickAction("quick-action-activity", in: app)

        requireReportLabel("Overview", in: app)
        requireReportLabel("Maya", in: app)
        requireReportLabel("A task was completed", in: app)
    }

    @MainActor
    func test_caregiverCanRequestUpgradeButCannotPurchase() throws {
        let app = launchApp(arguments: ["-careloop-ui-scenario", "caregiver-home"])

        XCTAssertTrue(app.scrollViews["caregiver-dashboard"].waitForExistence(timeout: 5))
        openTab("Plan", in: app)

        XCTAssertTrue(app.scrollViews["task-board-screen"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["add-task-button"].waitForExistence(timeout: 3))
        app.buttons["add-task-button"].tap()

        XCTAssertTrue(app.staticTexts["New Task"].waitForExistence(timeout: 5))
        app.buttons["Repeating"].tap()

        XCTAssertTrue(app.staticTexts["Recurring schedules are premium for Maya"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.buttons["task-recurring-request-upgrade-button"].exists)
        XCTAssertFalse(app.buttons["task-recurring-upgrade-button"].exists)
        app.buttons["task-recurring-request-upgrade-button"].tap()
        XCTAssertTrue(app.buttons["Request sent"].waitForExistence(timeout: 3))
    }

    @MainActor
    func test_organizerCanCreateRecurringTaskForPremiumReceiver() throws {
        let app = launchApp(arguments: ["-careloop-ui-scenario", "organizer-home"])
        let recurringTaskTitle = "Daily hydration check"

        XCTAssertTrue(app.scrollViews["organizer-dashboard"].waitForExistence(timeout: 5))
        tapQuickAction("quick-action-task-board", in: app)

        XCTAssertTrue(app.scrollViews["task-board-screen"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["add-task-button"].waitForExistence(timeout: 5))
        app.buttons["add-task-button"].tap()

        let choice = app.buttons["board-create-for-r1"]
        if choice.waitForExistence(timeout: 1) { choice.tap() }
        typeText(into: app.textFields["new-task-title-field"], text: recurringTaskTitle)
        XCTAssertTrue(app.buttons["task-mode-repeating-button"].waitForExistence(timeout: 5))
        app.buttons["task-mode-repeating-button"].tap()

        XCTAssertFalse(app.staticTexts["Recurring schedules require premium"].exists)
        XCTAssertTrue(app.buttons["new-task-submit-button"].isEnabled)
        app.buttons["new-task-submit-button"].tap()

        XCTAssertTrue(app.staticTexts[recurringTaskTitle].waitForExistence(timeout: 5))
        let recurringTaskCard = app.buttons.matching(NSPredicate(
            format: "identifier BEGINSWITH %@ AND label CONTAINS %@", "task-card-", recurringTaskTitle
        )).firstMatch
        XCTAssertTrue(recurringTaskCard.waitForExistence(timeout: 3))
        recurringTaskCard.tap()

        XCTAssertTrue(app.scrollViews["task-detail-screen"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["task-detail-title"].waitForExistence(timeout: 3))
        XCTAssertFalse(app.textFields["task-detail-title-field"].exists)
        capturePlanner("detail")
        app.buttons["task-detail-edit-button"].tap()
        XCTAssertTrue(app.textFields["task-detail-title-field"].waitForExistence(timeout: 3))
        XCTAssertEqual(app.textFields["task-detail-title-field"].value as? String, recurringTaskTitle)
        XCTAssertTrue(app.staticTexts["Repeats"].waitForExistence(timeout: 3))
        XCTAssertFalse(app.staticTexts["Recurring schedules require premium"].exists)
    }

    @MainActor
    func test_newTaskBlocksInactiveCareReceiverUntilActivation() throws {
        let app = launchApp(arguments: ["-careloop-ui-scenario", "inactive-receiver-task"])

        XCTAssertTrue(app.scrollViews["organizer-dashboard"].waitForExistence(timeout: 5))
        tapQuickAction("quick-action-task-board", in: app)

        XCTAssertTrue(app.scrollViews["task-board-screen"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["add-task-button"].waitForExistence(timeout: 5))
        app.buttons["add-task-button"].tap()

        XCTAssertTrue(app.staticTexts["New Task"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Activate David before creating tasks."].waitForExistence(timeout: 3))
        XCTAssertTrue(app.staticTexts["David must accept a direct invite or be proxy-activated with recorded authorization before tasks can be created."].exists)
        XCTAssertTrue(waitForAnyElement(in: app, identifier: "new-task-inactive-receiver-block").exists)
        typeText(into: app.textFields["new-task-title-field"], text: "Create initial care plan")
        XCTAssertFalse(app.buttons["new-task-submit-button"].isEnabled)
    }

    @MainActor
    func test_completingRecurringTaskCreatesNextOccurrence() throws {
        let app = launchApp(arguments: ["-careloop-ui-scenario", "organizer-home"])
        let recurringTaskTitle = "Daily mobility check"

        XCTAssertTrue(app.scrollViews["organizer-dashboard"].waitForExistence(timeout: 5))
        tapQuickAction("quick-action-task-board", in: app)

        XCTAssertTrue(app.scrollViews["task-board-screen"].waitForExistence(timeout: 5))
        app.buttons["add-task-button"].tap()
        let choice = app.buttons["board-create-for-r1"]
        if choice.waitForExistence(timeout: 1) { choice.tap() }
        typeText(into: app.textFields["new-task-title-field"], text: recurringTaskTitle)
        app.buttons["task-mode-repeating-button"].tap()
        app.buttons["new-task-submit-button"].tap()

        XCTAssertTrue(app.staticTexts[recurringTaskTitle].waitForExistence(timeout: 5))
        let recurringToggle = app.buttons.matching(
            NSPredicate(format: "identifier BEGINSWITH %@", "task-toggle-ui-task-")
        ).firstMatch
        XCTAssertTrue(recurringToggle.waitForExistence(timeout: 5))
        recurringToggle.tap()

        let nextOccurrence = app.buttons.matching(
            NSPredicate(format: "label CONTAINS %@ AND label CONTAINS %@", recurringTaskTitle, "Tomorrow")
        ).firstMatch
        XCTAssertTrue(nextOccurrence.waitForExistence(timeout: 5))
    }

    @MainActor
    func test_plannerSkipIsDistinctFromDone() throws {
        let app = launchApp(arguments: [
            "-careloop-ui-scenario", "organizer-home",
            "-careloop-ui-pending-task", "t2", "-careloop-ui-pending-circle", "c1"
        ])
        let card = app.buttons["task-card-t2"]
        XCTAssertTrue(card.waitForExistence(timeout: 5))
        let toggle = app.buttons["task-toggle-t2"]
        XCTAssertGreaterThanOrEqual(toggle.frame.width, 44)
        XCTAssertGreaterThanOrEqual(toggle.frame.height, 44)
        XCTAssertFalse(toggle.frame.intersects(card.frame))
        XCTAssertEqual(card.value as? String, "Pending")
        card.press(forDuration: 1.0)
        let skip = app.buttons["Skip task"].firstMatch
        XCTAssertTrue(skip.waitForExistence(timeout: 4))
        skip.tap()
        let skipped = NSPredicate(format: "value == %@", "Skipped")
        let changed = expectation(for: skipped, evaluatedWith: card)
        wait(for: [changed], timeout: 5)
        XCTAssertTrue(card.label.contains("Skipped"))
        XCTAssertEqual(app.buttons["task-card-t4"].value as? String, "Done")
        XCTAssertFalse(app.scrollViews["task-detail-screen"].exists)
    }

    @MainActor
    func test_taskDetailCanChangeStatusToDone() throws {
        let app = launchApp(arguments: [
            "-careloop-ui-scenario", "organizer-home",
            "-careloop-ui-pending-task", "t2",
            "-careloop-ui-pending-circle", "c1"
        ])

        XCTAssertTrue(app.scrollViews["task-board-screen"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["task-card-t2"].waitForExistence(timeout: 3))
        app.buttons["task-card-t2"].tap()

        XCTAssertTrue(app.scrollViews["task-detail-screen"].waitForExistence(timeout: 5))
        app.buttons["task-detail-status-done"].tap()
        XCTAssertEqual(app.buttons["task-detail-status-done"].value as? String, "Selected")
    }

    @MainActor
    func test_organizerCanEditTaskTitleFromDetail() throws {
        let app = launchApp(arguments: [
            "-careloop-ui-scenario", "organizer-home",
            "-careloop-ui-pending-task", "t2",
            "-careloop-ui-pending-circle", "c1"
        ])
        let updatedTitle = "Pick up prescriptions updated"

        XCTAssertTrue(app.scrollViews["task-board-screen"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["task-card-t2"].waitForExistence(timeout: 3))
        app.buttons["task-card-t2"].tap()

        XCTAssertTrue(app.scrollViews["task-detail-screen"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["task-detail-edit-button"].waitForExistence(timeout: 3))
        app.buttons["task-detail-edit-button"].tap()

        let titleField = app.textFields["task-detail-title-field"]
        XCTAssertTrue(titleField.waitForExistence(timeout: 3))
        titleField.tap()
        titleField.typeText(" updated")

        XCTAssertTrue(app.buttons["task-detail-save-button"].waitForExistence(timeout: 3))
        app.buttons["task-detail-save-button"].tap()

        XCTAssertTrue(app.staticTexts[updatedTitle].waitForExistence(timeout: 5))
    }

    @MainActor
    func test_organizerCanCancelAndConfirmTaskDeleteFromDetail() throws {
        let app = launchApp(arguments: [
            "-careloop-ui-scenario", "organizer-home",
            "-careloop-ui-pending-task", "t2",
            "-careloop-ui-pending-circle", "c1"
        ])

        XCTAssertTrue(app.scrollViews["task-board-screen"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["task-card-t2"].waitForExistence(timeout: 3))
        app.buttons["task-card-t2"].tap()

        XCTAssertTrue(app.scrollViews["task-detail-screen"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["task-detail-delete-button"].waitForExistence(timeout: 3))
        app.buttons["task-detail-delete-button"].tap()
        XCTAssertTrue(app.buttons["Cancel"].waitForExistence(timeout: 3))
        app.buttons["Cancel"].tap()
        XCTAssertTrue(app.scrollViews["task-detail-screen"].waitForExistence(timeout: 3))

        app.buttons["task-detail-delete-button"].tap()
        XCTAssertTrue(app.buttons["Delete"].waitForExistence(timeout: 3))
        app.buttons["Delete"].tap()
        waitForDisappearance(of: app.buttons["task-card-t2"], timeout: 5)
    }

    @MainActor
    func test_taskDetailBlocksActionsForInvitedReceiver() throws {
        let app = launchApp(arguments: [
            "-careloop-ui-scenario", "organizer-home",
            "-careloop-ui-pending-task", "t7",
            "-careloop-ui-pending-circle", "c1"
        ])

        XCTAssertTrue(app.scrollViews["task-board-screen"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["task-card-t7"].waitForExistence(timeout: 3))
        app.buttons["task-card-t7"].tap()

        XCTAssertTrue(app.scrollViews["task-detail-screen"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Task actions are blocked"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.staticTexts["David must accept the invite or be proxy activated before new task actions are available."].waitForExistence(timeout: 3))
        XCTAssertFalse(app.buttons["task-detail-edit-button"].exists)
        XCTAssertFalse(app.buttons["task-detail-delete-button"].exists)
    }

    @MainActor
    func test_taskDetailShowsEscalationStateForOverdueTask() throws {
        let app = launchApp(arguments: [
            "-careloop-ui-scenario", "organizer-home",
            "-careloop-ui-pending-task", "t2",
            "-careloop-ui-pending-circle", "c1"
        ])

        XCTAssertTrue(app.scrollViews["task-board-screen"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["task-card-t2"].waitForExistence(timeout: 3))
        app.buttons["task-card-t2"].tap()

        XCTAssertTrue(app.scrollViews["task-detail-screen"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Escalation active"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.staticTexts["This task passed the escalation window. Mark it done, snooze it, or reassign it so the care team has a clear next step."].waitForExistence(timeout: 3))
        XCTAssertTrue(app.buttons["task-detail-status-done"].exists)
        XCTAssertTrue(app.buttons["snooze-15-button"].exists)
    }

    @MainActor
    func test_organizerActivityShowsEscalationTimelineEntry() throws {
        let app = launchApp(arguments: ["-careloop-ui-scenario", "organizer-home"])

        XCTAssertTrue(app.scrollViews["organizer-dashboard"].waitForExistence(timeout: 5))
        tapQuickAction("quick-action-activity", in: app)

        XCTAssertTrue(app.collectionViews["activity-screen"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["CareLoop escalated a task"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.staticTexts["Carlos completed a task"].waitForExistence(timeout: 3))
    }

    @MainActor
    func test_taskCommentsCanBeAddedAndDeleted() throws {
        let app = launchApp(arguments: [
            "-careloop-ui-scenario", "task-comments",
            "-careloop-ui-pending-task", "t2"
        ])
        let commentBody = "Confirm pickup window with pharmacy"

        let field = waitForAnyElement(in: app, identifier: "task-comment-field")
        typeText(into: field, text: commentBody)
        app.buttons["task-comment-send-button"].tap()

        XCTAssertTrue(app.staticTexts[commentBody].waitForExistence(timeout: 5))
        let deleteButton = app.buttons["Delete comment"]
        XCTAssertTrue(deleteButton.waitForExistence(timeout: 3))
        deleteButton.tap()
        waitForDisappearance(of: app.staticTexts[commentBody], timeout: 5)
    }

    @MainActor
    func test_insightsShowPremiumReportSections() throws {
        let app = launchApp(arguments: ["-careloop-ui-scenario", "organizer-home"])
        let dashboard = app.scrollViews["organizer-dashboard"]

        XCTAssertTrue(dashboard.waitForExistence(timeout: 5))
        tapQuickAction("quick-action-insights", in: app)

        requireReportLabel("Overview", in: app)
        requireReportLabel("Adherence", in: app)
        requireReportLabel("75%", in: app)
        requireReportLabel("3 of 4 due tasks completed, 2 on time.", in: app)
        requireReportLabel("Missed trend", in: app)
        requireReportLabel("1 of 4 due tasks were missed in this window.", in: app)
        requireReportLabel("Caregiver load", in: app)
        requireReportLabel("2 active · 1 overdue", in: app)
        requireReportLabel("Escalation response", in: app)
        requireReportLabel("1 escalation", in: app)
        requireReportLabel("18 min avg response", in: app)
    }

    @MainActor
    func test_insightsLockFreeReceiverBehindPremiumUpgrade() throws {
        let app = launchApp(arguments: ["-careloop-ui-scenario", "organizer-home"])
        let dashboard = app.scrollViews["organizer-dashboard"]

        XCTAssertTrue(dashboard.waitForExistence(timeout: 5))
        tapQuickAction("quick-action-insights", in: app)

        requireReportLabel("Overview", in: app)
        XCTAssertTrue(app.buttons["David"].waitForExistence(timeout: 3))
        app.buttons["David"].tap()

        requireReportLabel("Premium is required for David", in: app)
        requireReportLabel("Premium reports unlock", in: app)
        requireReportLabel("Missed-task trends and escalation response timing", in: app)
        XCTAssertTrue(app.buttons["insights-upgrade-button"].exists)

        XCTAssertTrue(app.buttons["All recipients"].waitForExistence(timeout: 3))
        app.buttons["All recipients"].tap()
        requireReportLabel("Upgrade locked care receivers", in: app)
        XCTAssertTrue(app.buttons["insights-view-premium-recipient-button"].waitForExistence(timeout: 3))
        if !app.buttons["Unlock Premium for David"].exists {
            app.swipeUp()
        }
        XCTAssertTrue(app.buttons["Unlock Premium for David"].waitForExistence(timeout: 3))
    }

    @MainActor
    func test_accountPrivacyOffersExportAndCanCancelDeletion() throws {
        let app = launchApp(arguments: ["-careloop-ui-scenario", "organizer-home"])
        XCTAssertTrue(app.scrollViews["organizer-dashboard"].waitForExistence(timeout: 5))
        openTab("More", in: app)
        tapQuickAction("quick-action-settings", in: app)
        XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 5))
        capturePlanner("settings")
        tapQuickAction("account-privacy", in: app)
        XCTAssertTrue(app.buttons["account-export"].waitForExistence(timeout: 5))
        capturePlanner("privacy")
        tapQuickAction("delete-account", in: app)
        let prompt = app.alerts["Delete your CareLoop account?"]
        XCTAssertTrue(prompt.waitForExistence(timeout: 5))
        XCTAssertTrue(prompt.buttons["Request deletion"].exists)
        capturePlanner("deletion")
        prompt.buttons["Cancel"].tap()
        waitForDisappearance(of: prompt, timeout: 5)
        XCTAssertTrue(app.buttons["account-export"].exists)
    }

    @MainActor
    func test_settingsNotificationPreferencesCanBeChanged() throws {
        let app = launchApp(arguments: ["-careloop-ui-scenario", "organizer-home"])
        let dashboard = app.scrollViews["organizer-dashboard"]

        XCTAssertTrue(dashboard.waitForExistence(timeout: 5))
        openTab("More", in: app)
        XCTAssertTrue(app.buttons["quick-action-settings"].waitForExistence(timeout: 3))
        app.buttons["quick-action-settings"].tap()

        XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 5))
        let assignmentToggle = app.switches["Task assignments"]
        let escalationToggle = app.switches["Escalation alerts"]
        let digestToggle = app.switches["Daily digest"]
        // Form materializes rows lazily. Seeing the section title does not
        // imply that the last switch is on screen or available to VoiceOver.
        for _ in 0..<5 {
            if digestToggle.exists && digestToggle.isHittable { break }
            app.swipeUp(velocity: .slow)
        }
        XCTAssertTrue(assignmentToggle.waitForExistence(timeout: 3))
        XCTAssertTrue(escalationToggle.waitForExistence(timeout: 3))
        XCTAssertTrue(digestToggle.waitForExistence(timeout: 3))
        XCTAssertTrue(digestToggle.isHittable)
        capturePlanner("notifications")

        digestToggle.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)).tap()
        let digestOff = NSPredicate(format: "value == %@", "0")
        expectation(for: digestOff, evaluatedWith: digestToggle)
        waitForExpectations(timeout: 3)
    }

    @MainActor
    func test_organizerPendingTaskDeepLinkOpensTaskBoard() throws {
        let app = launchApp(arguments: [
            "-careloop-ui-scenario", "organizer-home",
            "-careloop-ui-pending-task", "t2",
            "-careloop-ui-pending-circle", "c1"
        ])

        XCTAssertTrue(app.scrollViews["task-board-screen"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Pick up prescriptions"].waitForExistence(timeout: 3))
    }

    @MainActor
    func test_organizerCompletedTaskDeepLinkOpensDoneTask() throws {
        let app = launchApp(arguments: [
            "-careloop-ui-scenario", "organizer-home",
            "-careloop-ui-pending-task", "t4",
            "-careloop-ui-pending-circle", "c1"
        ])

        XCTAssertTrue(app.scrollViews["task-board-screen"].waitForExistence(timeout: 5))
        let doneTask = app.buttons["task-card-t4"]
        XCTAssertTrue(doneTask.waitForExistence(timeout: 5))
        XCTAssertEqual(doneTask.value as? String, "Done")
        XCTAssertTrue(app.staticTexts["Evening check-in"].exists)
    }

    @MainActor
    func test_taskDetailCanSnoozeReminder() throws {
        let app = launchApp(arguments: [
            "-careloop-ui-scenario", "organizer-home",
            "-careloop-ui-pending-task", "t2",
            "-careloop-ui-pending-circle", "c1"
        ])

        XCTAssertTrue(app.scrollViews["task-board-screen"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["task-card-t2"].waitForExistence(timeout: 3))
        app.buttons["task-card-t2"].tap()

        XCTAssertTrue(app.scrollViews["task-detail-screen"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Need more time?"].waitForExistence(timeout: 3))
        app.buttons["snooze-15-button"].tap()
        let rescheduledMessage = app.staticTexts.matching(
            NSPredicate(format: "identifier == %@ AND label BEGINSWITH %@", "snooze-status-message", "Reminder rescheduled until")
        ).firstMatch
        XCTAssertTrue(rescheduledMessage.waitForExistence(timeout: 3))
        XCTAssertTrue(rescheduledMessage.label.contains("Escalation is paused until then."))
    }

    @MainActor
    func test_pendingTaskDeepLinkWaitsForOwningCircle() throws {
        let app = launchApp(arguments: [
            "-careloop-ui-scenario", "organizer-home",
            "-careloop-ui-pending-task", "t2",
            "-careloop-ui-pending-circle", "other-circle"
        ])

        XCTAssertTrue(app.scrollViews["organizer-dashboard"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.scrollViews["task-board-screen"].waitForExistence(timeout: 1))
    }

    @MainActor
    func test_receiverWrongCircleDeepLinkStaysOnHome() throws {
        let app = launchApp(arguments: [
            "-careloop-ui-scenario", "receiver-home",
            "-careloop-ui-pending-task", "t5",
            "-careloop-ui-pending-circle", "other-circle"
        ])

        XCTAssertTrue(app.scrollViews["care-receiver-home"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.scrollViews["recipient-task-board-screen"].waitForExistence(timeout: 1))
    }

    @MainActor
    func test_receiverHomeShowsNextDueTaskExperience() throws {
        let app = launchApp(arguments: ["-careloop-ui-scenario", "receiver-home"])

        XCTAssertTrue(app.scrollViews["care-receiver-home"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.images["receiver-home-plan-badge"].exists)
        XCTAssertFalse(app.tabBars.buttons["Plan"].exists)
        XCTAssertFalse(app.buttons["quick-action-upgrade-premium"].exists)
        XCTAssertTrue(app.staticTexts["Lunchtime hydration check"].exists)
        XCTAssertTrue(app.buttons["View All My Tasks"].exists)
    }

    @MainActor
    func test_receiverCanCompleteNextTaskFromHome() throws {
        let app = launchApp(arguments: ["-careloop-ui-scenario", "receiver-home"])

        XCTAssertTrue(app.scrollViews["care-receiver-home"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Lunchtime hydration check"].exists)
        capturePlanner("receiver")

        app.buttons["receiver-next-task-primary"].tap()

        XCTAssertTrue(app.staticTexts["Drink water"].waitForExistence(timeout: 3))
        XCTAssertFalse(app.staticTexts["Lunchtime hydration check"].exists)
    }

    @MainActor
    func test_receiverPendingTaskDeepLinkOpensPersonalBoard() throws {
        let app = launchApp(arguments: [
            "-careloop-ui-scenario", "receiver-home",
            "-careloop-ui-pending-task", "t5"
        ])

        XCTAssertTrue(app.scrollViews["recipient-task-board-screen"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Lunchtime hydration check"].waitForExistence(timeout: 3))
    }

    @MainActor
    func test_receiverCompletedTaskDeepLinkOpensDoneReminder() throws {
        let app = launchApp(arguments: [
            "-careloop-ui-scenario", "receiver-home",
            "-careloop-ui-pending-task", "t8",
            "-careloop-ui-pending-circle", "c1"
        ])

        XCTAssertTrue(app.scrollViews["recipient-task-board-screen"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Breakfast check-in"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Done by Maya"].waitForExistence(timeout: 3))
    }

    // The API runs on loopback, with only disposable users from the demo seed.
    private func plannerRequest(_ path: String, token: String, body: [String: Any]? = nil,
                                expected: Int = 200) async throws -> Data {
        let request = try authorizedRequest(path: path, method: body == nil ? "GET" : "POST",
                                            accessToken: token, jsonBody: body)
        let (data, response) = try await URLSession.shared.data(for: request)
        let http = try XCTUnwrap(response as? HTTPURLResponse)
        XCTAssertEqual(http.statusCode, expected, "Unexpected response for \(path)")
        return data
    }

    private func plannerFixture() async throws -> (RecordingLaunchSession, DemoRecipientSummary) {
        let auth = try await provisionDemoOrganizerSession()
        let data = try await plannerRequest("/circles", token: auth.accessToken,
            body: ["name": "Planner test", "recipientName": "Pat"], expected: 201)
        let circle = try JSONDecoder().decode(DemoMembershipCircle.self, from: data)
        try await activateRecipientForDemo(accessToken: auth.accessToken, circleName: circle.name, recipientName: "Pat")
        let people = try await fetchDemoRecipients(circleId: circle.id, accessToken: auth.accessToken)
        return (RecordingLaunchSession(token: auth.accessToken, circleId: circle.id), try XCTUnwrap(people.first))
    }

    @MainActor
    private func openPlanner(_ session: RecordingLaunchSession) -> XCUIApplication {
        launchApp(arguments: ["-careloop-ui-reset-session"], environment: [
            "CARELOOP_DEMO_ACCESS_TOKEN": session.token,
            "CARELOOP_DEMO_CIRCLE_ID": session.circleId,
            "CARELOOP_DEMO_AUTO_ACTIVATE": "1"
        ])
    }

    @MainActor
    func test_plannerPrivateQuestionPersistsWithoutPublishing() async throws {
        let (session, person) = try await plannerFixture()
        let app = openPlanner(session)
        let marker = "Return trip " + String(UUID().uuidString.prefix(6))
        let call = "prepare-call-" + person.id
        tapQuickAction(call, in: app)
        let field = waitForAnyElement(in: app, identifier: "call.privateQuestion", timeout: 10)
        typeText(into: field, text: marker)
        let save = app.buttons["Save privately"]
        if !save.isHittable { app.swipeUp() }
        save.tap()
        XCTAssertTrue(app.staticTexts[marker].waitForExistence(timeout: 5))
        app.terminate()
        app.launch()
        tapQuickAction(call, in: app)
        XCTAssertTrue(app.staticTexts[marker].waitForExistence(timeout: 10))
        capturePlanner("private")
        app.buttons["Mark call complete"].tap()
        let confirm = app.buttons["Mark complete"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 5))
        confirm.tap()
        XCTAssertTrue(app.staticTexts["No updates to visible tasks."].waitForExistence(timeout: 10))
        for endpoint in ["tasks", "events", "briefing/" + person.id] {
            let data = try await plannerRequest("/circles/\(session.circleId)/" + endpoint, token: session.token)
            XCTAssertFalse(String(decoding: data, as: UTF8.self).contains(marker))
        }
    }

    @MainActor
    func test_plannerAppointmentReviewAndSave() async throws {
        let (session, person) = try await plannerFixture()
        let app = openPlanner(session)
        tapQuickAction("receiver-summary-" + person.id, in: app)
        let visits = app.segmentedControls.buttons["Visits"]
        XCTAssertTrue(visits.waitForExistence(timeout: 5))
        visits.tap()
        tapQuickAction("appointment-add", in: app)
        XCTAssertTrue(app.navigationBars[person.name].waitForExistence(timeout: 5))
        let title = "Station pickup"
        typeText(into: app.textFields["Title"], text: title)
        app.buttons["Review"].tap()
        XCTAssertTrue(app.staticTexts["Only me"].waitForExistence(timeout: 5))
        capturePlanner("review")
        let save = app.navigationBars.buttons["Save"]
        XCTAssertTrue(save.waitForExistence(timeout: 5))
        save.tap()
        waitForDisappearance(of: save, timeout: 10)
        XCTAssertTrue(app.staticTexts[title].waitForExistence(timeout: 10))
        capturePlanner("saved")
        let data = try await plannerRequest("/circles/\(session.circleId)/appointments", token: session.token)
        let rows = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [[String: Any]])
        XCTAssertEqual(rows.count, 1)
        XCTAssertEqual(rows.first?["recipientId"] as? String, person.id)
        XCTAssertEqual(rows.first?["title"] as? String, title)
        XCTAssertEqual(rows.first?["audienceIds"] as? [String], [])
        XCTAssertEqual(rows.first?["taskIds"] as? [String], [])
    }

    @MainActor
    func test_plannerHelperAcceptsExistingVisibleTask() async throws {
        let name = "Ramgiri Family Care"
        let owner = try await recordingSession(email: "anita.ramgiri@example.com", circleName: name)
        let helper = try await recordingSession(email: "ravi.ramgiri@example.com", circleName: name)
        XCTAssertEqual(owner.circleId, helper.circleId)
        let ownerUser = try await fetchDemoCurrentUser(accessToken: owner.token)
        let helperUser = try await fetchDemoCurrentUser(accessToken: helper.token)
        let people = try await fetchDemoRecipients(circleId: owner.circleId, accessToken: owner.token)
        let person = try XCTUnwrap(people.first { $0.name == "Lakshmi Ramgiri" })
        let path = "/circles/\(owner.circleId)/tasks"
        let title = "Transit pass " + String(UUID().uuidString.prefix(6))
        // The helper creates the task so both parties have existing read access.
        let data = try await plannerRequest(path, token: helper.token,
            body: ["title": title, "recipientId": person.id, "assigneeId": ownerUser.id], expected: 201)
        let created = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let taskID = try XCTUnwrap(created["id"] as? String)
        let endpoint = path + "/" + taskID + "/handoff"
        let current = try await plannerRequest(endpoint, token: owner.token)
        let state = try XCTUnwrap(JSONSerialization.jsonObject(with: current) as? [String: Any])
        let version = try XCTUnwrap(state["version"] as? String)
        let expiry = ISO8601DateFormatter().string(from: Date().addingTimeInterval(3600))
        let offered = try await plannerRequest(endpoint, token: owner.token, body: [
            "action": "offer", "helperId": helperUser.id, "expiresAt": expiry, "version": version
        ])
        let pending = try XCTUnwrap(JSONSerialization.jsonObject(with: offered) as? [String: Any])
        XCTAssertEqual(pending["ownerId"] as? String, ownerUser.id)
        let app = openPlanner(helper)
        tapQuickAction("quick-action-my-task-board", in: app)
        tapQuickAction("Help requests", in: app)
        capturePlanner("help")
        let row = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", title)).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        row.tap()
        let accept = app.buttons["Accept responsibility"].firstMatch
        XCTAssertTrue(accept.waitForExistence(timeout: 10))
        capturePlanner("offer")
        accept.tap()
        let dialog = app.sheets.buttons["Accept responsibility"].firstMatch
        if dialog.waitForExistence(timeout: 2) { dialog.tap() }
        else { app.buttons.matching(identifier: "Accept responsibility").allElementsBoundByIndex.last?.tap() }
        var after = Data()
        for _ in 0..<20 {
            after = try await plannerRequest(endpoint, token: owner.token)
            let result = try JSONSerialization.jsonObject(with: after) as? [String: Any]
            if result?["ownerId"] as? String == helperUser.id { break }
            try await Task.sleep(nanoseconds: 250_000_000)
        }
        let accepted = try XCTUnwrap(JSONSerialization.jsonObject(with: after) as? [String: Any])
        XCTAssertEqual(accepted["ownerId"] as? String, helperUser.id)
        XCTAssertNil(accepted["pendingID"] as? String)
        XCTAssertTrue(app.staticTexts["Assigned to You"].waitForExistence(timeout: 10))
        waitForDisappearance(of: accept, timeout: 5)
        capturePlanner("accepted")
    }
}
