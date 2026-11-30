import Foundation
import Observation

struct AuthSession: Codable, Equatable {
    var accessToken: String
    var refreshToken: String
    var expiresAt: Date
    var userId: String
    var email: String
}

enum AuthError: LocalizedError {
    case invalidCredentials
    case emailNotConfirmed
    case sessionExpired
    case server(String)
    case network

    var errorDescription: String? {
        switch self {
        case .invalidCredentials: return "Correo o contraseña incorrectos."
        case .emailNotConfirmed:  return "Tienes que confirmar tu correo primero."
        case .sessionExpired:     return "La sesión venció. Vuelve a entrar."
        case .server(let m):      return m
        case .network:            return "Sin conexión con Supabase."
        }
    }
}

/// Login con mail y contraseña contra Supabase Auth, por REST. Es el mismo
/// método que usa tu cuenta en la web.
@MainActor
@Observable
final class AuthService {
    private(set) var session: AuthSession?

    var isSignedIn: Bool { session != nil }

    init() {
        if let data = Keychain.load(),
           let saved = try? JSONDecoder().decode(AuthSession.self, from: data) {
            session = saved
        }
    }

    // MARK: - Entrar y salir

    func signIn(email: String, password: String) async throws {
        let body = ["email": email.trimmingCharacters(in: .whitespaces), "password": password]
        session = try await requestToken(grant: "password", body: body)
        persist()
    }

    /// Manda el mail de "¿Olvidaste tu contraseña?". El enlace abre la web,
    /// que muestra dónde elegir la nueva; después se entra aquí con ella.
    func sendPasswordReset(email: String) async throws {
        var comps = URLComponents(url: SupabaseConfig.url.appendingPathComponent("auth/v1/recover"),
                                  resolvingAgainstBaseURL: false)!
        comps.queryItems = [URLQueryItem(name: "redirect_to", value: SupabaseConfig.webURL)]
        var req = URLRequest(url: comps.url!)
        req.httpMethod = "POST"
        req.setValue(SupabaseConfig.publishableKey, forHTTPHeaderField: "apikey")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONEncoder().encode(["email": email.trimmingCharacters(in: .whitespaces)])
        let response: URLResponse
        do {
            (_, response) = try await URLSession.shared.data(for: req)
        } catch {
            throw AuthError.network
        }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if status == 429 { throw AuthError.server("Ya se mandó uno hace poco. Espera un minuto y vuelve a intentar.") }
        guard (200..<300).contains(status) else { throw AuthError.server("No se pudo enviar el correo (error \(status)).") }
    }

    func signOut() {
        session = nil
        Keychain.delete()
    }

    /// Un token válido para llamar a la base; si está por vencer, lo renueva.
    func validAccessToken() async throws -> String {
        guard let current = session else { throw AuthError.sessionExpired }
        if current.expiresAt.timeIntervalSinceNow > 60 { return current.accessToken }
        return try await refresh()
    }

    /// La renovación en curso. El token de renovación sirve una sola vez: si
    /// dos pedidos lo usaran a la vez, el segundo fallaría y cerraba la sesión.
    /// Ahora todos esperan a la misma.
    private var refreshTask: Task<String, Error>?

    @discardableResult
    func refresh() async throws -> String {
        if let enCurso = refreshTask { return try await enCurso.value }
        let tarea = Task { [weak self] () throws -> String in
            guard let self else { throw AuthError.sessionExpired }
            return try await self.performRefresh()
        }
        refreshTask = tarea
        defer { if refreshTask == tarea { refreshTask = nil } }
        return try await tarea.value
    }

    private func performRefresh() async throws -> String {
        guard let current = session else { throw AuthError.sessionExpired }
        do {
            let renewed = try await requestToken(
                grant: "refresh_token",
                body: ["refresh_token": current.refreshToken]
            )
            session = renewed
            persist()
            return renewed.accessToken
        } catch AuthError.sessionExpired {
            // El servidor dijo, con todas las letras, que el token de
            // renovación ya no sirve: hay que volver a entrar.
            signOut()
            throw AuthError.sessionExpired
        }
        // Cualquier otro fallo (sin red, el servidor caído, demasiados
        // pedidos) no cierra la sesión: se reintenta en la próxima vuelta.
    }

    // MARK: - Red

    private struct TokenResponse: Decodable {
        let access_token: String
        let refresh_token: String
        let expires_in: Double
        let user: User
        struct User: Decodable { let id: String; let email: String? }
    }

    private struct ErrorResponse: Decodable {
        let error: String?
        let error_description: String?
        let error_code: String?
        let msg: String?
    }

    private func requestToken(grant: String, body: [String: String]) async throws -> AuthSession {
        var comps = URLComponents(url: SupabaseConfig.url.appendingPathComponent("auth/v1/token"),
                                  resolvingAgainstBaseURL: false)!
        comps.queryItems = [URLQueryItem(name: "grant_type", value: grant)]
        var req = URLRequest(url: comps.url!)
        req.httpMethod = "POST"
        req.setValue(SupabaseConfig.publishableKey, forHTTPHeaderField: "apikey")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONEncoder().encode(body)

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await URLSession.shared.data(for: req)
        } catch {
            throw AuthError.network
        }

        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else {
            let err = try? JSONDecoder().decode(ErrorResponse.self, from: data)
            let code = err?.error_code ?? err?.error ?? ""
            if code == "email_not_confirmed" { throw AuthError.emailNotConfirmed }
            if grant == "refresh_token" {
                // Sólo estos códigos significan "esta sesión murió".
                let muerta: Set<String> = [
                    "invalid_grant", "refresh_token_not_found", "refresh_token_already_used",
                    "session_not_found", "session_expired", "user_not_found", "user_banned"
                ]
                if muerta.contains(code) { throw AuthError.sessionExpired }
                throw AuthError.server(err?.msg ?? err?.error_description ?? "Error \(status) al renovar la sesión.")
            }
            if code == "invalid_credentials" || code == "invalid_grant" { throw AuthError.invalidCredentials }
            throw AuthError.server(err?.msg ?? err?.error_description ?? "Error \(status) al entrar.")
        }

        let token = try JSONDecoder().decode(TokenResponse.self, from: data)
        return AuthSession(
            accessToken: token.access_token,
            refreshToken: token.refresh_token,
            expiresAt: Date().addingTimeInterval(token.expires_in),
            userId: token.user.id,
            email: token.user.email ?? body["email"] ?? session?.email ?? ""
        )
    }

    private func persist() {
        guard let session, let data = try? JSONEncoder().encode(session) else { return }
        Keychain.save(data)
    }
}
