import XCTest
@testable import CareLoop

final class OnboardingValidationTests: XCTestCase {

    func testReleaseRequiresHTTPSAndDebugOnlyAllowsLoopbackHTTP() {
        XCTAssertTrue(APIBaseURLPolicy.permits("https://example.invalid", debug: false))
        XCTAssertFalse(APIBaseURLPolicy.permits("http://127.0.0.1:3000", debug: false))
        XCTAssertTrue(APIBaseURLPolicy.permits("http://127.0.0.1:3000", debug: true))
        for url in ["http://127.0.0.1.example.invalid", "http://localhost", "https://user@example.invalid", "https://example.invalid?query"] {
            XCTAssertFalse(APIBaseURLPolicy.permits(url, debug: true))
        }
    }

    func test_signIn_requiresEmailAndPassword() {
        XCTAssertFalse(OnboardingValidation.signIn(email: "", password: ""))
        XCTAssertFalse(OnboardingValidation.signIn(email: "alex@example.com", password: "short"))
        XCTAssertTrue(OnboardingValidation.signIn(email: "alex@example.com", password: "password1"))
    }

    func test_joinCircle_requiresCircleIdOnly() {
        XCTAssertFalse(OnboardingValidation.joinCircle(circleId: "   "))
        XCTAssertTrue(OnboardingValidation.joinCircle(circleId: "circle-123"))
    }

    func test_createCircle_requiresCircleName() {
        XCTAssertFalse(OnboardingValidation.createCircle(circleName: ""))
        XCTAssertTrue(OnboardingValidation.createCircle(circleName: "Family"))
    }

    func test_supportedCreateAccountProviders_includeEmailGoogleFacebookApple() {
        XCTAssertEqual(AuthProvider.allCases, [.email, .google, .facebook, .apple])
    }

    func test_signUp_requiresAcceptedTermsAndMatchingPasswords() {
        XCTAssertFalse(
            OnboardingValidation.signUp(
                name: "Alex",
                email: "alex@example.com",
                password: "password1",
                confirmPassword: "password1",
                acceptedTerms: false
            )
        )

        XCTAssertTrue(
            OnboardingValidation.signUp(
                name: "Alex",
                email: "alex@example.com",
                password: "password1",
                confirmPassword: "password1",
                acceptedTerms: true
            )
        )
    }

    func test_termsDocument_hasActiveVersionAndRequiredSafetyCopy() {
        XCTAssertEqual(CareLoopLegalDocument.termsVersion, "careloop-terms-2026-05-28")
        XCTAssertTrue(CareLoopLegalDocument.termsSections.contains { $0.body.contains("not an emergency response service") })
        XCTAssertTrue(CareLoopLegalDocument.termsSections.contains { $0.body.contains("Premium applies per care receiver") })
    }

    func test_resetPassword_requiresMatchingStrongPasswords() {
        XCTAssertFalse(OnboardingValidation.resetPassword(password: "short", confirmPassword: "short"))
        XCTAssertFalse(OnboardingValidation.resetPassword(password: "password1", confirmPassword: "password2"))
        XCTAssertTrue(OnboardingValidation.resetPassword(password: "password1", confirmPassword: "password1"))
    }

    func test_socialProviderHelperText_mentionsAccountAccess() {
        XCTAssertTrue(OnboardingValidation.helperText(for: .google).contains("CareLoop account"))
        XCTAssertTrue(OnboardingValidation.helperText(for: .facebook).contains("CareLoop account"))
        XCTAssertTrue(OnboardingValidation.helperText(for: .apple).contains("CareLoop account"))
    }

    func test_authCallbackParsing_requiresOneCodeAndRejectsProfileFields() throws {
        let config = try AuthProviderConfiguration.load(provider: .google)
        let query = try XCTUnwrap(URLComponents(url: config.url, resolvingAgainstBaseURL: false)?.queryItems)
        XCTAssertTrue(query.contains(.init(name: "code_challenge_method", value: "S256")))
        XCTAssertTrue(query.contains(.init(name: "code_challenge", value: AuthProviderConfiguration.challenge(for: config.codeVerifier))))
        XCTAssertFalse(config.url.absoluteString.contains(config.codeVerifier))
        let code = String(repeating: "x", count: 43)
        let callback = "careloop://auth?code=" + code
        let payload = try config.parseCallback(url: XCTUnwrap(URL(string: callback)))
        XCTAssertEqual(payload.exchangeCode, code)
        XCTAssertEqual(payload.codeVerifier, config.codeVerifier)
        for invalid in ["careloop://auth?email=alex%40example.com&name=Alex%20Caregiver",
                        "careloop://other?code=" + code, callback + "&code=" + code,
                        callback + "&access_token=unexpected", "careloop://auth?error=untrusted"] {
            XCTAssertThrowsError(try config.parseCallback(url: XCTUnwrap(URL(string: invalid))))
        }
    }
}
