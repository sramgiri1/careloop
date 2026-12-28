import CryptoKit
import Security
import AuthenticationServices
import Foundation
import UIKit

struct AuthCallbackPayload {
    let exchangeCode: String
    let codeVerifier: String
}

enum SocialAuthError: LocalizedError {
    case missingConfiguration
    case invalidConfiguration
    case callbackMissingData
    case provider(String)
    case cancelled

    var errorDescription: String? {
        switch self {
        case .missingConfiguration:
            return "Social sign-in is not configured yet."
        case .invalidConfiguration:
            return "Social sign-in URL is invalid."
        case .callbackMissingData:
            return "The provider returned without the account details CareLoop needs."
        case .provider(let message):
            return message
        case .cancelled:
            return "Sign-in was cancelled."
        }
    }
}

@MainActor
final class SocialAuthSession: NSObject, ObservableObject {
    @Published var activeProvider: AuthProvider?

    private var session: ASWebAuthenticationSession?

    func signIn(with provider: AuthProvider) async throws -> AuthCallbackPayload {
        guard provider != .email else {
            throw SocialAuthError.missingConfiguration
        }

        let config = try AuthProviderConfiguration.load(provider: provider)
        activeProvider = provider

        return try await withCheckedThrowingContinuation { continuation in
            let authSession = ASWebAuthenticationSession(
                url: config.url,
                callbackURLScheme: config.callbackScheme
            ) { callbackURL, error in
                self.activeProvider = nil
                self.session = nil

                if let error = error as? ASWebAuthenticationSessionError,
                   error.code == .canceledLogin {
                    continuation.resume(throwing: SocialAuthError.cancelled)
                    return
                }

                if let error {
                    continuation.resume(throwing: error)
                    return
                }

                guard let callbackURL else {
                    continuation.resume(throwing: SocialAuthError.callbackMissingData)
                    return
                }

                do {
                    continuation.resume(returning: try config.parseCallback(url: callbackURL))
                } catch {
                    continuation.resume(throwing: error)
                }
            }

            authSession.prefersEphemeralWebBrowserSession = true
            authSession.presentationContextProvider = self
            self.session = authSession

            if !authSession.start() {
                self.activeProvider = nil
                self.session = nil
                continuation.resume(throwing: SocialAuthError.invalidConfiguration)
            }
        }
    }
}

extension SocialAuthSession: ASWebAuthenticationPresentationContextProviding {
    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows)
            .first(where: \.isKeyWindow) ?? ASPresentationAnchor()
    }
}

struct AuthProviderConfiguration {
    let url: URL
    let callbackScheme: String
    let codeVerifier: String

    private static func base64URL(_ data: Data) -> String {
        data.base64EncodedString().replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }

    static func challenge(for verifier: String) -> String {
        base64URL(Data(SHA256.hash(data: Data(verifier.utf8))))
    }

    static func load(provider: AuthProvider) throws -> AuthProviderConfiguration {
        guard
            let baseURL = Bundle.main.object(forInfoDictionaryKey: "API_BASE_URL") as? String,
            !baseURL.isEmpty,
            let callbackScheme = Bundle.main.object(forInfoDictionaryKey: "AUTH_CALLBACK_SCHEME") as? String,
            callbackScheme == "careloop"
        else {
            throw SocialAuthError.missingConfiguration
        }

        let slug = switch provider {
        case .email: "email"
        case .google: "google"
        case .facebook: "facebook"
        case .apple: "apple"
        }

        guard var components = URLComponents(string: baseURL) else {
            throw SocialAuthError.invalidConfiguration
        }
        components.path = "/auth/oauth/\(slug)/start"
        var bytes = [UInt8](repeating: 0, count: 32)
        guard SecRandomCopyBytes(kSecRandomDefault, 32, &bytes) == errSecSuccess else {
            throw SocialAuthError.invalidConfiguration
        }
        let verifier = base64URL(Data(bytes))
        components.queryItems = [
            URLQueryItem(name: "code_challenge", value: challenge(for: verifier)),
            URLQueryItem(name: "code_challenge_method", value: "S256"),
            URLQueryItem(name: "callback_scheme", value: callbackScheme)
        ]

        guard let url = components.url else {
            throw SocialAuthError.invalidConfiguration
        }

        return AuthProviderConfiguration(url: url, callbackScheme: callbackScheme, codeVerifier: verifier)
    }

    func parseCallback(url: URL) throws -> AuthCallbackPayload {
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              components.scheme == callbackScheme, components.host == "auth",
              components.port == nil, components.user == nil, components.password == nil,
              components.path.isEmpty, components.fragment == nil,
              let items = components.queryItems, items.count == 1, items[0].name == "code",
              let code = items[0].value, code.utf8.count == 43,
              code.range(of: "^[A-Za-z0-9_-]{43}$", options: .regularExpression) != nil else {
            throw SocialAuthError.callbackMissingData
        }
        return AuthCallbackPayload(exchangeCode: code, codeVerifier: codeVerifier)
    }
}
