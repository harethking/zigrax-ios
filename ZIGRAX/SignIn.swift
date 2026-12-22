import UIKit
import AuthenticationServices
import CryptoKit

/// "Continue with Apple" and "Continue with Google" for the sign-in screen. Both answer the page with the same
/// JSON as the Android app ({ok,token,email,name} or {ok:false,why,...}); the page trades the ID token with the
/// server for a session. No password is ever seen, and no secret is stored in the app.
///  • Apple: the system's own sheet (ASAuthorizationAppleIDProvider).
///  • Google: Google's page in the system's secure sign-in window, with PKCE (an iOS client has no secret).
final class SignIn: NSObject, ASAuthorizationControllerDelegate, ASAuthorizationControllerPresentationContextProviding, ASWebAuthenticationPresentationContextProviding {
    static let shared = SignIn()
    weak var host: WebViewController?
    private var web: ASWebAuthenticationSession?
    private var apple: ASAuthorizationController?

    private static let googleClient = (Bundle.main.object(forInfoDictionaryKey: "ZXGoogleClientID") as? String) ?? ""
    static var googleReady: Bool { googleClient.hasSuffix(".apps.googleusercontent.com") }

    private func answer(_ o: [String: Any]) {
        DispatchQueue.main.async {
            guard let d = try? JSONSerialization.data(withJSONObject: o), let s = String(data: d, encoding: .utf8) else { return }
            self.host?.callPage("zxGoogleEvent", s)
        }
    }
    private func fail(_ why: String, _ type: String, _ msg: String = "") { answer(["ok": false, "why": why, "type": type, "msg": String(msg.prefix(300))]) }

    func presentationAnchor(for c: ASAuthorizationController) -> ASPresentationAnchor { host?.view.window ?? ASPresentationAnchor() }
    func presentationAnchor(for s: ASWebAuthenticationSession) -> ASPresentationAnchor { host?.view.window ?? ASPresentationAnchor() }

    // MARK: Apple

    func startApple(nonce: String) {
        let r = ASAuthorizationAppleIDProvider().createRequest()
        r.requestedScopes = [.fullName, .email]
        if !nonce.isEmpty { r.nonce = nonce }
        let c = ASAuthorizationController(authorizationRequests: [r])
        c.delegate = self
        c.presentationContextProvider = self
        apple = c
        c.performRequests()
    }

    func authorizationController(controller: ASAuthorizationController, didCompleteWithAuthorization a: ASAuthorization) {
        apple = nil
        guard let c = a.credential as? ASAuthorizationAppleIDCredential, let d = c.identityToken, let t = String(data: d, encoding: .utf8) else {
            fail("other", "apple", "no token"); return
        }
        let name = [c.fullName?.givenName, c.fullName?.familyName].compactMap { $0 }.joined(separator: " ")
        answer(["ok": true, "token": t, "email": c.email ?? "", "name": name])
    }

    func authorizationController(controller: ASAuthorizationController, didCompleteWithError error: Error) {
        apple = nil
        let e = error as NSError
        fail(e.code == ASAuthorizationError.canceled.rawValue ? "cancel" : "other", "apple \(e.code)", e.localizedDescription)
    }

    // MARK: Google

    private static func b64url(_ d: Data) -> String {
        d.base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }
    private static func random(_ n: Int) -> String { b64url(Data((0..<n).map { _ in UInt8.random(in: 0...255) })) }

    func startGoogle(nonce: String) {
        guard Self.googleReady else { fail("setup", "no_client_id"); return }
        let id = Self.googleClient
        let scheme = id.split(separator: ".").reversed().joined(separator: ".")   // com.googleusercontent.apps.…
        let redirect = scheme + ":/oauth2redirect"
        let verifier = Self.random(48), state = Self.random(18)
        var u = URLComponents(string: "https://accounts.google.com/o/oauth2/v2/auth")!
        u.queryItems = [
            .init(name: "client_id", value: id), .init(name: "redirect_uri", value: redirect), .init(name: "response_type", value: "code"),
            .init(name: "scope", value: "openid email profile"), .init(name: "state", value: state),
            .init(name: "code_challenge", value: Self.b64url(Data(SHA256.hash(data: Data(verifier.utf8))))),
            .init(name: "code_challenge_method", value: "S256"), .init(name: "prompt", value: "select_account"),
        ]
        if !nonce.isEmpty { u.queryItems?.append(.init(name: "nonce", value: nonce)) }
        let s = ASWebAuthenticationSession(url: u.url!, callbackURLScheme: scheme) { [weak self] back, err in
            guard let self = self else { return }
            self.web = nil
            if let e = err as NSError? {
                self.fail(e.code == ASWebAuthenticationSessionError.canceledLogin.rawValue ? "cancel" : "other", "google \(e.code)", e.localizedDescription); return
            }
            let q = back.flatMap { URLComponents(url: $0, resolvingAgainstBaseURL: false)?.queryItems } ?? []
            func v(_ n: String) -> String? { q.first { $0.name == n }?.value }
            if let e = v("error") { self.fail(e == "access_denied" ? "cancel" : "other", "google", e); return }
            guard v("state") == state, let code = v("code") else { self.fail("other", "google", "state"); return }
            self.trade(code: code, verifier: verifier, id: id, redirect: redirect)
        }
        s.presentationContextProvider = self
        web = s
        if !s.start() { web = nil; fail("other", "google", "not started") }
    }

    private func trade(code: String, verifier: String, id: String, redirect: String) {
        var r = URLRequest(url: URL(string: "https://oauth2.googleapis.com/token")!)
        r.httpMethod = "POST"
        r.timeoutInterval = 20
        r.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        var ok = CharacterSet.alphanumerics; ok.insert(charactersIn: "-._~")
        let f = ["client_id": id, "code": code, "code_verifier": verifier, "redirect_uri": redirect, "grant_type": "authorization_code"]
        r.httpBody = f.map { $0.key + "=" + ($0.value.addingPercentEncoding(withAllowedCharacters: ok) ?? "") }.joined(separator: "&").data(using: .utf8)
        URLSession.shared.dataTask(with: r) { d, _, err in
            let j = d.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
            guard let t = j["id_token"] as? String else {
                self.fail("other", "google token", (j["error"] as? String) ?? err?.localizedDescription ?? "no token"); return
            }
            let c = Self.claims(t)
            self.answer(["ok": true, "token": t, "email": c["email"] as? String ?? "", "name": c["name"] as? String ?? ""])
        }.resume()
    }

    /// name and email for the "pick a username" box only; the server checks the token itself
    private static func claims(_ t: String) -> [String: Any] {
        let p = t.split(separator: "."); guard p.count == 3 else { return [:] }
        var b = p[1].replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while b.count % 4 != 0 { b += "=" }
        return Data(base64Encoded: b).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
    }
}
