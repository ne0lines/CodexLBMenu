import AuthenticationServices
import CryptoKit
import AVFoundation
import UniformTypeIdentifiers
import Cocoa
import SQLite3
import Foundation
import Security
import ServiceManagement
import UserNotifications

private let defaultBaseURL = MenuProfile.baseURL
private let appDisplayName = "Codex LB Menu"
private let serverVersionMenuItemIdentifier = NSUserInterfaceItemIdentifier("codexLBServerVersion")

private enum SavedLoginRole: String {
    case admin
    case guest
}

private final class SettingsStore {
    private let defaults = UserDefaults.standard
    private let notificationsKey = "codexLBNotificationsEnabled"
    static var limits: ColorLimits {
        get {
            let pair = UserDefaults.standard.array(forKey: "quotaColorLimits") as? [Int]
            guard let pair, pair.count == 2 else { return ColorLimits() }
            return ColorLimits(amber: pair[0], green: pair[1])
        }
        set { UserDefaults.standard.set([newValue.amber, newValue.green], forKey: "quotaColorLimits") }
    }

    private let colorModeKey = "codexLBStatusBarColorMode"
    private let loginRolesKey = "codexLBLoginRolesByURL"
    private let componentsKey = "codexLBStatusBarComponents"
    private let meterStyleKey = "codexLBMeterStyle"
    private let showPrimaryKey = "codexLBStatusBarShowPrimary"
    private let showSecondaryKey = "codexLBStatusBarShowSecondary"
    private let showUsageKey = "codexLBShowUsageSummary"
    private let usagePeriodKey = "codexLBUsagePeriod"
    private let themeKey = "codexLBTheme"
    private let chartStyleKey = "codexLBUsageChartStyle"
    private let sortKey = "codexLBAccountSort"
    private let filterKey = "codexLBAccountFilter"
    private let hotKeyKey = "codexLBGlobalHotKey"
    private let creditAlertKey = "codexLBCreditExpiryAlerted"

    var accountSort: AccountSortOrder {
        get { defaults.string(forKey: sortKey).flatMap(AccountSortOrder.init(rawValue:)) ?? .status }
        set { defaults.set(newValue.rawValue, forKey: sortKey) }
    }

    var accountFilter: AccountFilter {
        get { defaults.string(forKey: filterKey).flatMap(AccountFilter.init(rawValue:)) ?? .all }
        set { defaults.set(newValue.rawValue, forKey: filterKey) }
    }

    var globalHotKeyEnabled: Bool {
        get { defaults.object(forKey: hotKeyKey) as? Bool ?? true }
        set { defaults.set(newValue, forKey: hotKeyKey) }
    }

    /// Credit batches already warned about (see `resetCreditExpiryAlertKey`); pruned to the last 200.
    var alertedCreditExpiries: [String] {
        get { defaults.stringArray(forKey: creditAlertKey) ?? [] }
        set { defaults.set(Array(newValue.suffix(200)), forKey: creditAlertKey) }
    }

    var usageChartStyle: UsageChartStyle {
        get { defaults.string(forKey: chartStyleKey).flatMap(UsageChartStyle.init(rawValue:)) ?? .area }
        set { defaults.set(newValue.rawValue, forKey: chartStyleKey) }
    }
    private let brightnessKey = "codexLBBrightness"

    var theme: AppTheme {
        get { defaults.string(forKey: themeKey).flatMap(AppTheme.init(rawValue:)) ?? .system }
        set { defaults.set(newValue.rawValue, forKey: themeKey) }
    }

    /// 0...1, 0.5 is the default look.
    var brightness: Double {
        get { defaults.object(forKey: brightnessKey) as? Double ?? 0.5 }
        set { defaults.set(min(max(newValue, 0), 1), forKey: brightnessKey) }
    }
    private let skippedVersionKey = "codexLBSkippedAppVersion"
    private let notifiedServerVersionKey = "codexLBNotifiedServerVersion"
    private let includePrereleasesKey = "codexLBIncludePrereleases"

    var statusBarComponents: StatusBarComponents {
        get {
            if let raw = defaults.string(forKey: componentsKey) {
                return StatusBarComponents(rawValue: raw)
            }
            // A stored pre-0.4 style key maps Meter -> usage bar, Text -> none. A fresh install has
            // neither key and keeps the struct's defaults (usage bar on, chart off).
            let legacy = defaults.string(forKey: "codexLBStatusBarStyle")
            let components = legacy.map { StatusBarComponents(usage: $0 != "text", chart: false) } ?? StatusBarComponents()
            defaults.set(components.rawValue, forKey: componentsKey)
            defaults.removeObject(forKey: "codexLBStatusBarStyle")
            defaults.removeObject(forKey: "codexLBStatusBarShowAccountCount")
            return components
        }
        set { defaults.set(newValue.rawValue, forKey: componentsKey) }
    }

    var meterStyle: MeterStyle {
        get {
            guard let raw = defaults.string(forKey: meterStyleKey) else {
                return .combined
            }
            // "bars" merged into "pill" (one rounded bar per window) in 0.4.
            if raw == "bars" {
                return .combined
            }
            return MeterStyle(rawValue: raw) ?? .combined
        }
        set { defaults.set(newValue.rawValue, forKey: meterStyleKey) }
    }

    private let accountsSortKey = "codexLBAccountsSort"

    /// Orders the accounts meter (usage, name, or server order).
    var accountsSort: AccountMeterSort {
        get { defaults.string(forKey: accountsSortKey).flatMap(AccountMeterSort.init(rawValue:)) ?? .usage }
        set { defaults.set(newValue.rawValue, forKey: accountsSortKey) }
    }

    var statusBarItems: StatusBarItems {
        get {
            StatusBarItems(
                primary: defaults.object(forKey: showPrimaryKey) as? Bool ?? true,
                secondary: defaults.object(forKey: showSecondaryKey) as? Bool ?? true
            )
        }
        set {
            defaults.set(newValue.primary, forKey: showPrimaryKey)
            defaults.set(newValue.secondary, forKey: showSecondaryKey)
        }
    }

    var showUsageSummary: Bool {
        get { defaults.object(forKey: showUsageKey) as? Bool ?? true }
        set { defaults.set(newValue, forKey: showUsageKey) }
    }

    var usagePeriod: UsagePeriod {
        get { defaults.string(forKey: usagePeriodKey).flatMap(UsagePeriod.init(rawValue:)) ?? .week }
        set { defaults.set(newValue.rawValue, forKey: usagePeriodKey) }
    }

    var baseURLString: String { defaultBaseURL }

    /// Defaults to warnings-only: plain text unless something needs attention.
    var statusBarColorMode: StatusBarColorMode {
        get {
            defaults.string(forKey: colorModeKey).flatMap(StatusBarColorMode.init(rawValue:)) ?? .meterOnly
        }
        set {
            defaults.set(newValue.rawValue, forKey: colorModeKey)
        }
    }

    /// Defaults to on; stored explicitly once the user toggles it.
    var notificationsEnabled: Bool {
        get {
            defaults.object(forKey: notificationsKey) as? Bool ?? true
        }
        set {
            defaults.set(newValue, forKey: notificationsKey)
        }
    }

    func loginRole(for baseURL: String) -> SavedLoginRole {
        let roles = defaults.dictionary(forKey: loginRolesKey)
        return SavedLoginRole(rawValue: roles?[baseURL] as? String ?? "") ?? .admin
    }

    func setLoginRole(_ role: SavedLoginRole, for baseURL: String) {
        var roles = defaults.dictionary(forKey: loginRolesKey) ?? [:]
        roles[baseURL] = role.rawValue
        defaults.set(roles, forKey: loginRolesKey)
    }

}

private enum DashboardPasswordStore {
    private static func query(for role: SavedLoginRole, baseURL: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "local.codex-lb.statusbar.\(role.rawValue)-password",
            kSecAttrAccount as String: baseURL
        ]
    }

    static func read(_ role: SavedLoginRole, for baseURL: String) -> String? {
        let lookup = query(for: role, baseURL: baseURL).merging([
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]) { _, new in new }
        var result: CFTypeRef?
        guard SecItemCopyMatching(lookup as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data else {
            return nil
        }
        return String(data: data, encoding: .utf8)
    }

    static func save(_ password: String, role: SavedLoginRole, for baseURL: String) -> OSStatus {
        let query = query(for: role, baseURL: baseURL)
        let attributes: [String: Any] = [kSecValueData as String: Data(password.utf8)]
        let status = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        if status == errSecItemNotFound {
            return SecItemAdd(query.merging(attributes) { _, new in new } as CFDictionary, nil)
        }
        return status
    }

    /// Attribute-only lookup: doesn't read the secret, so it never triggers a Keychain access prompt.
    static func hasAny(for baseURL: String) -> Bool {
        [SavedLoginRole.admin, .guest].contains { role in
            let lookup = query(for: role, baseURL: baseURL).merging([
                kSecReturnAttributes as String: true,
                kSecMatchLimit as String: kSecMatchLimitOne,
            ]) { _, new in new }
            return SecItemCopyMatching(lookup as CFDictionary, nil) == errSecSuccess
        }
    }

    static func delete(_ role: SavedLoginRole, for baseURL: String) -> OSStatus {
        let status = SecItemDelete(query(for: role, baseURL: baseURL) as CFDictionary)
        return status == errSecItemNotFound ? errSecSuccess : status
    }
}

private enum ClientError: LocalizedError {
    case invalidURL(String)
    case unauthorized
    case server(statusCode: Int, body: String)
    case transport(String)

    var errorDescription: String? {
        switch self {
        case .invalidURL(let url):
            return "Invalid URL: \(url)"
        case .unauthorized:
            return "Unlock accounts in Settings"
        case .server(let statusCode, let body):
            if body.isEmpty {
                return "Server returned HTTP \(statusCode)"
            }
            return "Server returned HTTP \(statusCode): \(body)"
        case .transport(let message):
            return message
        }
    }
}

private struct AuthSession: Decodable {
    let authenticated: Bool
    let passwordRequired: Bool
    let totpRequiredOnLogin: Bool
    let guestAccessEnabled: Bool
    let guestPasswordRequired: Bool
    let role: String
}

private struct MainAccount: Codable, Equatable {
    var digest: String
    let reserve: Int
    let buffer: Int

    static func digest(for id: String) -> String {
        SHA256.hash(data: Data(id.utf8)).map { String(format: "%02x", $0) }.joined()
    }
}

private struct DashboardOverview: Decodable {
    let lastSyncAt: Date?
    var accounts: [AccountSummary]

    mutating func markCurrent(_ id: String?) {
        for index in accounts.indices {
            accounts[index].isCurrent = accounts[index].accountId == id
        }
    }
    // Optional so an older/newer server shape never breaks the account list.
    let summary: OverviewSummary?
    let trends: OverviewTrends?
}

private enum AccountActivity {
    static let path = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".codex-lb/store.db")

    static func latest(in db: OpaquePointer) -> String? {
        // Only completed foreground traffic should move the indicator.
        let sql = """
            SELECT account_id FROM request_logs
            WHERE request_kind = 'normal' AND status = 'success'
              AND deleted_at IS NULL AND account_id IS NOT NULL
            ORDER BY requested_at DESC, id DESC LIMIT 1
            """
        var statement: OpaquePointer?
        defer { sqlite3_finalize(statement) }
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK,
              sqlite3_step(statement) == SQLITE_ROW, let id = sqlite3_column_text(statement, 0)
        else { return nil }
        return String(cString: id)
    }

    static func load() async -> String? {
        await Task.detached(priority: .utility) { () -> String? in
            var connection: OpaquePointer?
            defer { sqlite3_close(connection) }
            guard sqlite3_open_v2(path.path, &connection, SQLITE_OPEN_READONLY, nil) == SQLITE_OK,
                  let db = connection else { return nil }
            sqlite3_busy_timeout(db, 500)
            return latest(in: db)
        }.value
    }
}

/// Preview reads display fields only. Never copy tokens into the disposable engine.
private enum PreviewAccounts {
    static func read(from file: URL) throws -> DashboardOverview {
        var connection: OpaquePointer?
        let result = sqlite3_open_v2(file.path, &connection, SQLITE_OPEN_READONLY, nil)
        defer { sqlite3_close(connection) }
        guard result == SQLITE_OK, let db = connection, sqlite3_db_readonly(db, "main") == 1 else {
            throw ClientError.transport("Could not open the local account list read-only.")
        }
        sqlite3_busy_timeout(db, 1500)
        let joins = ["p": ("primary", 300), "w": ("secondary", 10080), "m": ("monthly", 43200)].map { key, window in
                """
                LEFT JOIN usage_history \(key) ON \(key).id = (
                    SELECT id FROM usage_history WHERE account_id = a.id AND "window" = '\(window.0)'
                    ORDER BY recorded_at DESC, id DESC LIMIT 1
                ) AND \(key).window_minutes = \(window.1) AND \(key).reset_at > unixepoch()
                  AND \(key).used_percent BETWEEN 0 AND 100
                """
            }.joined(separator: "\n")
        let sql = """
            SELECT json_object('accounts', json_group_array(json_object(
                'accountId', a.id, 'email', a.email, 'alias', a.alias,
                'displayName', coalesce(nullif(a.alias, ''), a.email),
                'planType', a.plan_type, 'status', a.status,
                'usage', json_object(
                    'primaryRemainingPercent', 100 - p.used_percent,
                    'secondaryRemainingPercent', 100 - w.used_percent,
                    'monthlyRemainingPercent', 100 - m.used_percent),
                'resetAtPrimary', p.reset_at, 'resetAtSecondary', w.reset_at, 'resetAtMonthly', m.reset_at,
                'windowMinutesPrimary', p.window_minutes, 'windowMinutesSecondary', w.window_minutes,
                'windowMinutesMonthly', m.window_minutes
            )))
            FROM (SELECT id, email, alias, plan_type, status FROM accounts
                  WHERE delete_requested_at IS NULL ORDER BY created_at) a
            \(joins)
            """
        var statement: OpaquePointer?
        defer { sqlite3_finalize(statement) }
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK,
              sqlite3_step(statement) == SQLITE_ROW, let bytes = sqlite3_column_text(statement, 0) else {
            throw ClientError.transport("Could not read the local account list.")
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        var snapshot = try decoder.decode(DashboardOverview.self, from: Data(bytes: bytes, count: Int(sqlite3_column_bytes(statement, 0))))
        snapshot.markCurrent(AccountActivity.latest(in: db))
        return snapshot
    }

    static func load() async throws -> DashboardOverview {
        let path = AccountActivity.path
        return try await Task.detached(priority: .utility) { try read(from: path) }.value
    }
}


private struct AccountAliasResponse: Decodable {
    let accountId: String
    let alias: String?
}

private struct AccountLimitWarmupResponse: Decodable {
    let status: String
    let enabled: Bool
}

private struct LogoutResponse: Decodable {
    let status: String?
}

private struct OverviewSummary: Decodable {
    let cost: OverviewCost?
    let metrics: OverviewMetrics?
}

private struct OverviewCost: Decodable {
    let currency: String?
    let totalUsd: Double?
}

private struct OverviewMetrics: Decodable {
    let requests: Int?
    let tokens: Int?
    let cachedInputTokens: Int?
    let errorRate: Double?
}

private struct OverviewTrends: Decodable {
    let tokens: [TrendPoint]?
    let cost: [TrendPoint]?
}

private struct TrendPoint: Decodable {
    let t: Date
    let v: Double
}

private struct AccountSummary: Decodable {
    var isCurrent: Bool?
    var presentation: AccountStatusPresentation {
        accountStatusPresentation(status, isCurrent: isCurrent == true)
    }
    let accountId: String
    let email: String
    let alias: String?
    let displayName: String
    let planType: String
    let status: String
    var usage: AccountUsage?
    var withheld: Int { displayHold ?? 0 }
    private var displayHold: Int?

    func forDisplay(_ main: MainAccount?) -> Self {
        guard let main, main.digest == MainAccount.digest(for: accountId),
              (windowMinutesPrimary ?? 300) == 300,
              let usable = QuotaTotal.usable(usage?.primaryRemainingPercent, withholding: main.reserve + main.buffer)
        else { return self }
        var copy = self
        copy.displayHold = main.reserve + main.buffer
        copy.usage?.primaryRemainingPercent = usable
        return copy
    }
    let resetAtPrimary: Date?
    let resetAtSecondary: Date?
    let resetAtMonthly: Date?
    let windowMinutesPrimary: Int?
    let windowMinutesSecondary: Int?
    let windowMinutesMonthly: Int?
    let lastRefreshAt: Date?
    let deactivationReason: String?
    let securityWorkAuthorized: Bool?
    let limitWarmupEnabled: Bool?
    let limitWarmup: AccountLimitWarmupStatus?
    let availableResetCredits: Int?
    let resetCreditNearestExpiresAt: Date?
    /// Purchased credit balance the server reports alongside the quota windows (`creditsBalance`),
    /// with `creditsUnlimited` marking accounts that have no cap to count down.
    let creditsHas: Bool?
    let creditsUnlimited: Bool?
    let creditsBalance: Double?
}

private struct AccountUsage: Decodable {
    var primaryRemainingPercent: Double?
    let secondaryRemainingPercent: Double?
    let monthlyRemainingPercent: Double?
}

private struct AccountLimitWarmupStatus: Decodable {
    let window: String
    let status: String
    let model: String
    let attemptedAt: Date
    let completedAt: Date?
}

private struct AccountActionResponse: Decodable {
    let status: String
}

private struct ResetCreditItem: Decodable {
    let id: String
    let status: String?
    let expiresAt: Date?
}

private struct ResetCreditsSnapshot: Decodable {
    let availableCount: Int
    let nearestExpiresAt: Date?
    let credits: [ResetCreditItem]
}

/// Live reset-credit count for one account (`/api/accounts/{id}/usage-reset-credits`). The server
/// answers this from a fresh upstream read of the account's usage, unlike the replica-local snapshot
/// the overview carries — which is how the dashboard shows a count the overview reports as zero.
private struct UsageResetCreditsResponse: Decodable {
    struct Credits: Decodable {
        let availableCount: Int
    }

    let rateLimitResetCredits: Credits
}

private struct ResetCreditConsumeResponse: Decodable {
    let code: String?
    let windowsReset: Int?
    let redeemedAt: Date?
}

private struct OAuthStartResponse: Decodable {
    let flowId: String?
    let method: String
    let authorizationUrl: String?
    let callbackUrl: String?
    let verificationUrl: String?
    let userCode: String?
    let deviceAuthId: String?
    let intervalSeconds: Int?
    let expiresInSeconds: Int?
}

private struct OAuthStatusResponse: Decodable {
    let status: String
    let errorMessage: String?
}

private struct OAuthCompleteResponse: Decodable {
    let status: String
}

private struct OAuthManualCallbackResponse: Decodable {
    let status: String
    let errorMessage: String?
}

private enum AccountMutation {
    case pause
    case reactivate
    case alias(String?)
    case limitWarmup(Bool)
    case resetCredit
    case reauth
}

@MainActor
private final class CodexLBClient {
    private let engine: EmbeddedEngine
    private let settings: SettingsStore
    private let session: URLSession
    private let decoder: JSONDecoder
    private(set) var serverVersion: String?

    init(settings: SettingsStore, engine: EmbeddedEngine) {
        self.engine = engine
        self.settings = settings
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpCookieAcceptPolicy = .always
        configuration.httpShouldSetCookies = true
        configuration.timeoutIntervalForRequest = 10
        self.session = URLSession(configuration: configuration)
        self.decoder = JSONDecoder.codexLBDecoder()
    }

    func getSession() async throws -> AuthSession {
        try await request(path: "/api/dashboard-auth/session")
    }

    func mainAccount() async throws -> MainAccount {
        if MenuProfile.preview, let data = UserDefaults.standard.data(forKey: "previewMainPolicy"),
           let policy = try? JSONDecoder().decode(MainAccount.self, from: data) {
            return policy
        }
        var main: MainAccount = try await request(path: "/api/menu/main-account")
        if MenuProfile.preview, let saved = UserDefaults.standard.string(forKey: "previewMainDigest") {
            main.digest = saved
        }
        return main
    }

    func changeMainAccount(_ id: String, reserve: Int, buffer: Int) async throws -> MainAccount {
        if MenuProfile.preview {
            let main = MainAccount(digest: MainAccount.digest(for: id), reserve: reserve, buffer: buffer)
            UserDefaults.standard.set(try JSONEncoder().encode(main), forKey: "previewMainPolicy")
            return main
        }
        let payload = try JSONSerialization.data(withJSONObject: ["accountId": id, "reserve": reserve, "buffer": buffer])
        return try await request(path: "/api/menu/main-account", method: "PUT", body: payload)
    }

    func fetchOverview() async throws -> DashboardOverview {
        try await request(path: "/api/dashboard/overview?timeframe=\(settings.usagePeriod.rawValue)")
    }

    func loginPassword(_ password: String) async throws -> AuthSession {
        let payload = try JSONSerialization.data(withJSONObject: ["password": password], options: [])
        return try await request(path: "/api/dashboard-auth/password/login", method: "POST", body: payload)
    }

    func setAlias(accountId: String, alias: String?) async throws {
        let payload = try JSONSerialization.data(withJSONObject: ["alias": alias as Any? ?? NSNull()], options: [])
        let _: AccountAliasResponse = try await request(
            path: "/api/accounts/\(encodedPathComponent(accountId))/alias", method: "PUT", body: payload)
    }

    func setLimitWarmup(accountId: String, enabled: Bool) async throws {
        let payload = try JSONSerialization.data(withJSONObject: ["enabled": enabled], options: [])
        let _: AccountLimitWarmupResponse = try await request(
            path: "/api/accounts/\(encodedPathComponent(accountId))/limit-warmup", method: "PUT", body: payload)
    }

    func logout() async throws {
        let _: LogoutResponse = try await request(path: "/api/dashboard-auth/logout", method: "POST")
    }

    func loginGuest(password: String?) async throws -> AuthSession {
        let body: Data?
        if let password, !password.isEmpty {
            body = try JSONSerialization.data(withJSONObject: ["password": password], options: [])
        } else {
            body = nil
        }
        return try await request(path: "/api/dashboard-auth/guest/login", method: "POST", body: body)
    }

    func verifyTotp(_ code: String) async throws -> AuthSession {
        let payload = try JSONSerialization.data(withJSONObject: ["code": code], options: [])
        return try await request(path: "/api/dashboard-auth/totp/verify", method: "POST", body: payload)
    }

    func pauseAccount(_ accountId: String) async throws {
        let _: AccountActionResponse = try await request(path: "/api/accounts/\(encodedPathComponent(accountId))/pause", method: "POST")
    }

    func reactivateAccount(_ accountId: String) async throws {
        let _: AccountActionResponse = try await request(path: "/api/accounts/\(encodedPathComponent(accountId))/reactivate", method: "POST")
    }

    /// Returns `nil` when the server has no cached reset-credit snapshot for the account yet.
    func getResetCredits(_ accountId: String) async throws -> ResetCreditsSnapshot? {
        try await request(path: "/api/accounts/\(encodedPathComponent(accountId))/rate-limit-reset-credits")
    }

    /// Live reset-credit count for an account. Used when the overview reports none: its value comes
    /// from a per-replica in-memory snapshot that can be empty while credits exist.
    func getUsageResetCredits(_ accountId: String) async throws -> Int {
        let response: UsageResetCreditsResponse = try await request(
            path: "/api/accounts/\(encodedPathComponent(accountId))/usage-reset-credits"
        )
        return max(0, response.rateLimitResetCredits.availableCount)
    }

    /// `redeemRequestId` makes the consume idempotent: retrying with the same id reuses the server-side pin.
    func consumeResetCredit(_ accountId: String, redeemRequestId: String) async throws -> ResetCreditConsumeResponse {
        let payload = try JSONSerialization.data(withJSONObject: ["redeemRequestId": redeemRequestId], options: [])
        return try await request(
            path: "/api/accounts/\(encodedPathComponent(accountId))/rate-limit-reset-credits/consume",
            method: "POST",
            body: payload
        )
    }

    func startOAuth(method: String, accountId: String?) async throws -> OAuthStartResponse {
        var fields = ["forceMethod": method]
        if let accountId { fields["accountId"] = accountId }
        let payload = try JSONSerialization.data(withJSONObject: fields)
        return try await request(path: "/api/oauth/start", method: "POST", body: payload)
    }

    func oauthStatus(flowId: String?) async throws -> OAuthStatusResponse {
        var path = "/api/oauth/status"
        if let flowId, let encoded = flowId.addingPercentEncoding(withAllowedCharacters: .urlQueryValueAllowed) {
            path += "?flowId=\(encoded)"
        }
        return try await request(path: path)
    }

    @discardableResult
    func completeOAuth(flowId: String?, deviceAuthId: String?, userCode: String?) async throws -> OAuthCompleteResponse {
        var body: [String: String] = [:]
        body["flowId"] = flowId
        body["deviceAuthId"] = deviceAuthId
        body["userCode"] = userCode
        let payload = try JSONSerialization.data(withJSONObject: body, options: [])
        return try await request(path: "/api/oauth/complete", method: "POST", body: payload)
    }

    func submitOAuthCallback(_ callbackURL: String, flowId: String?) async throws -> OAuthManualCallbackResponse {
        var body: [String: String] = ["callbackUrl": callbackURL]
        body["flowId"] = flowId
        let payload = try JSONSerialization.data(withJSONObject: body, options: [])
        return try await request(path: "/api/oauth/manual-callback", method: "POST", body: payload)
    }

    private func request<T: Decodable>(path: String, method: String = "GET", body: Data? = nil) async throws -> T {
        let url = try endpoint(path)
        if MenuProfile.preview && method != "GET" {
            throw ClientError.transport("Read-only preview.")
        }
        guard engine.running, let token = engine.access else {
            throw ClientError.transport("Local engine is offline.")
        }
        var request = URLRequest(url: url)
        request.setValue(token, forHTTPHeaderField: "X-Menu-Session")
        request.httpMethod = method
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let body {
            request.httpBody = body
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }

        do {
            let (data, response) = try await session.data(for: request)
            guard let httpResponse = response as? HTTPURLResponse else {
                throw ClientError.transport("Unexpected non-HTTP response")
            }
            serverVersion = httpResponse.value(forHTTPHeaderField: "X-App-Version")
            if httpResponse.statusCode == 401 {
                throw ClientError.unauthorized
            }
            guard (200..<300).contains(httpResponse.statusCode) else {
                throw ClientError.server(
                    statusCode: httpResponse.statusCode,
                    body: dashboardErrorMessage(from: data) ?? String(data: data.prefix(300), encoding: .utf8) ?? ""
                )
            }
            return try decoder.decode(T.self, from: data)
        } catch let error as ClientError {
            throw error
        } catch {
            throw ClientError.transport(error.localizedDescription)
        }
    }

    private func endpoint(_ path: String) throws -> URL {
        let base = settings.baseURLString.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let suffix = path.hasPrefix("/") ? String(path.dropFirst()) : path
        let raw = "\(base)/\(suffix)"
        guard let url = URL(string: raw) else {
            throw ClientError.invalidURL(raw)
        }
        return url
    }
}

private extension CharacterSet {
    static let urlQueryValueAllowed: CharacterSet = {
        var allowed = CharacterSet.urlQueryAllowed
        allowed.remove(charactersIn: "&=+#?")
        return allowed
    }()
}

private func encodedPathComponent(_ value: String) -> String {
    var allowed = CharacterSet.urlPathAllowed
    allowed.remove(charactersIn: "/?#")
    return value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value
}

private extension JSONDecoder {
    static func codexLBDecoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let container = try decoder.singleValueContainer()
            let value = try container.decode(String.self)
            if let date = DateFormatters.iso8601Fractional.date(from: value) {
                return date
            }
            if let date = DateFormatters.iso8601.date(from: value) {
                return date
            }
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "Invalid ISO-8601 date: \(value)")
        }
        return decoder
    }
}

private enum DateFormatters {
    static let iso8601: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter
    }()

    static let iso8601Fractional: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }()

    static let shortDate: DateFormatter = {
        let formatter = DateFormatter()
        formatter.setLocalizedDateFormatFromTemplate("MMM d")
        return formatter
    }()

    static let dateTime: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        return formatter
    }()

    static let timeOnly: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateStyle = .none
        formatter.timeStyle = .short
        return formatter
    }()
}

/// One palette for every custom view. Semantic colors adapt to light/dark and let the native
/// menu material show through, so the panels read as part of the menu instead of a pasted-in card.
private enum VisualStyle {
    static let menuWidth: CGFloat = 400
    static let inset: CGFloat = 14
    static let contentWidth: CGFloat = menuWidth - inset * 2
    /// Account card with one detail line per window; a window whose countdown and estimate cannot
    /// share a row adds `accountCardDetailLineHeight`.
    static let accountCardHeight: CGFloat = 146
    static let accountCardDetailLineHeight: CGFloat = 18
    static let cardRadius: CGFloat = 10
    static let cardPadding: CGFloat = 12
    static let sectionHeaderHeight: CGFloat = 30

    static let panelBackground = NSColor.clear
    /// Set from Settings > Brightness; scales the neutral surfaces below (cards, tracks, chart).
    static var intensity: CGFloat = 1

    static var cardBackground: NSColor { NSColor.labelColor.withAlphaComponent(min(0.05 * intensity, 0.2)) }
    static var border: NSColor { NSColor.labelColor.withAlphaComponent(min(0.08 * intensity, 0.25)) }
    static let textPrimary = NSColor.labelColor
    static let textSecondary = NSColor.secondaryLabelColor
    static let textMuted = NSColor.tertiaryLabelColor
    static var track: NSColor { NSColor.labelColor.withAlphaComponent(min(0.10 * intensity, 0.3)) }
    static var trackDim: NSColor { NSColor.labelColor.withAlphaComponent(min(0.07 * intensity, 0.22)) }
    static let green = NSColor.systemGreen
    static let greenDim = NSColor.systemGreen.withAlphaComponent(0.16)
    static let amber = NSColor.systemOrange
    static let amberDim = NSColor.systemOrange.withAlphaComponent(0.16)
    static let red = NSColor.systemRed
    static let redDim = NSColor.systemRed.withAlphaComponent(0.16)
    static let blue = NSColor.controlAccentColor
    static let blueDim = NSColor.controlAccentColor.withAlphaComponent(0.16)
    static var chart: NSColor { NSColor.labelColor.withAlphaComponent(min(0.18 + 0.1 * intensity, 0.6)) }
    static var labelWash: NSColor { NSColor.labelColor.withAlphaComponent(min(0.07 * intensity, 0.22)) }
}

private extension NSColor {
    /// Layer colors are static CGColors, so resolve dynamic colors against the app's current appearance.
    var resolvedCG: CGColor {
        var result = cgColor
        NSApp.effectiveAppearance.performAsCurrentDrawingAppearance {
            result = self.cgColor
        }
        return result
    }
}

private class RoundedPanelView: NSView {
    init(width: CGFloat, height: CGFloat, background: NSColor = VisualStyle.panelBackground) {
        super.init(frame: NSRect(x: 0, y: 0, width: width, height: height))
        wantsLayer = true
        layer?.backgroundColor = background.resolvedCG
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        nil
    }
}

private final class DotView: NSView {
    private let color: NSColor

    init(color: NSColor, size: CGFloat = 7) {
        self.color = color
        super.init(frame: NSRect(x: 0, y: 0, width: size, height: size))
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
        layer?.backgroundColor = color.resolvedCG
        layer?.cornerRadius = size / 2
        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: size),
            heightAnchor.constraint(equalToConstant: size),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        nil
    }
}

private final class BadgeView: NSButton {
    enum Tone {
        case neutral
        case active
        case warning
        case danger
        case burnFirst
        case preserve

        /// Tinted pill: accent text on a faint wash of the same accent, no hard border.
        private var accent: NSColor {
            switch self {
            case .neutral:
                return VisualStyle.textSecondary
            case .active:
                return VisualStyle.green
            case .warning, .burnFirst:
                return VisualStyle.amber
            case .danger:
                return VisualStyle.red
            case .preserve:
                return VisualStyle.blue
            }
        }

        var background: NSColor {
            self == .neutral ? VisualStyle.labelWash : accent.withAlphaComponent(0.14)
        }

        var border: NSColor {
            self == .neutral ? VisualStyle.border : accent.withAlphaComponent(0.22)
        }

        var text: NSColor {
            accent
        }
    }

    let accountId: String?
    let currentValue: String?
    private let tone: Tone
    private var hoverTrackingArea: NSTrackingArea?

    init(
        text: String,
        tone: Tone,
        dot: Bool = false,
        symbolName: String? = nil,
        accountId: String? = nil,
        currentValue: String? = nil,
        target: AnyObject? = nil,
        action: Selector? = nil,
        enabled: Bool = true,
        busy: Bool = false
    ) {
        self.accountId = accountId
        self.currentValue = currentValue
        self.tone = tone
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        isBordered = false
        title = ""
        self.target = target
        self.action = action
        isEnabled = enabled
        alphaValue = busy ? 0.55 : 1
        setAccessibilityLabel(text)
        wantsLayer = true
        layer?.backgroundColor = tone.background.resolvedCG
        layer?.borderColor = tone.border.resolvedCG
        layer?.borderWidth = 1
        layer?.cornerRadius = 11

        let stack = NSStackView()
        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.spacing = 5
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)

        var markerWidth: CGFloat = 0
        if let symbolName {
            let image = NSImageView()
            image.translatesAutoresizingMaskIntoConstraints = false
            image.image = NSImage(systemSymbolName: symbolName, accessibilityDescription: text)
            image.contentTintColor = tone.text
            image.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 10, weight: .semibold)
            NSLayoutConstraint.activate([
                image.widthAnchor.constraint(equalToConstant: 11),
                image.heightAnchor.constraint(equalToConstant: 11),
            ])
            stack.addArrangedSubview(image)
            markerWidth = 16
        } else if dot {
            stack.addArrangedSubview(DotView(color: tone.text, size: 6))
            markerWidth = 11
        }
        let label = makeLabel(text, size: 11, weight: .medium, color: tone.text)
        stack.addArrangedSubview(label)
        let leadingPadding: CGFloat = markerWidth > 0 ? 8 : 10
        let contentWidth = label.intrinsicContentSize.width + leadingPadding + markerWidth + 10

        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: 22),
            widthAnchor.constraint(equalToConstant: ceil(contentWidth)),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: leadingPadding),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
            stack.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }

    override func resetCursorRects() {
        super.resetCursorRects()
        if isEnabled {
            addCursorRect(bounds, cursor: .pointingHand)
        }
    }

    override func updateTrackingAreas() {
        if let hoverTrackingArea {
            removeTrackingArea(hoverTrackingArea)
        }
        let area = NSTrackingArea(
            rect: .zero,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        hoverTrackingArea = area
        super.updateTrackingAreas()
    }

    override func mouseEntered(with event: NSEvent) {
        guard isEnabled else {
            return
        }
        layer?.borderWidth = 1
        layer?.borderColor = tone.text.withAlphaComponent(0.5).resolvedCG
        layer?.backgroundColor = tone.text.withAlphaComponent(0.24).resolvedCG
    }

    override func mouseExited(with event: NSEvent) {
        layer?.borderWidth = 1
        layer?.borderColor = tone.border.resolvedCG
        layer?.backgroundColor = tone.background.resolvedCG
    }

    override func mouseDown(with event: NSEvent) {
        guard isEnabled else {
            return
        }
        alphaValue = 0.68
        super.mouseDown(with: event)
        alphaValue = 1
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        nil
    }
}

/// Reset-credit action in the card footer. Reads as a link at rest and becomes a tinted pill on hover.
private final class ResetCreditButton: NSButton {
    let accountId: String
    private var hoverTrackingArea: NSTrackingArea?

    init(text: String, accountId: String, target: AnyObject, action: Selector, enabled: Bool, busy: Bool) {
        self.accountId = accountId
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        isBordered = false
        setButtonType(.momentaryChange)
        self.target = target
        self.action = action
        isEnabled = enabled
        alphaValue = busy ? 0.55 : 1
        wantsLayer = true
        layer?.cornerRadius = 9
        let color = enabled ? VisualStyle.blue : VisualStyle.textMuted
        let symbol = NSImage(systemSymbolName: "arrow.counterclockwise", accessibilityDescription: nil)
        image = symbol?.withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 10, weight: .semibold))
        imagePosition = .imageLeading
        imageHugsTitle = true
        contentTintColor = color
        attributedTitle = NSAttributedString(string: text, attributes: [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .medium),
            .foregroundColor: color,
        ])
        setAccessibilityLabel(text)
        heightAnchor.constraint(equalToConstant: 18).isActive = true
    }

    override var intrinsicContentSize: NSSize {
        let size = super.intrinsicContentSize
        return NSSize(width: size.width + 12, height: 18)
    }

    override func resetCursorRects() {
        super.resetCursorRects()
        if isEnabled {
            addCursorRect(bounds, cursor: .pointingHand)
        }
    }

    override func updateTrackingAreas() {
        if let hoverTrackingArea {
            removeTrackingArea(hoverTrackingArea)
        }
        let area = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self)
        addTrackingArea(area)
        hoverTrackingArea = area
        super.updateTrackingAreas()
    }

    override func mouseEntered(with event: NSEvent) {
        guard isEnabled else {
            return
        }
        layer?.backgroundColor = VisualStyle.blue.withAlphaComponent(0.16).resolvedCG
    }

    override func mouseExited(with event: NSEvent) {
        layer?.backgroundColor = nil
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        nil
    }
}

/// Layout constants for the accounts meter image, shared by drawing and status-bar click hit-testing.
private enum AccountMeterMetrics {
    /// Horizontal margin between account cells, so each account reads as its own group.
    static let gap: CGFloat = 12
    static let percentGap: CGFloat = 4
    static let overflowWidth: CGFloat = 24
    static let percentFont = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium)
    static let labelFont = NSFont.monospacedDigitSystemFont(ofSize: 9, weight: .medium)
    /// Both accounts styles use the same bar width; the labeled one just adds the name above.
    static let barWidth: CGFloat = 42

    /// Width of a label in the meter font, so labels are cut to the bar they sit above.
    static func labelWidth(_ text: String) -> CGFloat {
        (text as NSString).size(withAttributes: [.font: labelFont]).width
    }
    /// Height for individual account meters.
    static let barHeight = percentFont.capHeight.rounded(.up)

    /// Per-cell widths sized to each percent text, so bars sit close together instead of leaving
    /// a fixed reserve that looks like a wide gap next to short percents.
    static func cellWidths(values: [Double?]) -> [CGFloat] {
        values.map { value in
            let percent = value.map(formatPercent) ?? ""
            let width = (percent as NSString).size(withAttributes: [.font: percentFont]).width
            // Whole-point cells: a fractional width pushes every following bar and percent onto a
            // half pixel, which the 1x menu bar renders as a soft edge.
            return (barWidth + percentGap + width).rounded(.up)
        }
    }

    static func imageWidth(cellWidths: [CGFloat], overflow: Int) -> CGFloat {
        let widths = cellWidths.isEmpty ? [0] : cellWidths
        return widths.reduce(0, +) + CGFloat(widths.count - 1) * gap + (overflow > 0 ? overflowWidth : 0)
    }
}

/// Menu-bar ink: the label color made opaque. `NSColor.labelColor` carries an alpha of about 0.85
/// in dark mode, which a bitmap image composites into washed-out text and hairlines — the items
/// next to ours are drawn opaque by their apps, so ours read as soft.
private func menuBarInk() -> NSColor {
    NSColor.labelColor.withAlphaComponent(1)
}

private final class QuotaProgressView: NSView {
    private let percent: Double?
    private let paceMarker: Double?

    /// `paceMarker`: remaining percent expected at an even burn rate, drawn as a tick.
    init(percent: Double?, paceMarker: Double? = nil) {
        self.percent = percent
        self.paceMarker = paceMarker
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: 8),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        nil
    }

    override var intrinsicContentSize: NSSize {
        NSSize(width: NSView.noIntrinsicMetric, height: 8)
    }

    override func draw(_ dirtyRect: NSRect) {
        // 5pt bar centered in 8pt so the pace tick can overhang without clipping.
        let rect = NSRect(x: bounds.minX, y: bounds.midY - 2.5, width: bounds.width, height: 5)
        let track = NSBezierPath(roundedRect: rect, xRadius: 2.5, yRadius: 2.5)
        VisualStyle.track.setFill()
        track.fill()

        guard let percent else {
            return
        }
        let clamped = min(max(percent, 0), 100)
        guard clamped > 0 else {
            drawPaceMarker(in: rect)
            return
        }
        let fillWidth = max(5, rect.width * CGFloat(clamped / 100))
        let fillRect = NSRect(x: rect.minX, y: rect.minY, width: min(fillWidth, rect.width), height: rect.height)
        let fill = NSBezierPath(roundedRect: fillRect, xRadius: 2.5, yRadius: 2.5)
        quotaColor(percent).setFill()
        fill.fill()
        drawPaceMarker(in: rect)
    }

    private func drawPaceMarker(in rect: NSRect) {
        guard let paceMarker else {
            return
        }
        let x = rect.minX + rect.width * CGFloat(min(max(paceMarker, 0), 100) / 100)
        VisualStyle.textPrimary.withAlphaComponent(0.55).setFill()
        let tick = NSRect(x: min(max(x - 0.75, rect.minX), rect.maxX - 1.5), y: bounds.minY, width: 1.5, height: bounds.height)
        NSBezierPath(roundedRect: tick, xRadius: 0.75, yRadius: 0.75).fill()
    }
}

/// One quota window on a card. The server reports a primary (5h), secondary (weekly), and monthly
/// window; a card lays out at most two of them.
private struct QuotaWindow {
    let label: String
    let remainingPercent: Double?
    let resetAt: Date?
    let windowMinutes: Int?
}

private func quotaWindows(for account: AccountSummary) -> [QuotaWindow] {
    var windows: [QuotaWindow] = []
    if account.windowMinutesPrimary != nil || account.usage?.primaryRemainingPercent != nil {
        windows.append(QuotaWindow(label: "5h", remainingPercent: account.usage?.primaryRemainingPercent,
                                   resetAt: account.resetAtPrimary, windowMinutes: account.windowMinutesPrimary))
    }
    if account.windowMinutesSecondary != nil || account.usage?.secondaryRemainingPercent != nil {
        windows.append(QuotaWindow(label: "Weekly", remainingPercent: account.usage?.secondaryRemainingPercent,
                                   resetAt: account.resetAtSecondary, windowMinutes: account.windowMinutesSecondary))
    }
    if account.windowMinutesMonthly != nil || account.usage?.monthlyRemainingPercent != nil {
        windows.append(QuotaWindow(label: "Monthly", remainingPercent: account.usage?.monthlyRemainingPercent,
                                   resetAt: account.resetAtMonthly, windowMinutes: account.windowMinutesMonthly))
    }
    return Array(windows.prefix(2))
}

private func windowPace(_ window: QuotaWindow) -> QuotaPace? {
    window.remainingPercent.flatMap {
        quotaPace(remainingPercent: $0, resetAt: window.resetAt, windowMinutes: window.windowMinutes)
    }
}

private func quotaResetText(_ resetAt: Date?) -> String {
    resetAt.map { "Resets in \(relativeTime($0))" } ?? "No reset time"
}

/// Right side of a window's detail row: the runway when the quota will not last, otherwise the pace.
private func quotaPacePresentation(_ pace: QuotaPace?) -> (text: String, color: NSColor, emphasized: Bool) {
    if let pace, pace.exhausted {
        return ("Empty until reset", VisualStyle.red, true)
    }
    if let pace, pace.runsOutIn != nil {
        return (pace.runwayLabel, VisualStyle.amber, true)
    }
    return (pace?.paceLabel ?? "", VisualStyle.textMuted, false)
}

/// Whether the countdown and the estimate share one row in a column this wide. Measured with the
/// fonts the labels use plus a little slack, so a "fits" answer never ends up truncated.
private func quotaDetailFitsOneLine(resetText: String, paceText: String, paceEmphasized: Bool, columnWidth: CGFloat) -> Bool {
    guard !paceText.isEmpty else {
        return true
    }
    let resetWidth = (resetText as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 11)]).width
    let paceFont = NSFont.systemFont(ofSize: 11, weight: paceEmphasized ? .medium : .regular)
    let paceWidth = (paceText as NSString).size(withAttributes: [.font: paceFont]).width
    return resetWidth + quotaDetailRowSpacing + paceWidth + 4 <= columnWidth
}

/// Gap between the countdown and the estimate while they share a row, and inside a split line.
private let quotaDetailRowSpacing: CGFloat = 6

private final class QuotaMiniView: NSView {
    init(window: QuotaWindow, twoDetailLines: Bool) {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false

        let pace = windowPace(window)
        let name = makeLabel(window.label, size: 12, weight: .medium, color: VisualStyle.textSecondary)
        let percent = makeLabel(formatOptionalPercent(window.remainingPercent), size: 12, weight: .semibold, color: VisualStyle.textPrimary)
        percent.font = .monospacedDigitSystemFont(ofSize: 12, weight: .semibold)
        let topRow = Self.row(name, percent)

        let progress = QuotaProgressView(percent: window.remainingPercent, paceMarker: pace?.expectedRemainingPercent)
        let resetText = quotaResetText(window.resetAt)
        let reset = makeLabel(resetText, size: 11, color: VisualStyle.textMuted)
        let presentation = quotaPacePresentation(pace)
        let paceLabel = makeLabel(presentation.text, size: 11,
                                  weight: presentation.emphasized ? .medium : .regular,
                                  color: presentation.color)
        let detailViews: [NSView]
        if twoDetailLines, !presentation.text.isEmpty {
            // Neither value keeps its reading if they share a row, so each gets a full-width line.
            detailViews = [Self.line(reset, trailing: false), Self.line(paceLabel, trailing: true)]
        } else {
            detailViews = [Self.row(reset, paceLabel)]
        }

        let stack = NSStackView(views: [topRow, progress] + detailViews)
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 4
        if detailViews.count > 1 {
            stack.setCustomSpacing(2, after: detailViews[0])
        }
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        var tooltip = [resetText]
        if let pace {
            tooltip.append("\(pace.paceLabel) · \(pace.runwayLabel)")
            tooltip.append("The tick marks where remaining quota would be at an even pace.")
        }
        toolTip = tooltip.joined(separator: "\n")

        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor),
            topRow.widthAnchor.constraint(equalTo: stack.widthAnchor),
            progress.widthAnchor.constraint(equalTo: stack.widthAnchor),
        ] + detailViews.map { $0.widthAnchor.constraint(equalTo: stack.widthAnchor) })
    }

    /// One full-width detail line: the countdown hugs the leading edge, the estimate the trailing one.
    private static func line(_ label: NSTextField, trailing: Bool) -> NSStackView {
        label.alignment = trailing ? .right : .left
        label.setContentCompressionResistancePriority(.defaultHigh, for: .horizontal)
        let spacer = NSView.spacer()
        spacer.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let row = NSStackView(views: trailing ? [spacer, label] : [label, spacer])
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = quotaDetailRowSpacing
        row.translatesAutoresizingMaskIntoConstraints = false
        return row
    }

    private static func row(_ left: NSTextField, _ right: NSTextField) -> NSStackView {
        right.alignment = .right
        right.setContentCompressionResistancePriority(.defaultHigh, for: .horizontal)
        left.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let row = NSStackView(views: [left, NSView.spacer(), right])
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = quotaDetailRowSpacing
        row.translatesAutoresizingMaskIntoConstraints = false
        return row
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        nil
    }
}

private final class PlanPillView: NSView {
    init(text: String) {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
        layer?.cornerRadius = 4
        layer?.backgroundColor = NSColor.labelColor.withAlphaComponent(0.16).resolvedCG

        let label = makeLabel(text, size: 10, weight: .semibold, color: VisualStyle.textPrimary)
        label.setContentCompressionResistancePriority(.required, for: .horizontal)
        label.setContentHuggingPriority(.required, for: .horizontal)
        addSubview(label)
        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: 15),
            label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 5),
            label.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -5),
            label.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        nil
    }
}

private final class AccountCardView: NSView {
    private let accountId: String
    private let contextMenuProvider: (String) -> NSMenu?
    /// One detail line per window, or two when a window cannot fit its countdown and estimate on one.
    let cardHeight: CGFloat

    /// Right-click (or Control-click) anywhere on the card opens the account actions menu.
    override func rightMouseDown(with event: NSEvent) {
        showContextMenu(with: event)
    }

    override func mouseDown(with event: NSEvent) {
        if event.modifierFlags.contains(.control) {
            showContextMenu(with: event)
        } else {
            super.mouseDown(with: event)
        }
    }

    private func showContextMenu(with event: NSEvent) {
        _ = contextMenuProvider(accountId)
    }

    /// Called by the app's right-click monitor (menu tracking doesn't route rightMouseDown to views).
    func openContextMenu() {
        _ = contextMenuProvider(accountId)
    }

    init(
        account: AccountSummary,
        canWrite: Bool,
        isRefreshing: Bool,
        mutation: AccountMutation?,
        actionTarget: AnyObject,
        statusAction: Selector,
        resetAction: Selector,
        /// Live reset-credit count probed from the server when the overview reported none.
        resetCreditCountOverride: Int? = nil,
        contextMenuProvider: @escaping (String) -> NSMenu?
    ) {
        let windows = quotaWindows(for: account)
        let columnSpacing: CGFloat = 16
        let columnWidth = windows.isEmpty
            ? VisualStyle.contentWidth - VisualStyle.cardPadding * 2
            : (VisualStyle.contentWidth - VisualStyle.cardPadding * 2 - columnSpacing * CGFloat(windows.count - 1)) / CGFloat(windows.count)
        // Cards are as short as they can be: the second detail line only appears when a window's
        // countdown and estimate are too wide to share a row in a column this size.
        let twoDetailLines = windows.contains { window in
            let presentation = quotaPacePresentation(windowPace(window))
            return !quotaDetailFitsOneLine(
                resetText: quotaResetText(window.resetAt),
                paceText: presentation.text,
                paceEmphasized: presentation.emphasized,
                columnWidth: columnWidth
            )
        }
        self.cardHeight = twoDetailLines
            ? VisualStyle.accountCardHeight + VisualStyle.accountCardDetailLineHeight
            : VisualStyle.accountCardHeight
        self.accountId = account.accountId
        self.contextMenuProvider = contextMenuProvider
        super.init(frame: NSRect(x: 0, y: 0, width: VisualStyle.contentWidth, height: cardHeight))
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
        layer?.backgroundColor = VisualStyle.cardBackground.resolvedCG
        layer?.borderColor = VisualStyle.border.resolvedCG
        layer?.borderWidth = 1
        layer?.cornerRadius = VisualStyle.cardRadius
        let controlsBusy = isRefreshing || mutation != nil
        var statusIsUpdating = false
        var resetIsUpdating = false
        var reauthPending = false
        switch mutation {
        case .pause, .reactivate:
            statusIsUpdating = true
        case .alias, .limitWarmup:
            break
        case .resetCredit:
            resetIsUpdating = true
        case .reauth:
            reauthPending = true
        case nil:
            break
        }

        let title = makeLabel(accountTitle(account), size: 13, weight: .semibold, color: VisualStyle.textPrimary)
        title.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let subtitle = makeLabel(accountDetailSubtitle(account), size: 11, weight: .regular, color: VisualStyle.textMuted)
        subtitle.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let planText = account.planType.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "_", with: " ")
            .capitalized
        let subtitleRow: NSView
        if !planText.isEmpty {
            let planPill = PlanPillView(text: planText)
            let row = NSStackView(views: [planPill, subtitle])
            row.orientation = .horizontal
            row.alignment = .centerY
            row.spacing = 6
            row.translatesAutoresizingMaskIntoConstraints = false
            subtitleRow = row
        } else {
            subtitleRow = subtitle
        }
        let identity = NSStackView(views: [title, subtitleRow])
        identity.orientation = .vertical
        identity.alignment = .leading
        identity.spacing = 2
        identity.translatesAutoresizingMaskIntoConstraints = false

        let terminalStatus = accountNeedsReauthentication(account.status)
        let statusPresentation = account.presentation
        let statusTone: BadgeView.Tone
        switch statusPresentation.tone {
        case .neutral:
            statusTone = .neutral
        case .green:
            statusTone = .active
        case .amber:
            statusTone = .warning
        case .red:
            statusTone = .danger
        }
        let statusBusy = statusIsUpdating || reauthPending
        let status = BadgeView(
            text: statusIsUpdating ? "Updating..." : reauthPending ? "Signing in..." : statusPresentation.label,
            tone: reauthPending ? .warning : statusTone,
            dot: !statusBusy && statusPresentation.tone == .green,
            symbolName: statusBusy ? "arrow.triangle.2.circlepath" : terminalStatus ? "person.badge.key" : nil,
            accountId: account.accountId,
            currentValue: account.status,
            target: actionTarget,
            action: statusAction,
            // A pending sign-in stays clickable so it can be resumed or cancelled.
            enabled: canWrite && (reauthPending || (!controlsBusy && (statusPresentation.canToggle || terminalStatus))),
            busy: statusIsUpdating
        )
        if canWrite && reauthPending {
            status.toolTip = "Sign-in in progress. Click to resume or cancel."
        } else if canWrite && terminalStatus {
            status.toolTip = "Re-authenticate account"
        } else if canWrite && statusPresentation.canToggle {
            status.toolTip = account.status == "active" ? "Pause account" : "Reactivate account"
        }

        var topViews: [NSView] = [identity]
        if account.securityWorkAuthorized == true {
            // The cyber-guard shield reads better ahead of the routing/status buttons.
            topViews.append(shieldView())
        }
        topViews.append(status)
        let topRow = NSStackView(views: topViews)
        topRow.orientation = .horizontal
        topRow.alignment = .centerY
        topRow.distribution = .fill
        topRow.spacing = 6
        topRow.translatesAutoresizingMaskIntoConstraints = false
        addSubview(topRow)

        // The overview's count comes from a per-replica snapshot that can be stale or empty; the panel
        // hands over the live count when it has probed one. The cached expiry only pairs with the
        // count it was reported for.
        let resetCount = resolvedResetCreditCount(overview: account.availableResetCredits, probed: resetCreditCountOverride)
        let resetExpiry = resetCreditCountOverride == nil || resetCreditCountOverride == account.availableResetCredits
            ? account.resetCreditNearestExpiresAt
            : nil
        let resetCreditLabel = resetCreditSummaryText(
            count: resetCount,
            expiresAt: resetExpiry
        ).map { label -> ResetCreditButton in
            let redeemable = canRedeemResetCredit(status: account.status, availableCount: resetCount)
            let button = ResetCreditButton(
                text: resetIsUpdating ? "Resetting..." : label,
                accountId: account.accountId,
                target: actionTarget,
                action: resetAction,
                enabled: canWrite && !controlsBusy && redeemable,
                busy: resetIsUpdating
            )
            if !canWrite {
                button.toolTip = "Admin login required to use reset credits"
            } else if !redeemable {
                button.toolTip = "Reset credits cannot be used while the account is \(statusPresentation.label.lowercased())"
            } else {
                let expiry = account.resetCreditNearestExpiresAt.map {
                    " Soonest expires \(DateFormatters.dateTime.string(from: $0))."
                } ?? ""
                button.toolTip = "Click to use a reset credit (asks for confirmation).\(expiry)"
            }
            return button
        }

        let quotaRow = NSStackView()
        quotaRow.orientation = .horizontal
        quotaRow.alignment = .top
        quotaRow.distribution = .fillEqually
        quotaRow.spacing = columnSpacing
        quotaRow.translatesAutoresizingMaskIntoConstraints = false
        addSubview(quotaRow)

        if windows.isEmpty {
            quotaRow.addArrangedSubview(makeLabel("Quota unavailable", size: 12, color: VisualStyle.textMuted))
        } else {
            for window in windows {
                quotaRow.addArrangedSubview(QuotaMiniView(window: window, twoDetailLines: twoDetailLines))
            }
        }

        let creditView: NSView = resetCreditLabel
            ?? makeLabel("No reset credits", size: 11, weight: .regular, color: VisualStyle.textMuted)
        // The hover pill has its own padding; pull it left so its text lines up with the card content.
        let creditLeading: CGFloat = resetCreditLabel == nil ? 0 : -6
        creditView.setContentCompressionResistancePriority(.defaultHigh, for: .horizontal)
        let warmupText = account.limitWarmupEnabled == true ? "Warm-up · \(warmupAttempt(account))" : "Warm-up off"
        let warmup = makeLabel(warmupText, size: 11, weight: .regular, color: VisualStyle.textMuted)
        warmup.alignment = .right
        warmup.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        // Purchased credits sit between the reset credits and the warm-up state; the flex on either
        // side keeps the number in the middle of the footer.
        var footerViews: [NSView] = [creditView, NSView.spacer()]
        if let creditsText = creditsBalanceText(has: account.creditsHas,
                                               unlimited: account.creditsUnlimited,
                                               balance: account.creditsBalance) {
            let creditsLabel = makeLabel(creditsText, size: 11, color: VisualStyle.textMuted)
            creditsLabel.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
            creditsLabel.setContentCompressionResistancePriority(.defaultHigh, for: .horizontal)
            footerViews.append(creditsLabel)
            footerViews.append(NSView.spacer())
        }
        footerViews.append(warmup)
        let bottomRow = NSStackView(views: footerViews)
        bottomRow.orientation = .horizontal
        bottomRow.alignment = .centerY
        bottomRow.spacing = 8
        bottomRow.translatesAutoresizingMaskIntoConstraints = false
        addSubview(bottomRow)

        let divider = NSView()
        divider.translatesAutoresizingMaskIntoConstraints = false
        divider.wantsLayer = true
        divider.layer?.backgroundColor = VisualStyle.border.resolvedCG
        addSubview(divider)

        let pad = VisualStyle.cardPadding
        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: VisualStyle.contentWidth),
            heightAnchor.constraint(equalToConstant: cardHeight),
            topRow.leadingAnchor.constraint(equalTo: leadingAnchor, constant: pad),
            topRow.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -pad),
            topRow.topAnchor.constraint(equalTo: topAnchor, constant: pad),
            quotaRow.leadingAnchor.constraint(equalTo: leadingAnchor, constant: pad),
            quotaRow.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -pad),
            quotaRow.topAnchor.constraint(equalTo: topRow.bottomAnchor, constant: 12),
            divider.leadingAnchor.constraint(equalTo: leadingAnchor, constant: pad),
            divider.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -pad),
            divider.heightAnchor.constraint(equalToConstant: 1),
            divider.bottomAnchor.constraint(equalTo: bottomRow.topAnchor, constant: -8),
            bottomRow.leadingAnchor.constraint(equalTo: leadingAnchor, constant: pad + creditLeading),
            bottomRow.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -pad),
            bottomRow.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -9),
            bottomRow.heightAnchor.constraint(equalToConstant: 16),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        nil
    }
}

private final class AccountsPanelView: RoundedPanelView {
    init(
        accounts: [AccountSummary],
        isRefreshing: Bool,
        lastRefreshedAt: Date?,
        refreshTarget: AnyObject,
        refreshAction: Selector,
        canWrite: Bool,
        accountMutations: [String: AccountMutation],
        accountActionTarget: AnyObject,
        statusAction: Selector,
        resetAction: Selector,
        sort: AccountSortOrder,
        filter: AccountFilter,
        sortAction: Selector,
        filterAction: Selector,
        offlineSince: Date?,
        /// Live reset-credit counts for accounts whose overview summary reported none.
        liveResetCredits: [String: Int] = [:],
        contextMenuProvider: @escaping (String) -> NSMenu?
    ) {
        let isOffline = offlineSince != nil
        let byId = Dictionary(accounts.map { ($0.accountId, $0) }, uniquingKeysWith: { first, _ in first })
        let visible = orderedAccountIDs(accounts.map(accountSortKey), sort: sort, filter: filter).compactMap { byId[$0] }
        // Cards decide their own height (a window that cannot fit its detail on one row adds a line),
        // so the panel is sized from them instead of a single constant.
        let cards = visible.map { account in
            AccountCardView(
                account: account,
                canWrite: canWrite && !isOffline,
                isRefreshing: isRefreshing,
                mutation: accountMutations[account.accountId],
                actionTarget: accountActionTarget,
                statusAction: statusAction,
                resetAction: resetAction,
                resetCreditCountOverride: liveResetCredits[account.accountId],
                contextMenuProvider: contextMenuProvider
            )
        }
        let cardHeights = cards.map(\.cardHeight)
        let emptyHeight: CGFloat = 56
        let gap: CGFloat = 8
        let headerHeight: CGFloat = 30
        let maxCardsVisible = 4
        // Header: 10 top + 20 row + 6 gap; scroll area ends 10 above the bottom. Must match the constraints
        // below exactly, or the stack overflows by a few points and the scroll view starts scrolled.
        let chrome = headerHeight + 6 + 4
        let contentHeight = cards.isEmpty
            ? chrome + emptyHeight
            : chrome + cardHeights.reduce(0, +) + CGFloat(max(cards.count - 1, 0)) * gap
        // The four-card scroll cap applies to the list only: an empty result ("all accounts look
        // healthy") still needs its full message height, or the text is clipped behind a scroller.
        let cardCapHeight = cards.isEmpty
            ? contentHeight
            : chrome + cardHeights.prefix(maxCardsVisible).reduce(0, +) + CGFloat(maxCardsVisible - 1) * gap
        let height = min(contentHeight, cardCapHeight)
        super.init(width: VisualStyle.menuWidth, height: height)

        let refreshControl: NSView
        if isRefreshing {
            let indicator = NSProgressIndicator()
            indicator.style = .spinning
            indicator.controlSize = .small
            indicator.translatesAutoresizingMaskIntoConstraints = false
            indicator.startAnimation(nil)
            NSLayoutConstraint.activate([
                indicator.widthAnchor.constraint(equalToConstant: 16),
                indicator.heightAnchor.constraint(equalToConstant: 16),
            ])
            refreshControl = indicator
        } else {
            let button = NSButton()
            button.image = NSImage(systemSymbolName: "arrow.clockwise", accessibilityDescription: "Refresh")
            button.imagePosition = .imageOnly
            button.isBordered = false
            button.bezelStyle = .texturedRounded
            button.setButtonType(.momentaryPushIn)
            button.target = refreshTarget
            button.action = refreshAction
            button.translatesAutoresizingMaskIntoConstraints = false
            button.contentTintColor = VisualStyle.textMuted
            button.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 11, weight: .medium)
            NSLayoutConstraint.activate([
                button.widthAnchor.constraint(equalToConstant: 22),
                button.heightAnchor.constraint(equalToConstant: 22),
            ])
            refreshControl = button
        }

        let accountCount = "\(accounts.filter { $0.status == "active" }.count)/\(accounts.count) active"
        let refreshStatus: String?
        if isRefreshing {
            refreshStatus = "Refreshing..."
        } else if isOffline {
            refreshStatus = nil
        } else {
            refreshStatus = relativeUpdatedLabel(lastRefreshedAt).map { $0.replacingOccurrences(of: "Updated ", with: "") }
        }
        let header = sectionHeader("Accounts", meta: [accountCount, refreshStatus].compactMap { $0 }.joined(separator: " · "), accessory: refreshControl)
        if isOffline, let meta = header.arrangedSubviews.last as? NSTextField {
            meta.stringValue = staleDataLabel(lastSuccess: lastRefreshedAt)
            meta.textColor = VisualStyle.amber
        }
        let sortButton = HeaderChipButton(
            title: sort.title, symbolName: "arrow.up.arrow.down", active: false, target: refreshTarget, action: sortAction)
        sortButton.toolTip = "Sort by \(sort.title.lowercased()) · click for \(sort.next.title.lowercased())"
        let filterButton = HeaderChipButton(
            title: nil,
            symbolName: filter == .attention ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle",
            active: filter == .attention, target: refreshTarget, action: filterAction)
        filterButton.toolTip = filter == .attention ? "Showing accounts that need attention · click to show all" : "Show only accounts that need attention"
        header.addArrangedSubview(sortButton)
        header.addArrangedSubview(filterButton)
        addSubview(header)

        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .centerX
        stack.spacing = gap
        stack.translatesAutoresizingMaskIntoConstraints = false

        if visible.isEmpty {
            let empty = makeLabel("All accounts look healthy.", size: 12, color: VisualStyle.textSecondary)
            let box = NSView()
            box.translatesAutoresizingMaskIntoConstraints = false
            box.addSubview(empty)
            NSLayoutConstraint.activate([
                box.widthAnchor.constraint(equalToConstant: VisualStyle.contentWidth),
                box.heightAnchor.constraint(equalToConstant: emptyHeight),
                empty.centerXAnchor.constraint(equalTo: box.centerXAnchor),
                empty.centerYAnchor.constraint(equalTo: box.centerYAnchor),
            ])
            stack.addArrangedSubview(box)
        }
        for card in cards {
            stack.addArrangedSubview(card)
        }

        let scrollView = NSScrollView()
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.borderType = .noBorder
        scrollView.drawsBackground = false
        scrollView.hasVerticalScroller = contentHeight > cardCapHeight
        scrollView.autohidesScrollers = true
        let document = FlippedView()
        document.translatesAutoresizingMaskIntoConstraints = false
        document.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: document.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: document.trailingAnchor),
            stack.topAnchor.constraint(equalTo: document.topAnchor),
            stack.bottomAnchor.constraint(equalTo: document.bottomAnchor),
        ])
        scrollView.documentView = document
        scrollView.alphaValue = isOffline ? 0.55 : 1
        addSubview(scrollView)

        NSLayoutConstraint.activate([
            header.leadingAnchor.constraint(equalTo: leadingAnchor, constant: VisualStyle.inset + 2),
            header.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -VisualStyle.inset - 2),
            header.topAnchor.constraint(equalTo: topAnchor, constant: 10),
            header.heightAnchor.constraint(equalToConstant: 20),
            scrollView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: VisualStyle.inset),
            scrollView.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -VisualStyle.inset),
            scrollView.topAnchor.constraint(equalTo: header.bottomAnchor, constant: 6),
            scrollView.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -4),
            stack.widthAnchor.constraint(equalToConstant: VisualStyle.contentWidth),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        nil
    }
}

/// Same header for every section so Usage and Accounts line up.
private func sectionHeader(_ title: String, meta: String?, accessory: NSView? = nil) -> NSStackView {
    let titleLabel = makeLabel(title, size: 13, weight: .semibold, color: VisualStyle.textPrimary)
    var views: [NSView] = [titleLabel]
    if let accessory {
        views.append(accessory)
    }
    views.append(NSView.spacer())
    if let meta {
        let metaLabel = makeLabel(meta, size: 11, color: VisualStyle.textMuted)
        metaLabel.alignment = .right
        views.append(metaLabel)
    }
    let header = NSStackView(views: views)
    header.orientation = .horizontal
    header.alignment = .centerY
    header.spacing = 6
    header.translatesAutoresizingMaskIntoConstraints = false
    return header
}

private final class UsageChartView: NSView {
    private let values: [Double]
    private let style: UsageChartStyle

    init(values: [Double], style: UsageChartStyle) {
        self.values = values
        self.style = style
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        nil
    }

    override func draw(_ dirtyRect: NSRect) {
        guard !values.isEmpty else {
            return
        }
        switch style {
        case .bars:
            drawBars()
        case .line, .area:
            drawLine(filled: style == .area)
        }
    }

    private func drawBars() {
        let peak = max(values.max() ?? 0, 1)
        // Pitch comes from the width so a fine-grained series (hourly points for a week) still ends
        // inside the chart: a fixed bar+gap used to draw the newest bars past the right edge.
        let pitch = bounds.width / CGFloat(values.count)
        let gap = min(pitch * 0.3, values.count > 40 ? 1.5 : 3)
        let barWidth = max(0.75, pitch - gap)
        let radius = min(2, barWidth / 2)
        for (index, value) in values.enumerated() {
            let x = CGFloat(index) * pitch
            if value <= 0 {
                VisualStyle.trackDim.setFill()
                NSBezierPath(roundedRect: NSRect(x: x, y: 0, width: barWidth, height: 2), xRadius: 1, yRadius: 1).fill()
                continue
            }
            let height = max(3, bounds.height * CGFloat(value / peak))
            // Latest interval is emphasized; everything else stays neutral.
            (index == values.count - 1 ? VisualStyle.blue : VisualStyle.chart).setFill()
            NSBezierPath(roundedRect: NSRect(x: x, y: 0, width: barWidth, height: height), xRadius: radius, yRadius: radius).fill()
        }
    }

    /// Smoothed line (monotone-ish midpoint curves) with an optional soft fill and a dot on the latest point.
    private func drawLine(filled: Bool) {
        let peak = max(values.max() ?? 0, 1)
        let top = bounds.height - 3
        let step = values.count > 1 ? (bounds.width - 4) / CGFloat(values.count - 1) : 0
        let points = values.enumerated().map { index, value in
            NSPoint(x: 2 + CGFloat(index) * step, y: 1 + top * CGFloat(max(value, 0) / peak))
        }
        let line = NSBezierPath()
        line.move(to: points[0])
        for index in 1..<max(points.count, 1) where points.count > 1 {
            let previous = points[index - 1], current = points[index]
            let midX = (previous.x + current.x) / 2
            line.curve(to: current, controlPoint1: NSPoint(x: midX, y: previous.y), controlPoint2: NSPoint(x: midX, y: current.y))
        }

        VisualStyle.trackDim.setFill()
        NSRect(x: 0, y: 0, width: bounds.width, height: 1).fill()
        if filled, let area = line.copy() as? NSBezierPath, let last = points.last {
            area.line(to: NSPoint(x: last.x, y: 0))
            area.line(to: NSPoint(x: points[0].x, y: 0))
            area.close()
            NSGradient(starting: VisualStyle.blue.withAlphaComponent(0.28), ending: VisualStyle.blue.withAlphaComponent(0.02))?
                .draw(in: area, angle: -90)
        }
        line.lineWidth = 1.5
        line.lineJoinStyle = .round
        line.lineCapStyle = .round
        (filled ? VisualStyle.blue : VisualStyle.chart.withAlphaComponent(0.9)).setStroke()
        line.stroke()
        if let last = points.last {
            VisualStyle.blue.setFill()
            NSBezierPath(ovalIn: NSRect(x: last.x - 2.5, y: last.y - 2.5, width: 5, height: 5)).fill()
        }
    }
}

private final class UsageSummaryView: RoundedPanelView {
    static let height: CGFloat = 150

    init(overview: DashboardOverview, period: UsagePeriod, chartStyle: UsageChartStyle) {
        super.init(width: VisualStyle.menuWidth, height: Self.height)
        let metrics = overview.summary?.metrics
        let header = sectionHeader("Usage", meta: period.title)
        addSubview(header)

        let card = NSView()
        card.translatesAutoresizingMaskIntoConstraints = false
        card.wantsLayer = true
        card.layer?.backgroundColor = VisualStyle.cardBackground.resolvedCG
        card.layer?.borderColor = VisualStyle.border.resolvedCG
        card.layer?.borderWidth = 1
        card.layer?.cornerRadius = VisualStyle.cardRadius
        addSubview(card)

        func metric(_ name: String, _ value: String) -> NSView {
            let valueLabel = makeLabel(value, size: 14, weight: .semibold, color: VisualStyle.textPrimary)
            valueLabel.font = .monospacedDigitSystemFont(ofSize: 14, weight: .semibold)
            let stack = NSStackView(views: [makeLabel(name, size: 11, color: VisualStyle.textMuted), valueLabel])
            stack.orientation = .vertical
            stack.alignment = .leading
            stack.spacing = 1
            return stack
        }
        let cost = overview.summary?.cost?.totalUsd.map(formatUSD) ?? "--"
        let tokens = metrics?.tokens.map { formatCompactCount(Double($0)) } ?? "--"
        let requests = metrics?.requests.map { formatCompactCount(Double($0)) } ?? "--"
        let errors = metrics?.errorRate.map { String(format: "%.1f%%", $0 * 100) } ?? "--"
        let metricRow = NSStackView(views: [metric("Cost", cost), metric("Tokens", tokens), metric("Requests", requests), metric("Errors", errors)])
        metricRow.orientation = .horizontal
        metricRow.distribution = .fillEqually
        metricRow.alignment = .top
        metricRow.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(metricRow)

        let points = (overview.trends?.tokens ?? []).sorted { $0.t < $1.t }
        let chart = UsageChartView(values: points.map(\.v), style: chartStyle)
        chart.toolTip = "Tokens per interval, \(period.title.lowercased())"
        card.addSubview(chart)
        let peak = points.map(\.v).max().map { "Peak \(formatCompactCount($0))" } ?? ""
        let axis = NSStackView(views: [
            makeLabel(points.first.map { DateFormatters.shortDate.string(from: $0.t) } ?? "", size: 10, color: VisualStyle.textMuted),
            NSView.spacer(),
            makeLabel(points.isEmpty ? "No activity" : "\(peak) · Now", size: 10, color: VisualStyle.textMuted),
        ])
        axis.orientation = .horizontal
        axis.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(axis)

        let inset = VisualStyle.inset
        let pad = VisualStyle.cardPadding
        NSLayoutConstraint.activate([
            header.leadingAnchor.constraint(equalTo: leadingAnchor, constant: inset + 2),
            header.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -inset - 2),
            header.topAnchor.constraint(equalTo: topAnchor, constant: 2),
            header.heightAnchor.constraint(equalToConstant: 20),
            card.leadingAnchor.constraint(equalTo: leadingAnchor, constant: inset),
            card.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -inset),
            card.topAnchor.constraint(equalTo: header.bottomAnchor, constant: 6),
            card.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -4),
            metricRow.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: pad),
            metricRow.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -pad),
            metricRow.topAnchor.constraint(equalTo: card.topAnchor, constant: 10),
            chart.leadingAnchor.constraint(equalTo: metricRow.leadingAnchor),
            chart.trailingAnchor.constraint(equalTo: metricRow.trailingAnchor),
            chart.topAnchor.constraint(equalTo: metricRow.bottomAnchor, constant: 12),
            chart.heightAnchor.constraint(equalToConstant: 34),
            axis.leadingAnchor.constraint(equalTo: metricRow.leadingAnchor),
            axis.trailingAnchor.constraint(equalTo: metricRow.trailingAnchor),
            axis.topAnchor.constraint(equalTo: chart.bottomAnchor, constant: 4),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        nil
    }
}

/// Stacks fixed-height panels top to bottom inside the single menu view item.
private final class StackedPanelView: NSView {
    init(panels: [NSView]) {
        let height = panels.reduce(0) { $0 + $1.frame.height }
        super.init(frame: NSRect(x: 0, y: 0, width: VisualStyle.menuWidth, height: height))
        var top = height
        for panel in panels {
            top -= panel.frame.height
            panel.frame.origin = NSPoint(x: 0, y: top)
            panel.autoresizingMask = [.width]
            addSubview(panel)
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        nil
    }
}

private final class VersionFooterView: NSView {
    init(text: String) {
        super.init(frame: NSRect(x: 0, y: 0, width: VisualStyle.menuWidth, height: 16))
        let label = makeLabel(text, size: 10, color: VisualStyle.textMuted)
        label.alignment = .right
        addSubview(label)
        NSLayoutConstraint.activate([
            // Aligns with native menu item titles.
            // Right edge lines up with the menu's key-equivalent column (⌘Q).
            label.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -14),
            label.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor, constant: 16),
            label.topAnchor.constraint(equalTo: topAnchor, constant: 0),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        nil
    }
}

private final class StatusMessageView: RoundedPanelView {
    init(title: String, message: String, detail: String? = nil) {
        super.init(width: VisualStyle.menuWidth, height: detail == nil ? 96 : 118)
        let titleLabel = makeLabel(title, size: 15, weight: .bold, color: VisualStyle.textPrimary)
        let messageLabel = makeLabel(message, size: 12, color: VisualStyle.textSecondary)
        messageLabel.maximumNumberOfLines = 2
        var views: [NSView] = [titleLabel, messageLabel]
        if let detail {
            let detailLabel = makeLabel(detail, size: 11, color: VisualStyle.textMuted)
            detailLabel.maximumNumberOfLines = 2
            views.append(detailLabel)
        }
        let stack = NSStackView(views: views)
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 6
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)

        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 18),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -18),
            stack.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        nil
    }
}

private final class MenuContentContainerView: NSView {
    init(content: NSView) {
        super.init(frame: content.frame)
        replaceContent(with: content)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        nil
    }

    func replaceContent(with content: NSView) {
        subviews.forEach { $0.removeFromSuperview() }
        frame.size = content.frame.size
        content.frame = bounds
        content.autoresizingMask = [.width, .height]
        addSubview(content)
    }
}

/// Scroll document that pins content to the top.
private final class FlippedView: NSView {
    override var isFlipped: Bool { true }
}

private extension NSView {
    static func spacer() -> NSView {
        let view = NSView()
        view.translatesAutoresizingMaskIntoConstraints = false
        view.setContentHuggingPriority(.defaultLow, for: .horizontal)
        return view
    }
}

private func makeLabel(
    _ text: String,
    size: CGFloat,
    weight: NSFont.Weight = .regular,
    color: NSColor = VisualStyle.textPrimary
) -> NSTextField {
    let label = NSTextField(labelWithString: text)
    label.translatesAutoresizingMaskIntoConstraints = false
    label.font = .systemFont(ofSize: size, weight: weight)
    label.textColor = color
    label.lineBreakMode = .byTruncatingTail
    label.maximumNumberOfLines = 1
    label.backgroundColor = .clear
    return label
}

private func shieldView() -> NSView {
    let imageView = NSImageView()
    imageView.translatesAutoresizingMaskIntoConstraints = false
    imageView.image = NSImage(systemSymbolName: "checkmark.shield", accessibilityDescription: "authorized")
    imageView.toolTip = "Security work authorized"
    imageView.contentTintColor = VisualStyle.green
    imageView.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 11, weight: .medium)
    NSLayoutConstraint.activate([
        imageView.widthAnchor.constraint(equalToConstant: 18),
        imageView.heightAnchor.constraint(equalToConstant: 18),
    ])
    return imageView
}

private func quotaColor(_ percent: Double) -> NSColor {
    switch quotaTone(for: percent, limits: SettingsStore.limits) {
    case .green:
        return VisualStyle.green
    case .amber:
        return VisualStyle.amber
    case .red:
        return VisualStyle.red
    }
}

private func quotaTrackColor(_ percent: Double) -> NSColor {
    switch quotaTone(for: percent, limits: SettingsStore.limits) {
    case .green:
        return VisualStyle.greenDim
    case .amber:
        return VisualStyle.amberDim
    case .red:
        return VisualStyle.redDim
    }
}

private func accountTitle(_ account: AccountSummary) -> String {
    if let alias = account.alias, !alias.isEmpty {
        return alias
    }
    return account.displayName
}

private func accountDetailSubtitle(_ account: AccountSummary) -> String {
    if accountTitle(account).localizedCaseInsensitiveCompare(account.email) != .orderedSame {
        return account.email
    }
    return account.accountId.count > 12 ? String(account.accountId.prefix(12)) + "..." : account.accountId
}

private func accountSortKey(_ account: AccountSummary) -> AccountSortKey {
    AccountSortKey(
        id: account.accountId,
        name: accountTitle(account),
        status: account.status,
        primaryRemaining: account.usage?.primaryRemainingPercent,
        secondaryRemaining: account.usage?.secondaryRemainingPercent,
        primaryResetAt: account.resetAtPrimary,
        secondaryResetAt: account.resetAtSecondary
    )
}

/// Compact header control (icon + optional text) that highlights on hover like the reset action.
private final class HeaderChipButton: NSButton {
    private var hoverTrackingArea: NSTrackingArea?

    init(title: String?, symbolName: String, active: Bool, target: AnyObject, action: Selector) {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        isBordered = false
        setButtonType(.momentaryChange)
        self.target = target
        self.action = action
        wantsLayer = true
        layer?.cornerRadius = 9
        let color = active ? VisualStyle.blue : VisualStyle.textSecondary
        image = NSImage(systemSymbolName: symbolName, accessibilityDescription: title ?? symbolName)?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 10, weight: .semibold))
        contentTintColor = color
        if let title {
            imagePosition = .imageLeading
            imageHugsTitle = true
            attributedTitle = NSAttributedString(string: title, attributes: [
                .font: NSFont.systemFont(ofSize: 11, weight: .medium), .foregroundColor: color,
            ])
        } else {
            imagePosition = .imageOnly
            self.title = ""
        }
        heightAnchor.constraint(equalToConstant: 18).isActive = true
    }

    override var intrinsicContentSize: NSSize {
        let size = super.intrinsicContentSize
        return NSSize(width: size.width + 10, height: 18)
    }

    override func resetCursorRects() {
        super.resetCursorRects()
        addCursorRect(bounds, cursor: .pointingHand)
    }

    override func updateTrackingAreas() {
        if let hoverTrackingArea {
            removeTrackingArea(hoverTrackingArea)
        }
        let area = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self)
        addTrackingArea(area)
        hoverTrackingArea = area
        super.updateTrackingAreas()
    }

    override func mouseEntered(with event: NSEvent) {
        layer?.backgroundColor = VisualStyle.labelWash.resolvedCG
    }

    override func mouseExited(with event: NSEvent) {
        layer?.backgroundColor = nil
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        nil
    }
}

private func accountSort(_ lhs: AccountSummary, _ rhs: AccountSummary) -> Bool {
    if lhs.status == "active", rhs.status != "active" {
        return true
    }
    if lhs.status != "active", rhs.status == "active" {
        return false
    }
    return accountTitle(lhs).localizedCaseInsensitiveCompare(accountTitle(rhs)) == .orderedAscending
}

private func warmupStatus(_ account: AccountSummary) -> String {
    if account.limitWarmupEnabled == true {
        return "Warm-up on"
    }
    return "Warm-up off"
}

private func warmupAttempt(_ account: AccountSummary) -> String {
    guard let warmup = account.limitWarmup else {
        return "No attempts"
    }
    if let completedAt = warmup.completedAt {
        return "\(warmup.status.capitalized) \(elapsedTime(since: completedAt)) ago"
    }
    return "\(warmup.status.capitalized) \(elapsedTime(since: warmup.attemptedAt)) ago"
}

/// Aggregate quota across accounts that can serve traffic (see `isCountedForQuota`).
private struct QuotaSummary {
    let primary: Double?
    let secondary: Double?
    let monthly: Double?
    let activeCount: Int
    let countedCount: Int
    let attentionCount: Int

    init(accounts: [AccountSummary]) {
        let counted = accounts.filter { isCountedForQuota(status: $0.status) }
        primary = averageRemaining(counted.map { $0.usage?.primaryRemainingPercent })
        secondary = averageRemaining(counted.map { $0.usage?.secondaryRemainingPercent })
        monthly = averageRemaining(counted.map { $0.usage?.monthlyRemainingPercent })
        activeCount = accounts.filter { $0.status == "active" }.count
        countedCount = counted.count
        attentionCount = accounts.filter { accountNeedsReauthentication($0.status) }.count
    }
}

/// Posts macOS notifications for aggregate quota threshold crossings and accounts that newly need re-auth.
@MainActor
private final class StatusNotifier: NSObject, UNUserNotificationCenterDelegate {
    private let settings: SettingsStore
    private var tracker = QuotaAlertTracker()
    private var previousStatuses: [String: String] = [:]
    var onActivate: (() -> Void)?

    init(settings: SettingsStore) {
        self.settings = settings
    }

    /// UNUserNotificationCenter traps when the binary isn't running from an app bundle.
    private var center: UNUserNotificationCenter? {
        Bundle.main.bundleIdentifier == nil ? nil : UNUserNotificationCenter.current()
    }

    var isEnabled: Bool {
        settings.notificationsEnabled && center != nil
    }

    func configure() {
        center?.delegate = self
        if settings.notificationsEnabled {
            Task {
                _ = await requestAuthorization()
            }
        }
    }

    /// Returns false when notifications are unavailable or denied in System Settings.
    func setEnabled(_ enabled: Bool) async -> Bool {
        settings.notificationsEnabled = enabled
        guard enabled else {
            return true
        }
        return await requestAuthorization()
    }

    /// Forget baselines (e.g. after switching servers) so the next refresh doesn't alert on stale diffs.
    func reset() {
        tracker.reset()
        previousStatuses = [:]
    }

    func process(_ accounts: [AccountSummary]) {
        // State is tracked even while disabled, so enabling later doesn't replay old crossings.
        let summary = QuotaSummary(accounts: accounts)
        let windows: [(key: String, label: String, value: Double?)] = [
            ("5h", "5-hour", summary.primary),
            ("weekly", "Weekly", summary.secondary),
            ("monthly", "Monthly", summary.monthly),
        ]
        var quotaAlerts: [(label: String, value: Double, threshold: Double)] = []
        for window in windows {
            if let threshold = tracker.update(key: window.key, percent: window.value), let value = window.value {
                quotaAlerts.append((window.label, value, threshold))
            }
        }

        let currentStatuses = Dictionary(accounts.map { ($0.accountId, $0.status) }, uniquingKeysWith: { _, last in last })
        let reauthIds = accountsNeedingNewReauthAlert(previous: previousStatuses, current: currentStatuses)
        previousStatuses = currentStatuses
        processCreditExpiries(accounts)

        guard isEnabled else {
            return
        }
        for alert in quotaAlerts {
            post(
                id: "quota-\(alert.label)",
                title: "\(alert.label) quota below \(Int(alert.threshold))%",
                body: "Average remaining is \(String(format: "%.1f", alert.value))% across \(summary.countedCount) usable account(s)."
            )
        }
        for accountId in reauthIds {
            guard let account = accounts.first(where: { $0.accountId == accountId }) else {
                continue
            }
            let label = accountStatusPresentation(account.status).label
            var body = "\(accountTitle(account)) is \(label.lowercased()). Click the account badge to sign in again."
            if let reason = account.deactivationReason, !reason.isEmpty {
                body += " Reason: \(reason)"
            }
            post(id: "reauth-\(accountId)", title: "Codex LB account needs attention", body: body)
        }
    }

    /// Warns once per credit batch when unused reset credits expire within 24 hours.
    private func processCreditExpiries(_ accounts: [AccountSummary]) {
        var alerted = settings.alertedCreditExpiries
        var changed = false
        for account in accounts {
            let count = account.availableResetCredits ?? 0
            guard let expiresAt = account.resetCreditNearestExpiresAt,
                  resetCreditExpiresSoon(count: count, expiresAt: expiresAt),
                  canRedeemResetCredit(status: account.status, availableCount: count) else {
                continue
            }
            let key = resetCreditExpiryAlertKey(accountId: account.accountId, expiresAt: expiresAt)
            guard !alerted.contains(key) else {
                continue
            }
            alerted.append(key)
            changed = true
            guard isEnabled else {
                continue
            }
            let credits = count == 1 ? "A reset credit" : "\(count) reset credits"
            post(
                id: "credit-\(key)",
                title: "Reset credit expires in \(compactRemaining(until: expiresAt))",
                body: "\(credits) on \(accountTitle(account)) will expire unused. Open the menu to use it."
            )
        }
        if changed {
            settings.alertedCreditExpiries = alerted
        }
    }

    private func requestAuthorization() async -> Bool {
        guard let center else {
            return false
        }
        do {
            return try await center.requestAuthorization(options: [.alert, .sound])
        } catch {
            return false
        }
    }

    private func post(id: String, title: String, body: String) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        // Stable identifiers replace an older undelivered alert of the same kind instead of stacking.
        center?.add(UNNotificationRequest(identifier: id, content: content, trigger: nil))
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner, .list, .sound])
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        Task { @MainActor in
            self.onActivate?()
        }
        completionHandler()
    }
}

private struct SoundLibrary {
    struct Clip: Codable {
        let name: String
        let audio: Data

        func makePlayer() throws -> AVAudioPlayer {
            let player = try AVAudioPlayer(data: audio)
            guard player.duration.isFinite, player.duration > 0 else {
                throw ClientError.transport("The selected file contains no playable audio.")
            }
            return player
        }
    }

    static let shared = SoundLibrary(directory: FileManager.default.urls(for: .applicationSupportDirectory,
        in: .userDomainMask)[0].appendingPathComponent("CodexLBMenu/Sounds", isDirectory: true))
    let directory: URL

    private func url(_ event: ResetEvent) -> URL {
        directory.appendingPathComponent(event.rawValue + ".plist")
    }

    func clip(_ event: ResetEvent) throws -> Clip? {
        guard FileManager.default.fileExists(atPath: url(event).path) else { return nil }
        return try PropertyListDecoder().decode(Clip.self, from: Data(contentsOf: url(event)))
    }

    func save(_ file: URL, for event: ResetEvent) throws {
        let clip = Clip(name: file.lastPathComponent, audio: try Data(contentsOf: file))
        _ = try clip.makePlayer()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        try encoder.encode(clip).write(to: url(event), options: .atomic)
    }

    func remove(_ event: ResetEvent) throws {
        if FileManager.default.fileExists(atPath: url(event).path) {
            try FileManager.default.removeItem(at: url(event))
        }
    }
}

@MainActor
private final class ResetSounds {
    private var tracker = ResetTracker()
    private var current: AVAudioPlayer?

    func clear() {
        tracker = ResetTracker()
        current?.stop()
        current = nil
    }

    func observe(_ accounts: [AccountSummary]) {
        let event = tracker.update(accounts.map {
            QuotaSample(id: $0.accountId, fiveHour: $0.usage?.primaryRemainingPercent,
                        weekly: $0.usage?.secondaryRemainingPercent)
        })
        guard let event else { return }
        try? play(event, video: event.celebration)
    }

    func play(_ event: ResetEvent, video: CelebrationTrigger? = nil, preview: Bool = false) throws {
        guard let clip = try SoundLibrary.shared.clip(event) else { return }
        let player = try clip.makePlayer()
        current?.stop()
        current = player
        player.prepareToPlay()
        if let video { ResetVideo.shared.prepareIfEnabled(video, sound: player, preview: preview) }
        guard player.play() else { throw ClientError.transport("Could not play this audio file.") }
    }
}

private enum ForegroundMovie {
    static let directory = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("CodexLBMenu/Foreground", isDirectory: true)

    static var file: URL? {
        let name = UserDefaults.standard.string(forKey: "resetForegroundMovie") ?? ""
        guard !name.isEmpty, !name.contains("/"), name != ".", name != ".." else { return nil }
        let url = directory.appendingPathComponent(name)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    static func remove() throws {
        if let file { try FileManager.default.removeItem(at: file) }
        UserDefaults.standard.removeObject(forKey: "resetForegroundMovie")
    }

    private static func run(_ path: String, _ arguments: [String]) throws {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: path)
        task.arguments = arguments
        try task.run()
        task.waitUntilExit()
        guard task.terminationStatus == 0 else {
            throw ClientError.transport("Could not convert WebM. Try a QuickTime movie with transparency.")
        }
    }

    static func save(_ source: URL) async throws {
        let fm = FileManager.default
        try fm.createDirectory(at: directory, withIntermediateDirectories: true)
        let temp = directory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: temp, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: temp) }
        let webm = source.pathExtension.lowercased() == "webm"
        let name = webm ? source.deletingPathExtension().lastPathComponent + ".mov" : source.lastPathComponent
        let staged = temp.appendingPathComponent(name)
        if webm {
            guard let ffmpeg = ["/opt/homebrew/bin/ffmpeg", "/usr/local/bin/ffmpeg"].first(where: fm.isExecutableFile(atPath:)) else {
                throw ClientError.transport("WebM import requires FFmpeg. You can also choose a MOV or MP4 file.")
            }
            let intermediate = temp.appendingPathComponent(UUID().uuidString + ".mov")
            try run(ffmpeg, ["-nostdin", "-v", "error", "-c:v", "libvpx-vp9", "-i", source.path,
                "-an", "-pix_fmt", "yuva444p10le", "-c:v", "prores_ks", "-profile:v", "4", "-qscale:v", "15",
                "-threads", "6", intermediate.path])
            try run("/usr/bin/avconvert", ["--source", intermediate.path, "--preset",
                "PresetHEVC1920x1080WithAlpha", "--output", staged.path])
        } else {
            try fm.copyItem(at: source, to: staged)
        }
        let asset = AVURLAsset(url: staged)
        guard try await asset.load(.isPlayable), try await asset.load(.duration).seconds > 0,
              try await !asset.loadTracks(withMediaType: .video).isEmpty else {
            throw ClientError.transport("Choose a playable video file.")
        }
        let old = file
        let target = directory.appendingPathComponent(name)
        if fm.fileExists(atPath: target.path) {
            _ = try fm.replaceItemAt(target, withItemAt: staged)
        } else {
            try fm.moveItem(at: staged, to: target)
        }
        UserDefaults.standard.set(name, forKey: "resetForegroundMovie")
        if let old, old != target, !fm.contentsEqual(atPath: old.path, andPath: target.path) {
            try? fm.removeItem(at: old)
        }
    }
}

@MainActor
private final class ResetVideo: NSObject {
    static let shared = ResetVideo()
    static let file = SoundLibrary.shared.directory.deletingLastPathComponent().appendingPathComponent("ResetVideo.mov")
    private var backgroundLoop: AVPlayerLooper?
    private var foregroundLoop: AVPlayerLooper?
    private var panel: NSPanel?
    private var player: AVPlayer?
    private var front: AVPlayerLayer?
    private var started = false
    private weak var soundtrack: AVAudioPlayer?
    private var clock: Timer?
    private var active: CelebrationTrigger?

    func prepareIfEnabled(_ trigger: CelebrationTrigger, sound: AVAudioPlayer, preview: Bool = false) {
        guard preview || (!MenuProfile.preview && UserDefaults.standard.bool(forKey: trigger.rawValue)) else { return }
        let delay = UserDefaults.standard.double(forKey: trigger.rawValue + "Delay")
        guard delay < sound.duration, let screen = NSScreen.main,
              FileManager.default.fileExists(atPath: Self.file.path) else { return }
        stop()
        active = trigger
        let window = NSPanel(contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel],
                             backing: .buffered, defer: false)
        window.setFrame(screen.frame, display: false)
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        window.ignoresMouseEvents = true
        window.hidesOnDeactivate = false
        window.level = .screenSaver
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        let video = AVQueuePlayer()
        backgroundLoop = AVPlayerLooper(player: video, templateItem: AVPlayerItem(url: Self.file))
        video.isMuted = true
        let layer = AVPlayerLayer(player: video)
        layer.videoGravity = .resizeAspectFill
        layer.isOpaque = false
        window.contentView?.layer = layer
        window.contentView?.wantsLayer = true
        if let url = ForegroundMovie.file {
            let overlay = AVQueuePlayer()
            foregroundLoop = AVPlayerLooper(player: overlay, templateItem: AVPlayerItem(url: url))
            overlay.isMuted = true
            let top = AVPlayerLayer(player: overlay)
            top.videoGravity = .resizeAspect
            top.isOpaque = false
            top.zPosition = 1
            layer.addSublayer(top)
            front = top
        }
        panel = window
        player = video
        window.alphaValue = 0
        // Prepare the layer during the delay. The sound owns the playback timeline.
        soundtrack = sound
        let timer = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self] timer in
            MainActor.assumeIsolated {
                guard let self, self.clock === timer else { return }
                self.updateFrame(delay: delay)
            }
        }
        clock = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    private func updateFrame(delay: TimeInterval) {
        guard let sound = soundtrack, sound.isPlaying, let window = panel,
              let video = player, backgroundLoop?.status != .failed, video.status != .failed,
              video.currentItem?.status != .failed,
              let layer = window.contentView?.layer as? AVPlayerLayer else { stop(); return }
        let time = sound.currentTime
        guard time >= delay else { return }
        if foregroundLoop?.status == .failed || front?.player?.status == .failed || front?.player?.currentItem?.status == .failed {
            removeFront()
        }
        if let top = front, let size = top.player?.currentItem?.presentationSize,
           let frame = foregroundFrame(pixels: size, bounds: layer.bounds, scale: window.backingScaleFactor),
           top.frame != frame {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            top.contentsScale = window.backingScaleFactor
            top.frame = frame
            CATransaction.commit()
        }
        if !started {
            guard video.currentItem?.status == .readyToPlay else { return }
            if let top = front, top.player?.currentItem?.status != .readyToPlay {
                if time - delay < 1 { return }
                removeFront()
            }
            started = true
            window.orderFrontRegardless()
            if let overlay = front?.player {
                // Both players start at frame zero on the same host clock tick.
                video.automaticallyWaitsToMinimizeStalling = false
                overlay.automaticallyWaitsToMinimizeStalling = false
                let start = CMClockGetTime(CMClockGetHostTimeClock()) + CMTime(value: 1, timescale: 30)
                for track in [video, overlay] {
                    track.setRate(1, time: .zero, atHostTime: start)
                }
            } else {
                video.play()
            }
        }
        // A queue item starts at zero on every loop. Only the sound owns the fades.
        let remaining = sound.duration - time
        guard remaining > 0 else { stop(); return }
        window.alphaValue = layer.isReadyForDisplay
            ? ResetFade.opacity(elapsed: time - delay, remaining: remaining) : 0
    }

    func cancel(_ trigger: CelebrationTrigger) {
        if active == trigger { stop() }
    }

    private func removeFront() {
        foregroundLoop?.disableLooping()
        foregroundLoop = nil
        front?.player?.pause()
        front?.removeFromSuperlayer()
        front = nil
    }

    func stop() {
        started = false
        removeFront()
        clock?.invalidate()
        clock = nil
        soundtrack = nil
        backgroundLoop?.disableLooping()
        backgroundLoop = nil
        active = nil
        player?.pause()
        panel?.orderOut(nil)
        panel = nil
        player = nil
    }
}

@MainActor
private final class SoundOptions: NSView {
    private let player = ResetSounds()
    private let movieName = NSTextField(labelWithString: "")
    private let chooseMovie = NSButton(title: "Choose File…", target: nil, action: nil)
    private let removeMovie = NSButton(title: "Remove", target: nil, action: nil)

    private func refreshMovie() {
        movieName.stringValue = ForegroundMovie.file?.lastPathComponent ?? "None"
        movieName.toolTip = movieName.stringValue
        chooseMovie.isEnabled = true
        removeMovie.isEnabled = ForegroundMovie.file != nil
    }

    @objc private func importMovie() {
        guard let window else { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.quickTimeMovie, .mpeg4Movie, UTType(filenameExtension: "webm") ?? .movie]
        panel.message = "Choose a foreground video. Transparency keeps the background visible."
        panel.beginSheetModal(for: window) { [weak self] result in
            guard let self, result == .OK, let url = panel.url else { return }
            self.movieName.stringValue = "Importing…"
            self.chooseMovie.isEnabled = false
            self.removeMovie.isEnabled = false
            Task {
                defer { self.refreshMovie() }
                do { try await ForegroundMovie.save(url) }
                catch { NSAlert(error: error).runModal() }
            }
        }
    }

    @objc private func deleteMovie() {
        do { try ForegroundMovie.remove(); refreshMovie() }
        catch { NSAlert(error: error).runModal() }
    }

    private var previews: [Int: NSButton] = [:]
    private var delayLabels: [Int: NSTextField] = [:]

    private func videoRow(_ index: Int, trigger: CelebrationTrigger) -> NSStackView {
        let key = trigger.rawValue
        let available = FileManager.default.fileExists(atPath: ResetVideo.file.path)
        let toggle = NSButton(checkboxWithTitle: "Fullscreen celebration", target: self, action: #selector(toggleVideo(_:)))
        toggle.tag = index
        toggle.state = UserDefaults.standard.bool(forKey: key) ? .on : .off
        let delay = NSStepper()
        delay.minValue = 0
        delay.maxValue = 120
        delay.increment = 0.1
        delay.valueWraps = false
        delay.doubleValue = UserDefaults.standard.double(forKey: key + "Delay")
        delay.tag = index
        delay.target = self
        delay.action = #selector(changeDelay(_:))
        let label = NSTextField(labelWithString: "")
        label.font = .monospacedDigitSystemFont(ofSize: 12, weight: .regular)
        delayLabels[index] = label
        changeDelay(delay)
        let preview = NSButton(title: "Preview", target: self, action: #selector(previewVideo(_:)))
        preview.tag = index
        toggle.isEnabled = available
        previews[index] = preview
        delay.isEnabled = available
        let row = NSStackView(views: [toggle, NSView.spacer(), label, delay, preview])
        row.spacing = 6
        if !available { row.toolTip = "Missing video at " + ResetVideo.file.path }
        return row
    }

    @objc private func toggleVideo(_ button: NSButton) {
        guard let event = ResetEvent.allCases[button.tag].celebration else { return }
        UserDefaults.standard.set(button.state == .on, forKey: event.rawValue)
        if button.state == .off { ResetVideo.shared.cancel(event) }
    }

    @objc private func changeDelay(_ stepper: NSStepper) {
        let seconds = (stepper.doubleValue * 10).rounded() / 10
        guard let trigger = ResetEvent.allCases[stepper.tag].celebration else { return }
        UserDefaults.standard.set(seconds, forKey: trigger.rawValue + "Delay")
        delayLabels[stepper.tag]?.stringValue = String(format: "Delay %.1f s", seconds)
    }

    @objc private func previewVideo(_ button: NSButton) {
        stopPreview()
        do { try player.play(ResetEvent.allCases[button.tag], video: ResetEvent.allCases[button.tag].celebration, preview: true) }
        catch { NSAlert(error: error).runModal() }
    }

    @objc private func stopPreview() {
        player.clear()
        ResetVideo.shared.stop()
    }
    private var rows: [(name: NSTextField, play: NSButton, remove: NSButton)] = []

    init() {
        super.init(frame: .zero)
        let heading = NSTextField(labelWithString: "Reset sounds and video")
        heading.font = .systemFont(ofSize: 17, weight: .semibold)
        let explanation = NSTextField(wrappingLabelWithString: "Video loops until the sound ends. Delay starts with the sound. Video fades in over 0.5 s and out over 2.5 s.")
        let note = NSTextField(wrappingLabelWithString: "If both limits reset for one account, only Weekly plays. If several accounts reset in the same 30-second refresh, only Multiple accounts plays.")
        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 6
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        for field in [explanation, note] {
            field.preferredMaxLayoutWidth = 440
            field.textColor = .secondaryLabelColor
        }
        let stop = NSButton(title: "Stop", target: self, action: #selector(stopPreview))
        let headingRow = NSStackView(views: [heading, NSView.spacer(), stop])
        stack.addArrangedSubview(headingRow)
        headingRow.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        stack.addArrangedSubview(explanation)
        for (index, event) in ResetEvent.allCases.enumerated() {
            let title = NSTextField(labelWithString: event.title)
            title.font = .systemFont(ofSize: 13, weight: .semibold)
            let name = NSTextField(labelWithString: "")
            name.lineBreakMode = .byTruncatingMiddle
            name.font = .systemFont(ofSize: 12)
            name.textColor = .secondaryLabelColor
            name.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            let identity = NSStackView(views: [title, name])
            identity.orientation = .vertical
            identity.alignment = .leading
            identity.spacing = 4
            let choose = NSButton(title: "Choose File…", target: self, action: #selector(chooseFile(_:)))
            let play = NSButton(title: "Play", target: self, action: #selector(test(_:)))
            let remove = NSButton(title: "Remove", target: self, action: #selector(removeFile(_:)))
            for button in [choose, play, remove] {
                button.tag = index
                button.setAccessibilityLabel("\(button.title) · \(event.title)")
                button.setContentHuggingPriority(.required, for: .horizontal)
            }
            let row = NSStackView(views: [identity, NSView(), choose, play, remove])
            row.spacing = 6
            stack.addArrangedSubview(row)
            row.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
            if let trigger = event.celebration {
                let video = videoRow(index, trigger: trigger)
                stack.addArrangedSubview(video)
                video.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
            }
            let separator = NSBox()
            separator.boxType = .separator
            stack.addArrangedSubview(separator)
            separator.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
            rows.append((name, play, remove))
            refresh(index)
        }
        let movieTitle = NSTextField(labelWithString: "Foreground video")
        movieTitle.font = .systemFont(ofSize: 13, weight: .semibold)
        movieName.lineBreakMode = .byTruncatingMiddle
        movieName.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        movieName.textColor = .secondaryLabelColor
        chooseMovie.target = self
        chooseMovie.action = #selector(importMovie)
        removeMovie.target = self
        removeMovie.action = #selector(deleteMovie)
        let movieRow = NSStackView(views: [movieTitle, movieName, NSView.spacer(), chooseMovie, removeMovie])
        stack.addArrangedSubview(movieRow)
        movieRow.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        refreshMovie()
        stack.addArrangedSubview(note)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 24),
            stack.topAnchor.constraint(equalTo: topAnchor, constant: 24),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -24)
        ])
    }

    required init?(coder: NSCoder) { nil }

    private func refresh(_ index: Int) {
        let row = rows[index]
        let clip = try? SoundLibrary.shared.clip(ResetEvent.allCases[index])
        row.name.stringValue = clip?.name ?? "Off"
        row.name.toolTip = clip?.name
        row.play.isEnabled = clip != nil
        row.remove.isEnabled = clip != nil
        previews[index]?.isEnabled = clip != nil && FileManager.default.fileExists(atPath: ResetVideo.file.path)
    }

    @objc private func chooseFile(_ sender: NSButton) {
        guard let window else { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.audio]
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.message = "Choose a sound for \(ResetEvent.allCases[sender.tag].title)"
        panel.prompt = "Choose"
        let index = sender.tag
        panel.beginSheetModal(for: window) { [weak self] result in
            guard let self, result == .OK, let url = panel.url else { return }
            do {
                try SoundLibrary.shared.save(url, for: ResetEvent.allCases[index])
                self.player.clear()
                self.refresh(index)
            } catch {
                let alert = NSAlert(error: error)
                alert.messageText = "Could not import this sound"
                alert.runModal()
            }
        }
    }

    @objc private func removeFile(_ sender: NSButton) {
        player.clear()
        do {
            try SoundLibrary.shared.remove(ResetEvent.allCases[sender.tag])
            refresh(sender.tag)
        } catch { NSAlert(error: error).runModal() }
    }

    @objc private func test(_ sender: NSButton) {
        do { try player.play(ResetEvent.allCases[sender.tag]) }
        catch { NSAlert(error: error).runModal() }
    }
}


private enum SignInAction: Int {
    case automatic, browser, device, manual, cancel, reactivate, copyCode
}

private enum SettingsChange {
    case selectMain(String, Int, Int)
    case signIn(String?, SignInAction)
    case unlock
    case retryEngine
    case launchAtLogin
    case notifications(Bool)
    case display
    case menuContent(periodChanged: Bool)
    /// Chart style only repaints: the data is already loaded.
    case chartStyle
    case appearance
    case hotKey
    case forgetSavedLogin
}

@MainActor
private final class SettingsWindowController: NSObject, NSWindowDelegate, NSTextFieldDelegate {
    private let settings: SettingsStore
    private let onChange: (SettingsChange) -> Void
    private let window: NSWindow

    private let accountList = NSStackView()
    private let mainPopup = NSPopUpButton()
    private let reserveField = NSTextField()
    private let marginField = NSTextField()
    private let applyLimits = NSButton(title: "Save", target: nil, action: nil)
    private var displayedPolicy: MainAccount?
    private let reserveNote = NSTextField(wrappingLabelWithString: "")
    private let engineLabel = NSTextField(labelWithString: "")
    private let addButton = NSButton(title: "Add Account…", target: nil, action: nil)
    private let unlockButton = NSButton(title: "Unlock…", target: nil, action: nil)
    private let retryButton = NSButton(title: "Retry", target: nil, action: nil)
    private let spinner = NSProgressIndicator()
    private let addOptions = NSPopUpButton(frame: .zero, pullsDown: true)
    private var successUntil: Date?
    private var engineSummary = ""
    var signInAnchor: NSWindow { window }

    func showAccounts() {
        tabs.selectTabViewItem(at: 0)
        if !window.isVisible { show(appVersion: MenuProfile.version) }
    }

    func signedIn() {
        let until = Date().addingTimeInterval(5)
        successUntil = until
        engineLabel.stringValue = "✓ Signed in"
        engineLabel.textColor = .systemGreen
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self] in
            guard let self, self.successUntil == until else { return }
            self.successUntil = nil
            self.engineLabel.stringValue = self.engineSummary
            self.engineLabel.textColor = .secondaryLabelColor
        }
    }

    private let launchAtLogin = NSButton(checkboxWithTitle: "Launch at login", target: nil, action: nil)
    private let notifications = NSButton(checkboxWithTitle: "Quota and account alerts", target: nil, action: nil)
    private let hotKeyToggle = NSButton(checkboxWithTitle: "Open menu with \(GlobalHotKey.displayString)", target: nil, action: nil)
    private let showUsageBar = NSButton(title: "Usage", target: nil, action: nil)
    private let showChart = NSButton(title: "Chart", target: nil, action: nil)
    private let meterPopup = NSPopUpButton()
    private let sortPopup = NSPopUpButton()
    private let tabs = NSTabView()
    private let amberSlider = NSSlider()
    private let greenSlider = NSSlider()
    private let amberValue = NSTextField(labelWithString: "")
    private let greenValue = NSTextField(labelWithString: "")
    private let colorPopup = NSPopUpButton()
    private let showPrimary = NSButton(checkboxWithTitle: "5h", target: nil, action: nil)
    private let showSecondary = NSButton(checkboxWithTitle: "Weekly", target: nil, action: nil)
    private let showUsage = NSButton(checkboxWithTitle: "Show usage summary", target: nil, action: nil)
    private let periodPopup = NSPopUpButton()
    private let chartPopup = NSPopUpButton()
    private let savedLoginLabel = NSTextField(labelWithString: "")
    private let forgetButton = NSButton(title: "Forget Saved Login", target: nil, action: nil)
    private let versionLabel = NSTextField(labelWithString: "")
    private let themePopup = NSPopUpButton()
    private let brightnessSlider = NSSlider(value: 0.5, minValue: 0, maxValue: 1, target: nil, action: nil)

    init(settings: SettingsStore, onChange: @escaping (SettingsChange) -> Void) {
        self.settings = settings
        self.onChange = onChange
        window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 520, height: 480),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        super.init()
        window.title = "Codex LB Menu Settings"
        window.isReleasedWhenClosed = false
        window.delegate = self
        buildLayout()
        reload()
    }

    func show(appVersion: String) {
        versionLabel.stringValue = "Codex LB Menu v\(appVersion)"
        reload()
        NSApp.activate(ignoringOtherApps: true)
        if !window.isVisible {
            window.center()
        }
        window.makeKeyAndOrderFront(nil)
    }

    /// Syncs every control with the stored settings (also used after external changes).
    func reload() {
        switch SMAppService.mainApp.status {
        case .enabled:
            launchAtLogin.state = .on
            launchAtLogin.toolTip = nil
        case .requiresApproval:
            launchAtLogin.state = .mixed
            launchAtLogin.toolTip = "Approval required in System Settings > General > Login Items"
        default:
            launchAtLogin.state = .off
            launchAtLogin.toolTip = nil
        }
        for button in [launchAtLogin, notifications, hotKeyToggle] { button.isEnabled = !MenuProfile.preview }
        notifications.state = settings.notificationsEnabled ? .on : .off
        hotKeyToggle.state = settings.globalHotKeyEnabled ? .on : .off
        let components = settings.statusBarComponents
        showUsageBar.state = components.usage ? .on : .off
        showChart.state = components.chart ? .on : .off
        meterPopup.selectItem(at: MeterStyle.allCases.firstIndex(of: settings.meterStyle) ?? 0)
        meterPopup.isEnabled = components.usage
        sortPopup.selectItem(at: AccountMeterSort.allCases.firstIndex(of: settings.accountsSort) ?? 0)
        sortPopup.isEnabled = components.usage
        showLimits(SettingsStore.limits)
        colorPopup.selectItem(at: StatusBarColorMode.allCases.firstIndex(of: settings.statusBarColorMode) ?? 0)
        let items = settings.statusBarItems
        showPrimary.state = items.primary ? .on : .off
        showSecondary.state = items.secondary ? .on : .off
        showUsage.state = settings.showUsageSummary ? .on : .off
        periodPopup.selectItem(at: UsagePeriod.allCases.firstIndex(of: settings.usagePeriod) ?? 1)
        periodPopup.isEnabled = settings.showUsageSummary
        chartPopup.selectItem(at: UsageChartStyle.allCases.firstIndex(of: settings.usageChartStyle) ?? 0)
        // The chart style drives both the menu chart and the status-bar sparkline.
        chartPopup.isEnabled = settings.showUsageSummary || components.chart
        let hasSaved = !MenuProfile.preview && DashboardPasswordStore.hasAny(for: settings.baseURLString)
        savedLoginLabel.stringValue = hasSaved
            ? "A password for the local engine is saved in Keychain."
            : "No password saved for the local engine."
        if MenuProfile.preview {
            savedLoginLabel.stringValue = "Account details and quotas refresh every 30 seconds."
            forgetButton.isHidden = true
        }
        forgetButton.isEnabled = hasSaved
        themePopup.selectItem(at: AppTheme.allCases.firstIndex(of: settings.theme) ?? 0)
        brightnessSlider.doubleValue = settings.brightness
    }

    private func buildLayout() {
        for (button, selector) in [
            (launchAtLogin, #selector(launchAtLoginChanged)),
            (notifications, #selector(notificationsChanged)),
            (hotKeyToggle, #selector(hotKeyChanged)),
            (showPrimary, #selector(displayChanged)),
            (showSecondary, #selector(displayChanged)),
            (showUsage, #selector(menuContentChanged)),
        ] {
            button.target = self
            button.action = selector
        }
        launchAtLogin.allowsMixedState = true

        for button in [showUsageBar, showChart] {
            button.setButtonType(.pushOnPushOff)
            button.target = self
            button.action = #selector(displayChanged)
        }
        showUsageBar.toolTip = "Quota usage bar"
        showChart.toolTip = "Usage sparkline, same data and style as the menu chart"
        meterPopup.addItems(withTitles: MeterStyle.allCases.map(\.title))
        for (index, style) in MeterStyle.allCases.enumerated() {
            meterPopup.item(at: index)?.toolTip = meterStyleTooltip(style)
        }
        meterPopup.target = self
        meterPopup.action = #selector(displayChanged)
        sortPopup.addItems(withTitles: AccountMeterSort.allCases.map(\.title))
        sortPopup.target = self
        sortPopup.action = #selector(displayChanged)
        colorPopup.addItems(withTitles: StatusBarColorMode.allCases.map(\.menuTitle))
        colorPopup.target = self
        colorPopup.action = #selector(displayChanged)
        periodPopup.addItems(withTitles: UsagePeriod.allCases.map(\.title))
        periodPopup.target = self
        periodPopup.action = #selector(periodChanged)
        chartPopup.addItems(withTitles: UsageChartStyle.allCases.map(\.title))
        chartPopup.target = self
        chartPopup.action = #selector(chartStyleChanged)

        themePopup.addItems(withTitles: AppTheme.allCases.map(\.title))
        themePopup.target = self
        themePopup.action = #selector(appearanceChanged)
        brightnessSlider.target = self
        brightnessSlider.action = #selector(appearanceChanged)
        brightnessSlider.isContinuous = true
        brightnessSlider.numberOfTickMarks = 3
        brightnessSlider.widthAnchor.constraint(equalToConstant: 180).isActive = true
        let dim = NSTextField(labelWithString: "Dim")
        let bright = NSTextField(labelWithString: "Bright")
        for label in [dim, bright] {
            label.font = .systemFont(ofSize: 11)
            label.textColor = .secondaryLabelColor
        }
        let resetBrightness = NSButton(title: "Reset", target: self, action: #selector(resetBrightness))
        resetBrightness.controlSize = .small
        let brightnessRow = NSStackView(views: [dim, brightnessSlider, bright, resetBrightness])
        brightnessRow.spacing = 6
        let styleRow = NSStackView(views: [showUsageBar, showChart])
        styleRow.spacing = 8
        let showRow = NSStackView(views: [showPrimary, showSecondary])
        showRow.spacing = 14
        forgetButton.target = self
        forgetButton.action = #selector(forgetLogin)
        savedLoginLabel.textColor = .secondaryLabelColor
        versionLabel.textColor = .tertiaryLabelColor
        versionLabel.font = .systemFont(ofSize: 11)

        func caption(_ text: String) -> NSTextField {
            let label = NSTextField(wrappingLabelWithString: text)
            label.font = .systemFont(ofSize: 11)
            label.textColor = .secondaryLabelColor
            label.preferredMaxLayoutWidth = 330
            return label
        }
        var headers: [NSTextField] = []
        func header(_ text: String) -> NSTextField {
            let label = NSTextField(labelWithString: text)
            label.font = .systemFont(ofSize: 13, weight: .semibold)
            headers.append(label)
            return label
        }

        let rows: [[NSView]] = [
            [header("General"), NSGridCell.emptyContentView],
            [NSGridCell.emptyContentView, launchAtLogin],
            [NSTextField(labelWithString: "Shortcut:"), hotKeyToggle],
            [NSTextField(labelWithString: "Notifications:"), notifications],
            [header("Appearance"), NSGridCell.emptyContentView],
            [NSTextField(labelWithString: "Theme:"), themePopup],
            [NSTextField(labelWithString: "Brightness:"), brightnessRow],
            [header("Status Bar"), NSGridCell.emptyContentView],
            [NSTextField(labelWithString: "Style:"), styleRow],
            [NSTextField(labelWithString: "Usage:"), meterPopup],
            [NSTextField(labelWithString: "Windows:"), showRow],
            [NSTextField(labelWithString: "Chart:"), chartPopup],
            [NSTextField(labelWithString: "Sort:"), sortPopup],
            [header("Menu"), NSGridCell.emptyContentView],
            [NSGridCell.emptyContentView, showUsage],
            [NSTextField(labelWithString: "Usage period:"), periodPopup],
        ]
        let grid = NSGridView(views: rows)
        grid.translatesAutoresizingMaskIntoConstraints = false
        grid.rowSpacing = 9
        grid.columnSpacing = 10
        grid.column(at: 0).xPlacement = .trailing
        grid.rowAlignment = .firstBaseline
        for (index, row) in rows.enumerated() where headers.contains(where: { $0 === row[0] }) {
            let gridRow = grid.row(at: index)
            gridRow.mergeCells(in: NSRange(location: 0, length: 2))
            gridRow.cell(at: 0).xPlacement = .leading
            if index > 0 {
                gridRow.topPadding = 10
            }
        }

        let content = NSView()
        content.addSubview(grid)
        content.addSubview(versionLabel)
        versionLabel.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            grid.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 24),
            grid.trailingAnchor.constraint(lessThanOrEqualTo: content.trailingAnchor, constant: -24),
            grid.topAnchor.constraint(equalTo: content.topAnchor, constant: 20),
            versionLabel.topAnchor.constraint(equalTo: grid.bottomAnchor, constant: 16),
            versionLabel.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -20),
            versionLabel.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -14),
        ])
        tabs.tabViewType = .topTabsBezelBorder
        let accountsTab = NSTabViewItem(identifier: "accounts")
        accountsTab.label = "Accounts"
        accountsTab.view = accountsPage()
        let generalTab = NSTabViewItem(identifier: "general")
        generalTab.label = "General"
        generalTab.view = content
        tabs.addTabViewItem(accountsTab)
        tabs.addTabViewItem(generalTab)
        let soundsTab = NSTabViewItem(identifier: "sounds")
        soundsTab.label = "Resets"
        soundsTab.view = SoundOptions()
        tabs.addTabViewItem(soundsTab)
        let colors = NSTabViewItem(identifier: "colors")
        colors.label = "Colors"
        let title = header("Quota colors")
        for (slider, name) in [(amberSlider, "Amber from"), (greenSlider, "Green from")] {
            slider.minValue = 0
            slider.maxValue = 100
            slider.target = self
            slider.action = #selector(limitsChanged(_:))
            slider.setAccessibilityLabel(name)
            slider.widthAnchor.constraint(equalToConstant: 240).isActive = true
        }
        let controls = NSGridView(views: [
            [NSTextField(labelWithString: "Menu bar"), colorPopup, NSGridCell.emptyContentView],
            [NSTextField(labelWithString: "Amber from"), amberSlider, amberValue],
            [NSTextField(labelWithString: "Green from"), greenSlider, greenValue],
        ])
        controls.rowSpacing = 16
        controls.columnSpacing = 12
        controls.rowAlignment = .firstBaseline
        let stack = NSStackView(views: [title, controls,
            caption("Below the amber threshold, bars turn red. Choose Usage Only or Full Color to see all three colors in the menu bar."),
            caption("Combined bars use the percentage of usable capacity remaining. The 5h total excludes the main account’s reserve and safety margin.")])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 18
        let page = NSView()
        stack.translatesAutoresizingMaskIntoConstraints = false
        page.addSubview(stack)
        stack.leadingAnchor.constraint(equalTo: page.leadingAnchor, constant: 24).isActive = true
        stack.topAnchor.constraint(equalTo: page.topAnchor, constant: 20).isActive = true
        colors.view = page
        tabs.addTabViewItem(colors)

        window.contentView = tabs
        window.setContentSize(NSSize(width: max(540, grid.fittingSize.width + 84),
                                     height: max(520, grid.fittingSize.height + 130)))
    }

    private func showLimits(_ limits: ColorLimits) {
        amberSlider.integerValue = limits.amber
        greenSlider.integerValue = limits.green
        amberValue.stringValue = "\(limits.amber)%"
        greenValue.stringValue = "\(limits.green)%"
    }

    @objc private func limitsChanged(_ sender: NSSlider) {
        let green = Int(greenSlider.doubleValue.rounded())
        let amber = Int(amberSlider.doubleValue.rounded())
        let limits = ColorLimits(amber: sender === amberSlider ? min(amber, green - 1) : amber, green: green)
        showLimits(limits)
        SettingsStore.limits = limits
        onChange(.display)
    }

    private func accountsPage() -> NSView {
        let page = NSView()
        let heading = NSTextField(labelWithString: "ChatGPT accounts")
        heading.font = .systemFont(ofSize: 17, weight: .semibold)
        addButton.target = self
        addButton.action = #selector(addAccount)
        unlockButton.target = self
        unlockButton.action = #selector(unlock)
        retryButton.target = self
        retryButton.action = #selector(retry)
        let header = NSStackView(views: [heading, NSView(), retryButton, unlockButton, addButton, addOptions])
        spinner.style = .spinning
        spinner.controlSize = .small
        spinner.isDisplayedWhenStopped = false
        let progress = NSStackView(views: [spinner, engineLabel])
        progress.spacing = 6
        engineLabel.textColor = .secondaryLabelColor
        engineLabel.font = .systemFont(ofSize: 12)
        engineLabel.lineBreakMode = .byTruncatingTail
        engineLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.borderType = .bezelBorder
        let document = FlippedView()
        scroll.documentView = document
        accountList.orientation = .vertical
        accountList.alignment = .leading
        accountList.spacing = 0
        document.addSubview(accountList)
        document.translatesAutoresizingMaskIntoConstraints = false
        accountList.translatesAutoresizingMaskIntoConstraints = false
        let footer = NSStackView(views: [savedLoginLabel, NSView(), forgetButton])
        savedLoginLabel.font = .systemFont(ofSize: 11)
        forgetButton.controlSize = .small
        mainPopup.target = self
        mainPopup.action = #selector(updateLimitNote)
        mainPopup.setAccessibilityLabel("Main account")
        mainPopup.widthAnchor.constraint(equalToConstant: 250).isActive = true
        let mainTitle = NSTextField(labelWithString: "Main account")
        mainTitle.font = .systemFont(ofSize: 13, weight: .semibold)
        let mainRow = NSStackView(views: [mainTitle, NSView(), mainPopup])
        for (field, label) in [(reserveField, "5h reserve"), (marginField, "Safety margin")] {
            field.delegate = self
            field.alignment = .right
            field.widthAnchor.constraint(equalToConstant: 42).isActive = true
            field.setAccessibilityLabel(label)
            field.target = self
            field.action = #selector(saveLimits)
        }
        applyLimits.target = self
        applyLimits.action = #selector(saveLimits)
        let limitRow = NSStackView(views: [
            NSTextField(labelWithString: "5h reserve"), reserveField, NSTextField(labelWithString: "%"),
            NSView(), NSTextField(labelWithString: "Safety margin"), marginField, NSTextField(labelWithString: "%"),
            NSView(), applyLimits
        ])
        limitRow.spacing = 6
        reserveNote.textColor = .secondaryLabelColor
        reserveNote.font = .systemFont(ofSize: 12)
        reserveNote.preferredMaxLayoutWidth = 460
        for view in [header, progress, mainRow, limitRow, reserveNote, scroll, footer] as [NSView] {
            view.translatesAutoresizingMaskIntoConstraints = false
            page.addSubview(view)
            view.leadingAnchor.constraint(equalTo: page.leadingAnchor, constant: 20).isActive = true
            view.trailingAnchor.constraint(equalTo: page.trailingAnchor, constant: -20).isActive = true
        }
        NSLayoutConstraint.activate([
            header.topAnchor.constraint(equalTo: page.topAnchor, constant: 20),
            progress.topAnchor.constraint(equalTo: header.bottomAnchor, constant: 5),
            mainRow.topAnchor.constraint(equalTo: progress.bottomAnchor, constant: 18),
            limitRow.topAnchor.constraint(equalTo: mainRow.bottomAnchor, constant: 12),
            reserveNote.topAnchor.constraint(equalTo: limitRow.bottomAnchor, constant: 8),
            scroll.topAnchor.constraint(equalTo: reserveNote.bottomAnchor, constant: 14),
            scroll.bottomAnchor.constraint(equalTo: footer.topAnchor, constant: -14),
            footer.bottomAnchor.constraint(equalTo: page.bottomAnchor, constant: -18),
            document.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor),
            accountList.topAnchor.constraint(equalTo: document.topAnchor),
            accountList.leadingAnchor.constraint(equalTo: document.leadingAnchor),
            accountList.trailingAnchor.constraint(equalTo: document.trailingAnchor),
            accountList.bottomAnchor.constraint(equalTo: document.bottomAnchor)
        ])
        return page
    }

    func updateAccounts(_ accounts: [AccountSummary], running: Bool, ready: Bool,
                        error: String?, flow: ReauthFlow?, starting: Bool,
                        main: MainAccount?, saving: Bool) {
        let sorted = accounts.sorted(by: accountSort)
        let keepEdits = displayedPolicy == main && main != nil
        let draftID = keepEdits ? mainPopup.selectedItem?.representedObject as? String : nil
        if !keepEdits {
            reserveField.stringValue = main.map { String($0.reserve) } ?? ""
            marginField.stringValue = main.map { String($0.buffer) } ?? ""
        }
        displayedPolicy = main
        mainPopup.removeAllItems()
        var selected: NSMenuItem?
        for account in sorted {
            let item = NSMenuItem(title: accountTitle(account), action: nil, keyEquivalent: "")
            item.representedObject = account.accountId
            item.toolTip = account.email
            if sorted.contains(where: { $0.accountId != account.accountId && accountTitle($0) == item.title }) {
                item.title += " · \(account.email)"
            }
            mainPopup.menu?.addItem(item)
            if main?.digest == MainAccount.digest(for: account.accountId) { selected = item }
        }
        if let draftID, let draft = mainPopup.itemArray.first(where: { $0.representedObject as? String == draftID }) {
            mainPopup.select(draft)
        } else if let selected {
            mainPopup.select(selected)
        } else {
            mainPopup.insertItem(withTitle: accounts.isEmpty ? "—" : "Choose account…", at: 0)
            mainPopup.selectItem(at: 0)
            mainPopup.item(at: 0)?.isEnabled = false
        }
        mainPopup.isEnabled = ready && running && error == nil && !saving && main != nil && !accounts.isEmpty
        reserveField.isEnabled = mainPopup.isEnabled
        marginField.isEnabled = mainPopup.isEnabled
        updateLimitNote()
        let busy = starting || flow != nil
        let online = !MenuProfile.preview && running && error == nil && ready
        let source = MenuProfile.preview ? "Preview · Read-only accounts" : "Local engine"
        engineSummary = error ?? (running ? "\(source) · \(MenuProfile.baseURL)" : "Starting local engine…")
        if busy || error != nil { successUntil = nil }
        spinner.isHidden = !busy
        if busy { spinner.startAnimation(nil) } else { spinner.stopAnimation(nil) }
        if successUntil == nil {
            engineLabel.textColor = .secondaryLabelColor
            if let flow {
                engineLabel.stringValue = flow.method == "device"
                    ? "Code \(flow.userCode ?? "—") copied · \(flow.accountName)"
                    : "Waiting for sign-in… · \(flow.accountName)"
            } else {
                engineLabel.stringValue = starting ? "Starting sign-in…" : engineSummary
            }
        }
        engineLabel.toolTip = engineLabel.stringValue
        retryButton.isHidden = running || error == nil
        unlockButton.isHidden = MenuProfile.preview || !running || ready
        addButton.isHidden = !MenuProfile.preview && !online
        addButton.isEnabled = online && !busy
        addButton.toolTip = MenuProfile.preview ? "Sign-in is disabled in read-only preview." : nil
        addButton.title = "Add Account…"
        configureOptions(addOptions, account: nil, flow: flow, online: online && !starting)
        addOptions.isHidden = addButton.isHidden
        for row in accountList.arrangedSubviews { row.removeFromSuperview() }
        func append(_ view: NSView) {
            accountList.addArrangedSubview(view)
            view.widthAnchor.constraint(equalTo: accountList.widthAnchor).isActive = true
        }
        if accounts.isEmpty {
            let empty = NSTextField(labelWithString: MenuProfile.preview ? (ready ? "No local accounts found." : "Loading local accounts…") : online ? "Add an account to start using Codex." :
                                    (running ? "Unlock the local account list to continue." : "Waiting for the local engine."))
            empty.textColor = .secondaryLabelColor
            empty.alignment = .center
            let row = NSStackView(views: [empty])
            row.distribution = .fill
            row.heightAnchor.constraint(equalToConstant: 80).isActive = true
            append(row)
        }
        for account in sorted {
            let isMain = selected?.representedObject as? String == account.accountId
            let name = NSTextField(labelWithString: accountTitle(account) + (isMain ? "  ★" : ""))
            if isMain { name.setAccessibilityLabel(accountTitle(account) + ", main account") }
            name.font = .systemFont(ofSize: 13, weight: .semibold)
            let detail = NSTextField(labelWithString: "\(account.email)  ·  \(account.planType.capitalized)")
            detail.textColor = .secondaryLabelColor
            detail.font = .systemFont(ofSize: 11)
            for label in [name, detail] {
                label.lineBreakMode = .byTruncatingMiddle
                label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
                label.toolTip = label.stringValue
            }
            let identity = NSStackView(views: [name, detail])
            identity.orientation = .vertical
            identity.alignment = .leading
            identity.spacing = 3
            let state = NSTextField(labelWithString: account.presentation.label)
            state.font = .systemFont(ofSize: 11, weight: .medium)
            state.textColor = account.presentation.tone == .green ? .systemGreen : .secondaryLabelColor
            let button = NSButton(title: "Sign In Again…",
                                  target: self, action: #selector(reconnect(_:)))
            button.controlSize = .small
            button.identifier = NSUserInterfaceItemIdentifier(account.accountId)
            button.isEnabled = online && !busy
            let options = NSPopUpButton(frame: .zero, pullsDown: true)
            configureOptions(options, account: account, flow: flow, online: online && !starting)
            let row = NSStackView(views: [identity, NSView(), state, button, options])
            row.edgeInsets = NSEdgeInsets(top: 12, left: 14, bottom: 12, right: 14)
            row.spacing = 12
            append(row)
            let rule = NSBox()
            rule.boxType = .separator
            append(rule)
        }
    }

    func setMainBusy() {
        mainPopup.isEnabled = false
        reserveField.isEnabled = false
        marginField.isEnabled = false
        applyLimits.isEnabled = false
    }

    private var draftLimits: (Int, Int)? {
        guard let reserve = Int(reserveField.stringValue), (0...99).contains(reserve),
              let margin = Int(marginField.stringValue), (0...99).contains(margin),
              reserve + margin < 100 else { return nil }
        return (reserve, margin)
    }

    func controlTextDidChange(_ notification: Notification) {
        updateLimitNote()
    }

    @objc private func updateLimitNote() {
        applyLimits.isEnabled = false
        reserveNote.textColor = .secondaryLabelColor
        guard let policy = displayedPolicy else { reserveNote.stringValue = ""; return }
        guard let (reserve, margin) = draftLimits else {
            reserveNote.textColor = .systemRed
            reserveNote.stringValue = "Enter whole percentages from 0 to 99 with a total below 100%."
            return
        }
        reserveNote.stringValue = "Stop new requests on the main account at \(reserve + margin)% of 5h quota remaining." +
            (MenuProfile.preview ? "\nPreview settings are saved separately. Live routing stays unchanged." : "")
        guard let id = mainPopup.selectedItem?.representedObject as? String else { return }
        applyLimits.isEnabled = mainPopup.isEnabled && (policy.digest != MainAccount.digest(for: id)
            || policy.reserve != reserve || policy.buffer != margin)
    }

    @objc private func saveLimits() {
        guard applyLimits.isEnabled, let (reserve, margin) = draftLimits,
              let id = mainPopup.selectedItem?.representedObject as? String else { return }
        onChange(.selectMain(id, reserve, margin))
    }

    private func configureOptions(_ popup: NSPopUpButton, account: AccountSummary?, flow: ReauthFlow?, online: Bool) {
        popup.removeAllItems()
        popup.isBordered = false
        popup.bezelStyle = .accessoryBarAction
        (popup.cell as? NSPopUpButtonCell)?.arrowPosition = .noArrow
        popup.controlSize = .small
        popup.addItem(withTitle: "")
        popup.item(at: 0)?.image = NSImage(systemSymbolName: "ellipsis.circle", accessibilityDescription: "Sign-in options")
        popup.setAccessibilityLabel("Sign-in options")
        popup.toolTip = "Sign-in options"
        popup.isEnabled = online && (account == nil || flow == nil || account?.accountId == flow?.accountId)
        func option(_ title: String, _ action: SignInAction) {
            let item = NSMenuItem(title: title, action: #selector(signInOption(_:)), keyEquivalent: "")
            item.tag = action.rawValue
            item.target = self
            item.representedObject = flow?.accountId ?? account?.accountId
            popup.menu?.addItem(item)
        }
        if let flow {
            if flow.method == "device" {
                option("Open Verification Page", .browser)
                option("Copy Code", .copyCode)
            } else {
                option("Open in Browser", .browser)
                option("Paste Callback URL…", .manual)
            }
            option("Cancel Sign-in", .cancel)
        } else {
            option("Open in Browser", .browser)
            option("Use Device Code", .device)
            if account?.status == "deactivated" { option("Reactivate Only", .reactivate) }
        }
    }

    @objc private func signInOption(_ item: NSMenuItem) {
        guard let action = SignInAction(rawValue: item.tag) else { return }
        onChange(.signIn(item.representedObject as? String, action))
    }

    @objc private func addAccount() { onChange(.signIn(nil, .automatic)) }

    @objc private func reconnect(_ sender: NSButton) {
        if let id = sender.identifier?.rawValue { onChange(.signIn(id, .automatic)) }
    }

    @objc private func unlock() { onChange(.unlock) }
    @objc private func retry() { onChange(.retryEngine) }


    @objc private func launchAtLoginChanged() {
        onChange(.launchAtLogin)
    }

    @objc private func notificationsChanged() {
        onChange(.notifications(notifications.state == .on))
    }

    @objc private func hotKeyChanged() {
        settings.globalHotKeyEnabled = hotKeyToggle.state == .on
        onChange(.hotKey)
    }

    private func meterStyleTooltip(_ style: MeterStyle) -> String {
        switch style {
        case .combined:
            return "Remaining 5h and weekly quota across all connected accounts"
        case .accounts:
            return "One bar per account with the percent, in account order"
        case .accountsLabeled:
            return "Email prefix above each bar"
        }
    }

    @objc private func displayChanged() {
        settings.statusBarComponents = StatusBarComponents(
            usage: showUsageBar.state == .on,
            chart: showChart.state == .on
        )
        meterPopup.isEnabled = showUsageBar.state == .on
        sortPopup.isEnabled = showUsageBar.state == .on
        chartPopup.isEnabled = settings.showUsageSummary || showChart.state == .on
        settings.meterStyle = MeterStyle.allCases[max(0, meterPopup.indexOfSelectedItem)]
        settings.accountsSort = AccountMeterSort.allCases[max(0, sortPopup.indexOfSelectedItem)]
        settings.statusBarColorMode = StatusBarColorMode.allCases[max(0, colorPopup.indexOfSelectedItem)]
        settings.statusBarItems = StatusBarItems(
            primary: showPrimary.state == .on,
            secondary: showSecondary.state == .on
        )
        onChange(.display)
    }

    @objc private func menuContentChanged() {
        settings.showUsageSummary = showUsage.state == .on
        periodPopup.isEnabled = settings.showUsageSummary
        chartPopup.isEnabled = settings.showUsageSummary || showChart.state == .on
        onChange(.menuContent(periodChanged: false))
    }

    @objc private func chartStyleChanged() {
        settings.usageChartStyle = UsageChartStyle.allCases[max(0, chartPopup.indexOfSelectedItem)]
        onChange(.chartStyle)
    }

    @objc private func periodChanged() {
        let period = UsagePeriod.allCases[max(0, periodPopup.indexOfSelectedItem)]
        guard period != settings.usagePeriod else { return }
        settings.usagePeriod = period
        onChange(.menuContent(periodChanged: true))
    }

    @objc private func forgetLogin() {
        onChange(.forgetSavedLogin)
    }

    @objc private func appearanceChanged() {
        settings.theme = AppTheme.allCases[max(0, themePopup.indexOfSelectedItem)]
        settings.brightness = brightnessSlider.doubleValue
        onChange(.appearance)
    }

    @objc private func resetBrightness() {
        brightnessSlider.doubleValue = 0.5
        appearanceChanged()
    }

}

@MainActor
private final class ReauthFlow {
    let accountId: String
    let accountName: String
    let flowId: String?
    let method: String
    let authorizationURL: URL?
    let verificationURL: URL?
    let userCode: String?
    let deviceAuthId: String?
    let intervalSeconds: Int
    let expiresAt: Date
    var pollTask: Task<Void, Never>?
    var webSession: ASWebAuthenticationSession?

    func closeSession() {
        let session = webSession
        webSession = nil
        session?.cancel()
    }

    init(accountId: String, accountName: String, response: OAuthStartResponse) {
        self.accountId = accountId
        self.accountName = accountName
        flowId = response.flowId
        method = response.method == "device" ? "device" : "browser"
        authorizationURL = response.authorizationUrl.flatMap(URL.init(string:))
        verificationURL = response.verificationUrl.flatMap(URL.init(string:))
        userCode = response.userCode
        deviceAuthId = response.deviceAuthId
        intervalSeconds = max(1, response.intervalSeconds ?? 2)
        // Browser flows expire server-side after 15 minutes.
        expiresAt = Date().addingTimeInterval(TimeInterval(response.expiresInSeconds ?? 15 * 60))
    }
}

@MainActor
private final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate, ASWebAuthenticationPresentationContextProviding {
    private let settings = SettingsStore()
    private let engine = EmbeddedEngine()
    private let resetSounds = ResetSounds()
    private lazy var client = CodexLBClient(settings: settings, engine: engine)
    private let newAccount = UUID().uuidString
    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private var overview: DashboardOverview?
    private var authSession: AuthSession?
    private var latestError: String?
    private var isRefreshing = false
    private var isMenuOpen = false
    private var lastRefreshedAt: Date?
    private var refreshTimer: Timer?
    private let announcementSounds = ResetSounds()
    private var scheduledReset: Date?
    private var nextScheduleCheck = Date.distantPast
    private var countdownTimer: Timer?

    private func checkSchedule() {
        guard !MenuProfile.preview, Date() >= nextScheduleCheck else { return }
        nextScheduleCheck = Date().addingTimeInterval(300)
        Task {
            let url = URL(string: "https://codex-resets.com/api/resets")!
            let request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 12)
            let session = URLSession(configuration: .ephemeral)
            defer { session.finishTasksAndInvalidate() }
            guard let (data, response) = try? await session.data(for: request),
                  (response as? HTTPURLResponse)?.statusCode == 200,
                  let schedule = try? JSONDecoder().decode(ResetSchedule.self, from: data) else { return }
            let defaults = UserDefaults.standard
            let key = "seenResetAnnouncements"
            let previous = defaults.stringArray(forKey: key)
            let result = schedule.announcements(previous: previous)
            if result.seen != previous { defaults.set(result.seen, forKey: key) }
            if result.notify {
                try? announcementSounds.play(.announcement, video: .announcement)
            }
            let date = schedule.upcoming()
            guard date != scheduledReset else { return }
            scheduledReset = date
            updateStatusTitle()
            rebuildMenu(updateVisiblePanel: true)
        }
    }
    private var accountMutations: [String: AccountMutation] = [:]
    private var reauthFlows: [String: ReauthFlow] = [:]
    private var startingSignIn: UUID?
    private lazy var notifier = StatusNotifier(settings: settings)
    /// Saved-credential login is tried once per server until it succeeds, so a stale password
    /// doesn't hit the server's login rate limiter on every refresh.
    private var autoLoginAttemptedForURL: String?
    private var savedLoginError: String?
    /// Discard in-flight results if the local service exits.
    private var refreshGeneration = 0
    /// Live reset-credit counts for accounts whose overview summary reported none: that summary comes
    /// from a replica-local snapshot that can be empty while credits exist (codex-lb#2693).
    private var liveResetCredits: [String: Int] = [:]
    private var resetCreditProbeDates: [String: Date] = [:]
    private var isProbingResetCredits = false
    /// Accounts where a consume came back "no available reset credit": the usage counter reported
    /// credits the server could not redeem, so the probe stays off until the server's own summary
    /// reports credits for the account again.
    private var accountsWithoutConsumableCredits: Set<String> = []
    private var appearanceObservation: NSKeyValueObservation?
    /// Set when a refresh fails while older data is still shown.
    private var offlineSince: Date?
    private var hotKey: GlobalHotKey?
    private var rightClickMonitor: Any?
    private var statusClickMonitor: Any?
    /// Account ids in the order the accounts meter draws them, for click-to-open-account-menu.
    private var statusBarAccountIDs: [String] = []
    /// Per-cell widths of the accounts meter, for click hit-testing.
    private var statusBarCellWidths: [CGFloat] = []
    /// Width of the meter portion of the status image (the graph, if shown, sits to its right).
    private var statusBarMeterWidth: CGFloat = 0
    private var settingsWindow: SettingsWindowController?
    private var mainAccount: MainAccount?
    private var savingMain = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        setStatusTitle("...")
        notifier.onActivate = { [weak self] in
            self?.statusItem.button?.performClick(nil)
        }
        if !MenuProfile.preview { notifier.configure() }
        installEditMenu()
        // Left-clicking the item opens the menu with the account details, like the rest of it;
        // right-clicking one of the accounts meter's bars opens that account's action menu (the same
        // gesture the account cards use). Menu tracking swallows mouseDown, so intercept locally.
        statusClickMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] event in
            guard let self, let button = self.statusItem.button,
                  let window = event.window, window === button.window else {
                return event
            }
            guard event.type == .rightMouseDown || event.modifierFlags.contains(.control) else {
                return event
            }
            let point = button.convert(event.locationInWindow, from: nil)
            if let index = self.statusBarAccountIndex(at: point, in: button) {
                self.showAccountMenu(self.statusBarAccountIDs[index])
                return nil
            }
            return event
        }
        applyAppearance()
        updateGlobalHotKey()
        // Layer colors are resolved once per build, so rebuild when System theme flips light/dark.
        appearanceObservation = NSApp.observe(\.effectiveAppearance) { [weak self] _, _ in
            Task { @MainActor in
                self?.rebuildMenu(updateVisiblePanel: self?.isMenuOpen ?? false)
            }
        }
        rebuildMenu()
        engine.onChange = { [weak self] failure in
            guard let self else { return }
            self.refreshGeneration += 1
            self.mainAccount = nil
            self.latestError = failure
            if failure != nil {
                self.cancelAllReauthFlows()
                self.resetSounds.clear()
                self.overview = nil
                self.authSession = nil
                self.setStatusTitle("Offline")
                self.rebuildMenu()
            } else {
                self.autoLoginAttemptedForURL = nil
                Task { await self.refreshWhenIdle(menuWasOpen: false) }
            }
        }
        engine.start()
        checkSchedule()
        refreshTimer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.checkSchedule()
                await self?.refresh()
            }
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        countdownTimer?.invalidate()
        refreshTimer?.invalidate()
        engine.stop()
    }

    private func refreshActivity() {
        guard overview != nil else { return }
        let generation = refreshGeneration
        let previous = lastRefreshedAt
        Task {
            let id = await AccountActivity.load()
            guard generation == refreshGeneration, previous == lastRefreshedAt,
                  overview?.accounts.contains(where: { ($0.isCurrent == true) != ($0.accountId == id) }) == true else { return }
            overview?.markCurrent(id)
            rebuildMenu(updateVisiblePanel: isMenuOpen)
        }
    }

    func menuWillOpen(_ menu: NSMenu) {
        refreshActivity()
        isMenuOpen = true
        // Right-clicking an account card opens its actions. Menu tracking swallows rightMouseDown,
        // so find the card under the pointer from a local event monitor instead.
        guard rightClickMonitor == nil else { return }
        rightClickMonitor = NSEvent.addLocalMonitorForEvents(matching: [.rightMouseDown, .leftMouseDown]) { event in
            guard event.type == .rightMouseDown || event.modifierFlags.contains(.control),
                  let content = event.window?.contentView,
                  var view = content.hitTest(content.convert(event.locationInWindow, from: nil)) else {
                return event
            }
            while !(view is AccountCardView) {
                guard let parent = view.superview else { return event }
                view = parent
            }
            (view as? AccountCardView)?.openContextMenu()
            return nil
        }
    }

    func menuDidClose(_ menu: NSMenu) {
        isMenuOpen = false
        if let rightClickMonitor {
            NSEvent.removeMonitor(rightClickMonitor)
            self.rightClickMonitor = nil
        }
    }

    private func refresh(menuWasOpen: Bool? = nil) async {
        guard engine.running, !isRefreshing else {
            return
        }
        let wasMenuOpen = menuWasOpen ?? isMenuOpen
        let generation = refreshGeneration
        isRefreshing = true
        // Keep the last known quota visible during a refresh instead of flashing "...".
        if overview == nil {
            setStatusTitle("...")
        }
        rebuildMenu(updateVisiblePanel: wasMenuOpen)
        defer {
            isRefreshing = false
            rebuildMenu(updateVisiblePanel: isMenuOpen)
        }

        do {
            if MenuProfile.preview {
                let snapshot = try await PreviewAccounts.load()
                if mainAccount == nil { mainAccount = try await client.mainAccount() }
                guard generation == refreshGeneration else { return }
                resetSounds.observe(snapshot.accounts)
                overview = snapshot
                lastRefreshedAt = Date()
                latestError = nil
                offlineSince = nil
                updateStatusTitle()
                return
            }
            do {
                authSession = try await client.getSession()
            } catch ClientError.unauthorized {
                authSession = nil
            }
            guard generation == refreshGeneration else {
                return
            }
            // A passwordless guest session also reports "authenticated", so the role has to match the
            // saved one as well — otherwise a saved admin login is silently never restored.
            let savedRole = settings.loginRole(for: settings.baseURLString)
            let needsSavedLogin = authSession?.authenticated != true
                || (savedRole == .admin && authSession?.role != "admin")
            if !needsSavedLogin {
                autoLoginAttemptedForURL = nil
            } else if autoLoginAttemptedForURL != settings.baseURLString {
                await restoreSavedLogin()
            }
            var fetched = try await client.fetchOverview()
            fetched.markCurrent(await AccountActivity.load())
            if mainAccount == nil && authSession?.role == "admin" {
                mainAccount = try await client.mainAccount()
            }
            // A restarted engine may have invalidated this refresh.
            guard generation == refreshGeneration else {
                return
            }
            resetSounds.observe(fetched.accounts)
            overview = fetched
            lastRefreshedAt = Date()
            latestError = nil
            offlineSince = nil
            updateStatusTitle()
            notifier.process(fetched.accounts)
            // The server's own summary reporting credits is the only evidence that a consume can
            // succeed, so re-arm the probe for those accounts.
            accountsWithoutConsumableCredits.subtract(
                fetched.accounts.filter { ($0.availableResetCredits ?? 0) > 0 }.map(\.accountId)
            )
            Task { await probeLiveResetCredits(accounts: fetched.accounts) }
        } catch ClientError.unauthorized {
            resetSounds.clear()
            mainAccount = nil
            overview = nil
            latestError = "Unlock accounts in Settings"
            setStatusTitle("Login")
            if let savedLoginError {
                latestError = "Unlock accounts in Settings (saved login failed: \(savedLoginError))"
                self.savedLoginError = nil
            }
        } catch {
            latestError = error.localizedDescription
            if overview != nil {
                // Keep the last good data on screen, dimmed, instead of replacing everything with "Error".
                offlineSince = offlineSince ?? Date()
                updateStatusTitle()
            } else {
                setStatusTitle("Error")
            }
        }
    }

    /// Signs in with the last role used for the local engine (Keychain password, or passwordless guest).
    /// Failures are swallowed: the overview fetch that follows reports "Unlock accounts in Settings".
    private func restoreSavedLogin() async {
        let baseURL = settings.baseURLString
        do {
            switch settings.loginRole(for: baseURL) {
            case .admin:
                guard let password = DashboardPasswordStore.read(.admin, for: baseURL) else {
                    return
                }
                autoLoginAttemptedForURL = baseURL
                let session = try await client.loginPassword(password)
                if session.totpRequiredOnLogin {
                    guard let code = promptText(
                        title: "TOTP required",
                        message: "Enter the local TOTP code to restore the saved admin login.",
                        defaultValue: "",
                        secure: false
                    ), !code.isEmpty else {
                        return
                    }
                    authSession = try await client.verifyTotp(code)
                } else {
                    authSession = session
                }
            case .guest:
                let password = DashboardPasswordStore.read(.guest, for: baseURL)
                // Only attempt passwordless guest when the server said it doesn't need a password.
                guard password != nil || authSession?.guestAccessEnabled == true && authSession?.guestPasswordRequired == false else {
                    return
                }
                autoLoginAttemptedForURL = baseURL
                authSession = try await client.loginGuest(password: password)
            }
            if authSession?.authenticated == true {
                autoLoginAttemptedForURL = nil
            }
        } catch {
            savedLoginError = error.localizedDescription
            // A wrong password (401) stays latched so the stale password is not re-sent every
            // refresh; a hiccup (offline, 5xx, rate limit) must not disable automatic login until
            // the app restarts.
            if case ClientError.unauthorized = error {
                return
            }
            autoLoginAttemptedForURL = nil
        }
    }

    private func setStatusTitle(_ text: String) {
        countdownTimer?.invalidate()
        statusItem.button?.appearsDisabled = false
        statusItem.button?.image = nil
        statusItem.button?.imagePosition = .noImage
        statusItem.button?.attributedTitle = NSAttributedString(string: text, attributes: [.font: NSFont.menuBarFont(ofSize: 0)])
        statusItem.button?.toolTip = nil
    }

    private func updateStatusTitle() {
        countdownTimer?.invalidate()
        guard let overview else {
            statusBarAccountIDs = []
            statusBarCellWidths = []
            statusBarMeterWidth = 0
            setStatusTitle(latestError == nil ? "Status" : "Error")
            return
        }

        let displayed = overview.accounts.map { $0.forDisplay(mainAccount) }
        let summary = QuotaSummary(accounts: displayed)
        let components = settings.statusBarComponents
        let items = settings.statusBarItems
        let colorMode = settings.statusBarColorMode
        let meterStyle = settings.meterStyle
        let segments = statusTitleSegments(
            primary: summary.primary,
            secondary: summary.secondary,
            monthly: summary.monthly,
            activeCount: summary.activeCount,
            totalCount: displayed.count,
            attentionCount: summary.attentionCount,
            items: items,
            components: components
        )
        let font = NSFont.monospacedDigitSystemFont(ofSize: NSFont.menuBarFont(ofSize: 0).pointSize, weight: .regular)
        let title = NSMutableAttributedString()
        for (index, segment) in segments.enumerated() {
            if index > 0 {
                title.append(NSAttributedString(string: " ", attributes: [.font: font]))
            }
            var attributes: [NSAttributedString.Key: Any] = [.font: font]
            if segment.kind == .attention {
                attributes[.font] = NSFont.monospacedDigitSystemFont(ofSize: font.pointSize, weight: .heavy)
            }
            // nil keeps the default menu bar text color (adapts to light/dark and highlight).
            if let tone = statusSegmentTone(segment.kind, mode: colorMode) {
                attributes[.foregroundColor] = menuBarColor(tone)
            }
            title.append(NSAttributedString(string: segment.text, attributes: attributes))
        }

        let fiveHours = QuotaTotal(displayed.map { $0.usage?.primaryRemainingPercent }, withheldCapacity: displayed.reduce(0) { $0 + $1.withheld })
        let week = QuotaTotal(displayed.map { $0.usage?.secondaryRemainingPercent })
        var countdown: FiveHourCountdown?
        if components.usage && items.primary && meterStyle == .combined && offlineSince == nil {
            let readings = displayed.filter {
                isCountedForQuota(status: $0.status) && ($0.windowMinutesPrimary ?? 300) == 300
            }.map { ($0.usage?.primaryRemainingPercent, $0.usage?.primaryRemainingPercent == Double(100 - $0.withheld) ? nil : $0.resetAtPrimary) }
            countdown = FiveHourCountdown(readings)
        }
        let reset = scheduledReset.flatMap { ResetSchedule.countdown(to: $0) }
        if let next = [countdown?.nextChange, reset?.nextChange].compactMap({ $0 }).min() {
            let timer = Timer(fire: next, interval: 0, repeats: false) { [weak self] _ in
                Task { @MainActor in
                    guard let self else { return }
                    if let date = self.scheduledReset, date <= Date() {
                        self.scheduledReset = nil
                        self.rebuildMenu(updateVisiblePanel: true)
                    }
                    self.updateStatusTitle()
                }
            }
            countdownTimer = timer
            RunLoop.main.add(timer, forMode: .common)
        }
        var totals: [QuotaTotal] = []
        var meterValues: [Double?] = []
        var accountLabels: [String?] = []
        var meterWindows: [[Double?]] = []
        var accountOverflow = 0
        if components.usage {
            if meterStyle == .accounts || meterStyle == .accountsLabeled {
                // One bar per counted account, worst first (see `statusBarAccountMeter`).
                let keys = displayed.map { account in
                    // Windows the cell draws, Weekly first. The tightest one drives the percent and the
                    // color, so an account with a full 5h window but an exhausted weekly reads 0%.
                    var windows: [Double?] = []
                    if items.secondary, let secondary = account.usage?.secondaryRemainingPercent {
                        windows.append(secondary)
                    }
                    if items.primary, let primary = account.usage?.primaryRemainingPercent {
                        windows.append(primary)
                    }
                    if windows.isEmpty {
                        // Nothing for the enabled windows: fall back to whatever the account reports
                        // so the cell still says something (at most two halves to draw).
                        windows = Array(
                            [account.usage?.secondaryRemainingPercent,
                             account.usage?.primaryRemainingPercent,
                             account.usage?.monthlyRemainingPercent].compactMap { $0 }.prefix(2)
                        )
                    }
                    // The label follows the account's display name: the alias when set, else the email
                    // prefix, cut to the width of the bar it sits above.
                    let label: String?
                    if let alias = account.alias, !alias.isEmpty {
                        label = accountMeterLabel(alias, maxWidth: AccountMeterMetrics.barWidth, width: AccountMeterMetrics.labelWidth)
                    } else {
                        label = accountMeterLabel(email: account.email, maxWidth: AccountMeterMetrics.barWidth, width: AccountMeterMetrics.labelWidth)
                    }
                    return AccountQuotaKey(status: account.status, windows: windows, label: label, accountId: account.accountId)
                }
                let meter = statusBarAccountMeter(keys, sort: settings.accountsSort)
                // The value, label and windows arrays must stay the same length: the drawing loop
                // indexes all three, and an empty list still draws one placeholder bar.
                meterValues = meter.entries.isEmpty ? [nil] : meter.entries.map(\.value)
                accountLabels = meter.entries.isEmpty ? [nil] : meter.entries.map(\.label)
                meterWindows = meter.entries.isEmpty ? [[]] : meter.entries.map(\.windows)
                accountOverflow = meter.overflow
                statusBarAccountIDs = meter.entries.compactMap(\.accountId)
                statusBarCellWidths = AccountMeterMetrics.cellWidths(values: meterValues)
                statusBarMeterWidth = AccountMeterMetrics.imageWidth(cellWidths: statusBarCellWidths, overflow: accountOverflow)
            } else {
                statusBarAccountIDs = []
                statusBarCellWidths = []
                statusBarMeterWidth = 0
                func append(_ label: String, _ total: QuotaTotal) {
                    accountLabels.append(label)
                    totals.append(total)
                    meterValues.append(total.fill)
                }
                if fiveHours.reported == 0 && week.reported == 0 && summary.monthly != nil {
                    append("M", QuotaTotal(displayed.map { $0.usage?.monthlyRemainingPercent }))
                } else {
                    if items.secondary { append(reset.map { $0.text + "   W" } ?? "W", week) }
                    if items.primary || !items.secondary { append("5h", fiveHours) }
                }
            }
        } else {
            // The usage bar is hidden: drop the hit-testing state too, or a right click on the
            // sparkline or the logo opens a stale per-account menu.
            statusBarAccountIDs = []
            statusBarCellWidths = []
            statusBarMeterWidth = 0
        }
        var graphPoints: [Double]?
        if components.chart {
            let points = (overview.trends?.tokens ?? []).sorted { $0.t < $1.t }.map(\.v)
            if points.count >= 2 {
                graphPoints = points
            }
        }
        let button = statusItem.button
        // The app logo marks the item when every component is off, keeping it visible/clickable.
        let statusImage = statusBarImage(meterValues: meterValues, totals: totals, countdown: countdown, meterStyle: meterStyle, graphPoints: graphPoints, chartStyle: settings.usageChartStyle, colorMode: colorMode, overflowCount: accountOverflow, labels: accountLabels, windows: meterWindows)
            ?? (components.usage || components.chart ? nil : statusBarLogoImage())
        if let image = statusImage {
            button?.image = image
            button?.imagePosition = title.length == 0 ? .imageOnly : .imageLeading
            if title.length > 0 {
                title.insert(NSAttributedString(string: " ", attributes: [.font: font]), at: 0)
            }
        } else {
            button?.image = nil
            button?.imagePosition = .noImage
        }
        if offlineSince != nil {
            title.addAttribute(.foregroundColor, value: NSColor.labelColor.withAlphaComponent(0.4),
                               range: NSRange(location: 0, length: title.length))
        }
        if MenuProfile.preview {
            title.append(NSAttributedString(string: " DEV", attributes: [.font: NSFont.systemFont(ofSize: 10, weight: .semibold)]))
            if button?.image != nil { button?.imagePosition = .imageLeading }
            button?.setAccessibilityLabel("Codex LB Menu DEV · \(displayed.count) accounts")
        }
        button?.attributedTitle = title
        button?.appearsDisabled = offlineSince != nil

        var tooltip = [
            "Weekly \(week.detail) · 5h \(fiveHours.detail)",
            "Usable quota across \(displayed.count) connected accounts.",
        ]
        if let countdown {
            tooltip[0] += " · Next 5h reset in \(countdown.text)"
        }
        if meterStyle == .combined {
            button?.setAccessibilityLabel("\(MenuProfile.preview ? "Codex LB Menu DEV" : appDisplayName) · \(displayed.count) accounts · \(tooltip[0])")
        }
        if meterStyle == .accounts || meterStyle == .accountsLabeled {
            var perAccount = displayed
                .filter { isCountedForQuota(status: $0.status) }
                .compactMap { account -> (Double, String)? in
                    // Both windows read better than the tightest alone when the account has two — the
                    // same reason the meter cell splits its bar.
                    let declared: [(String, Double?)] = [("5h", account.usage?.primaryRemainingPercent),
                                                         ("W", account.usage?.secondaryRemainingPercent),
                                                         ("M", account.usage?.monthlyRemainingPercent)]
                    let present = declared.compactMap { pair in pair.1.map { (pair.0, $0) } }
                    guard let tightest = present.map(\.1).min() else {
                        return nil
                    }
                    let detail = present.count > 1
                        ? present.map { "\($0.0) \(formatPercent($0.1))" }.joined(separator: " ")
                        : formatPercent(tightest)
                    // The tooltip has room for the whole name, unlike the bar label.
                    let label = account.alias.flatMap { $0.isEmpty ? nil : $0 } ?? accountEmailPrefix(account.email)
                    let text = label.map { "\($0) \(detail)" } ?? detail
                    return (tightest, text)
                }
            switch settings.accountsSort {
            case .usage:
                perAccount.sort { $0.0 < $1.0 }
            case .usageBest:
                perAccount.sort { $0.0 > $1.0 }
            case .name:
                perAccount.sort { $0.1.localizedCaseInsensitiveCompare($1.1) == .orderedAscending }
            case .server:
                break
            }
            if !perAccount.isEmpty {
                tooltip.insert("Accounts: \(perAccount.map(\.1).joined(separator: " · "))", at: 1)
                tooltip.append("Right-click an account's bar for its actions.")
            }
        }
        if summary.attentionCount > 0 {
            tooltip.append("\(summary.attentionCount) account(s) need re-authentication.")
        }
        if offlineSince != nil {
            tooltip.insert("\(staleDataLabel(lastSuccess: lastRefreshedAt)): \(latestError ?? "server unreachable")", at: 0)
        }
        if MenuProfile.preview { tooltip.insert("Codex LB Menu · Read-only preview", at: 0) }
        button?.toolTip = tooltip.joined(separator: "\n")
    }

    /// Bitmap-backed image with a 1x and a 2x representation. Drawing into explicit reps (rather
    /// than through `NSImage(size:flipped:handler:)`) keeps glyphs and hairlines on whole pixels:
    /// the handler path rasterizes text with a sub-pixel shift, which the 1x menu bar renders as a
    /// soft, washed-out glyph next to the text other menu-bar apps draw.
    private func menuBarImage(width: CGFloat, height: CGFloat, draw: () -> Void) -> NSImage {
        let size = NSSize(width: width.rounded(), height: height.rounded())
        let image = NSImage(size: size)
        for scale in 1...2 {
            guard let rep = NSBitmapImageRep(
                bitmapDataPlanes: nil, pixelsWide: Int(size.width) * scale, pixelsHigh: Int(size.height) * scale,
                bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
            ) else {
                continue
            }
            rep.size = size
            image.addRepresentation(rep)
            NSGraphicsContext.saveGraphicsState()
            // The context maps the point-size box onto the pixel buffer by itself (1x, 2x).
            NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
            draw()
            NSGraphicsContext.restoreGraphicsState()
        }
        return image
    }

    /// Meter image for the chosen shape. Monochrome renders as a template image so macOS tints it.
    private func quotaMeterImage(_ values: [Double?], totals: [QuotaTotal], countdown: FiveHourCountdown?, meterStyle: MeterStyle, colorMode: StatusBarColorMode, overflowCount: Int = 0, labels: [String?]? = nil, windows: [[Double?]]? = nil) -> NSImage {
        let tones = values.map { $0.map { statusMeterTone(quotaTone(for: $0, limits: SettingsStore.limits), mode: colorMode) } ?? nil }
        let isTemplate = tones.allSatisfy { $0 == nil }
        let image: NSImage
        switch meterStyle {
        case .combined:
            let height: CGFloat = 19
            let barWidth: CGFloat = 34
            let gap: CGFloat = 9
            let font = AccountMeterMetrics.percentFont
            let titles = values.indices.map { labels?[$0] ?? "" }
            var texts = totals.map(\.text)
            if let countdown, let index = titles.firstIndex(of: "5h") {
                texts[index] += "  \(countdown.text)"
            }
            func width(_ text: String) -> CGFloat {
                (text as NSString).size(withAttributes: [.font: font]).width.rounded(.up)
            }
            let widths = values.indices.map { index in
                width(titles[index]) + 4 + barWidth + 4 + width(texts[index])
            }
            image = menuBarImage(width: widths.reduce(0, +) + gap * CGFloat(max(0, values.count - 1)), height: height) { [weak self] in
                func draw(_ text: String, at x: CGFloat) {
                    let size = (text as NSString).size(withAttributes: [.font: font])
                    (text as NSString).draw(at: NSPoint(x: x, y: ((height - size.height) / 2).rounded()),
                                           withAttributes: [.font: font, .foregroundColor: menuBarInk()])
                }
                // Include the percent glyph’s overshoot and align both edges to physical pixels.
                let scale = NSGraphicsContext.current?.cgContext.ctm.d.magnitude ?? 1
                let barHeight = (font.capHeight * scale).rounded(.up) / scale + 1
                let barY = (((height - barHeight) / 2) * scale).rounded(.down) / scale
                var x: CGFloat = 0
                for (index, value) in values.enumerated() {
                    draw(titles[index], at: x)
                    let barX = x + width(titles[index]) + 4
                    let track = NSRect(x: barX, y: barY, width: barWidth, height: barHeight)
                    let path = NSBezierPath(roundedRect: track, xRadius: barHeight / 2, yRadius: barHeight / 2)
                    menuBarInk().withAlphaComponent(0.25).setFill()
                    path.fill()
                    if let value, value > 0 {
                        NSGraphicsContext.saveGraphicsState()
                        path.addClip()
                        let color = tones[index].flatMap { self?.menuBarColor($0) } ?? menuBarInk()
                        color.setFill()
                        NSRect(x: barX, y: track.minY, width: track.width * CGFloat(value / 100), height: barHeight).fill()
                        NSGraphicsContext.restoreGraphicsState()
                    }
                    draw(texts[index], at: track.maxX + 4)
                    x += widths[index] + gap
                }
            }

        case .accounts, .accountsLabeled:
            // One bar per counted account in a single row, in the server's account order
            // (see `statusBarAccountMeter`), up to 10 bars then a `+N` marker. Each bar shows the
            // percent beside it like the account cards; `.accountsLabeled` adds the email prefix
            // above the bar (and widens the bars so the longest label fits without clipping).
            let showsLabel = meterStyle == .accountsLabeled
            let height: CGFloat = showsLabel ? 20 : 18
            let barHeight = AccountMeterMetrics.barHeight
            let gap = AccountMeterMetrics.gap
            let barWidth = AccountMeterMetrics.barWidth
            let percentGap = AccountMeterMetrics.percentGap
            let cellWidths = AccountMeterMetrics.cellWidths(values: values)
            let width = AccountMeterMetrics.imageWidth(cellWidths: cellWidths, overflow: overflowCount)
            image = menuBarImage(width: width, height: height) { [weak self] in
                let barY: CGFloat = showsLabel ? 0 : ((height - barHeight) / 2).rounded()
                let percentFont = AccountMeterMetrics.percentFont
                var x: CGFloat = 0
                // The color is resolved at the call site: a nested function is nonisolated here, and
                // `menuBarColor` is main-actor isolated.
                func drawBar(in track: NSRect, value: Double?, color: NSColor) {
                    menuBarInk().withAlphaComponent(0.25).setFill()
                    NSBezierPath(roundedRect: track, xRadius: track.height / 2, yRadius: track.height / 2).fill()
                    guard let value else {
                        return
                    }
                    let fraction = CGFloat(min(max(value, 0), 100) / 100)
                    var fill = track
                    fill.size.width = max(fraction > 0 ? track.height : 0, track.width * fraction)
                    color.setFill()
                    NSBezierPath(roundedRect: fill, xRadius: track.height / 2, yRadius: track.height / 2).fill()
                }
                for (index, value) in values.enumerated() {
                    // A cell with two windows (5h and Weekly) splits its bar in half so both read at
                    // once; the percent beside it is the tightest of the two.
                    let cellWindows = windows.flatMap { index < $0.count ? $0[index] : nil }?.compactMap { $0 } ?? []
                    if cellWindows.count > 1 {
                        let half = ((barWidth - 2) / 2).rounded(.down)
                        for (slot, windowValue) in cellWindows.prefix(2).enumerated() {
                            let tone = statusMeterTone(quotaTone(for: windowValue, limits: SettingsStore.limits), mode: colorMode)
                            drawBar(
                                in: NSRect(x: x + CGFloat(slot) * (half + 2), y: barY, width: half, height: barHeight),
                                value: windowValue,
                                color: tone.flatMap { self?.menuBarColor($0) } ?? menuBarInk()
                            )
                        }
                    } else {
                        drawBar(
                            in: NSRect(x: x, y: barY, width: barWidth, height: barHeight),
                            value: value,
                            color: tones[index].flatMap { self?.menuBarColor($0) } ?? menuBarInk()
                        )
                    }
                    if let value {
                        let percent = formatPercent(value) as NSString
                        let size = percent.size(withAttributes: [.font: percentFont])
                        // Whole-point origin: a half-point would soften the glyphs, which stands out
                        // next to the text the other menu-bar apps draw on the pixel grid.
                        percent.draw(at: NSPoint(x: x + barWidth + percentGap, y: ((height - size.height) / 2).rounded()),
                                     withAttributes: [.font: percentFont, .foregroundColor: menuBarInk()])
                    }
                    if showsLabel, let labels, index < labels.count, let label = labels[index], !label.isEmpty {
                        let size = label.size(withAttributes: [.font: AccountMeterMetrics.labelFont])
                        let labelY = (height - size.height - 1).rounded()
                        label.draw(at: NSPoint(x: x, y: labelY), withAttributes: [.font: AccountMeterMetrics.labelFont, .foregroundColor: menuBarInk()])
                    }
                    x += cellWidths[index] + gap
                }
                if overflowCount > 0 {
                    let text = "+\(overflowCount)" as NSString
                    let font = NSFont.monospacedDigitSystemFont(ofSize: 8, weight: .semibold)
                    let size = text.size(withAttributes: [.font: font])
                    text.draw(at: NSPoint(x: x + 4, y: ((height - size.height) / 2).rounded()),
                              withAttributes: [.font: font, .foregroundColor: menuBarInk()])
                }
            }
        }
        image.isTemplate = isTemplate
        image.accessibilityDescription = "Quota usage"
        return image
    }

    /// The app icon's mark (terminal prompt + quota bar) as a transparent glyph with a thin
    /// outline, like the other menu-bar icons: the `>_` prompt follows the label color with bold
    /// strokes, and the quota bar keeps the icon's signature green.
    private func statusBarLogoImage() -> NSImage {
        menuBarImage(width: 18, height: 18) { drawStatusBarLogo() }
    }

    /// Draws the logo mark in the 18pt box. Odd stroke widths sit on half points (`0.5`, `17.5`)
    /// so their edges fall on whole pixels at 1x.
    private func drawStatusBarLogo() {
        let green = NSColor(srgbRed: 0x12 / 255, green: 0xA1 / 255, blue: 0x50 / 255, alpha: 1)
        let outline = NSBezierPath(roundedRect: NSRect(x: 0.5, y: 0.5, width: 17, height: 17), xRadius: 6.2, yRadius: 6.2)
        outline.lineWidth = 1
        menuBarInk().setStroke()
        outline.stroke()

        let chevron = NSBezierPath()
        chevron.move(to: NSPoint(x: 4.5, y: 13.7))
        chevron.line(to: NSPoint(x: 8.1, y: 10.8))
        chevron.line(to: NSPoint(x: 4.5, y: 7.9))
        chevron.lineWidth = 2.2
        chevron.lineCapStyle = .round
        chevron.lineJoinStyle = .round
        menuBarInk().setStroke()
        chevron.stroke()

        // The cursor straddles the chevron's bottom tip, like the icon's `_`.
        menuBarInk().setFill()
        NSBezierPath(roundedRect: NSRect(x: 9.3, y: 6.5, width: 5.4, height: 2.25), xRadius: 1.1, yRadius: 1.1).fill()

        menuBarInk().withAlphaComponent(0.35).setFill()
        NSBezierPath(roundedRect: NSRect(x: 4.5, y: 3.8, width: 9.7, height: 2.5), xRadius: 1.25, yRadius: 1.25).fill()
        green.setFill()
        NSBezierPath(roundedRect: NSRect(x: 4.5, y: 3.8, width: 7.4, height: 2.5), xRadius: 1.25, yRadius: 1.25).fill()
    }

    /// Tiny token-usage sparkline for the status bar, drawn in the same style as the menu chart.
    private func usageGraphImage(_ points: [Double], chartStyle: UsageChartStyle) -> NSImage {
        let width: CGFloat = 26
        let height: CGFloat = 12
        // Bars need room between them to read at all; the line keeps full resolution for its curve.
        let sampleCount = chartStyle == .bars ? 9 : 26
        let sampled: [Double]
        if points.count <= sampleCount {
            sampled = points
        } else {
            sampled = (0..<sampleCount).map { points[($0 * (points.count - 1)) / (sampleCount - 1)] }
        }
        let peak = max(sampled.max() ?? 0, 1)
        let image = menuBarImage(width: width, height: height) {
            switch chartStyle {
            case .bars:
                let gap: CGFloat = 1
                let barWidth = max(1, (width - gap * CGFloat(sampled.count - 1)) / CGFloat(sampled.count))
                for (index, value) in sampled.enumerated() {
                    let x = CGFloat(index) * (barWidth + gap)
                    if value <= 0 {
                        // A visible baseline keeps the empty stretches readable.
                        menuBarInk().withAlphaComponent(0.35).setFill()
                        NSBezierPath(roundedRect: NSRect(x: x, y: 0, width: barWidth, height: 2), xRadius: 1, yRadius: 1).fill()
                        continue
                    }
                    let barHeight = max(2, (height - 1) * CGFloat(value / peak))
                    menuBarInk().setFill()
                    NSBezierPath(roundedRect: NSRect(x: x, y: 0, width: barWidth, height: barHeight),
                                 xRadius: min(1, barWidth / 2), yRadius: min(1, barWidth / 2)).fill()
                }
            case .line, .area:
                let path = NSBezierPath()
                for (index, value) in sampled.enumerated() {
                    let x = CGFloat(index) / CGFloat(max(sampled.count - 1, 1)) * (width - 1)
                    let y = CGFloat(value / peak) * (height - 2) + 1
                    if index == 0 {
                        path.move(to: NSPoint(x: x, y: y))
                    } else {
                        path.line(to: NSPoint(x: x, y: y))
                    }
                }
                if chartStyle == .area, let area = path.copy() as? NSBezierPath {
                    area.line(to: NSPoint(x: width - 1, y: 0))
                    area.line(to: NSPoint(x: 0, y: 0))
                    area.close()
                    menuBarInk().withAlphaComponent(0.18).setFill()
                    area.fill()
                }
                path.lineWidth = 1
                path.lineJoinStyle = .round
                menuBarInk().setStroke()
                path.stroke()
            }
        }
        image.accessibilityDescription = "Usage"
        return image
    }

    /// Combines the meter and graph into one status-bar image, or nil when neither is shown.
    private func statusBarImage(meterValues: [Double?], totals: [QuotaTotal], countdown: FiveHourCountdown?, meterStyle: MeterStyle, graphPoints: [Double]?, chartStyle: UsageChartStyle, colorMode: StatusBarColorMode, overflowCount: Int = 0, labels: [String?]? = nil, windows: [[Double?]]? = nil) -> NSImage? {
        var images: [NSImage] = []
        if !meterValues.isEmpty {
            images.append(quotaMeterImage(meterValues, totals: totals, countdown: countdown, meterStyle: meterStyle, colorMode: colorMode, overflowCount: overflowCount, labels: labels, windows: windows))
        }
        if let graphPoints, graphPoints.count >= 2 {
            images.append(usageGraphImage(graphPoints, chartStyle: chartStyle))
        }
        guard !images.isEmpty else { return nil }
        // The sparkline is drawn edge to edge, so it needs air on both sides: a wider gap after the
        // meter and a little room before the item's edge.
        let gap: CGFloat = images.count > 1 ? 8 : 0
        let trailing: CGFloat = graphPoints == nil ? 0 : 4
        let height = images.map(\.size.height).max() ?? 0
        let width = images.reduce(0) { $0 + $1.size.width } + gap * CGFloat(images.count - 1) + trailing
        let composite = menuBarImage(width: width, height: height) {
            var x: CGFloat = 0
            for image in images {
                let y = (height - image.size.height) / 2
                image.draw(in: NSRect(x: x, y: y, width: image.size.width, height: image.size.height))
                x += image.size.width + gap
            }
        }
        composite.isTemplate = images.allSatisfy(\.isTemplate)
        return composite
    }

    private func menuBarColor(_ tone: QuotaTone) -> NSColor {
        switch tone {
        case .green:
            return .systemGreen
        case .amber:
            return .systemOrange
        case .red:
            return .systemRed
        }
    }

    private func rebuildMenu(updateVisiblePanel: Bool = false) {
        syncAccounts()
        let previousMenu = statusItem.menu
        let menu = NSMenu()
        menu.delegate = self
        // Status-item menus follow the menu bar, not NSApp.appearance, so pin the chosen theme here.
        menu.appearance = NSApp.appearance

        if let overview {
            if !overview.accounts.isEmpty {
                let accountsPanel = AccountsPanelView(
                    accounts: overview.accounts.map { $0.forDisplay(mainAccount) },
                    isRefreshing: isRefreshing,
                    lastRefreshedAt: lastRefreshedAt,
                    refreshTarget: self,
                    refreshAction: #selector(refreshNow),
                    canWrite: authSession?.role == "admin",
                    accountMutations: accountMutations,
                    accountActionTarget: self,
                    statusAction: #selector(toggleAccountStatus(_:)),
                    resetAction: #selector(resetCreditTapped(_:)),
                    sort: settings.accountSort,
                    filter: settings.accountFilter,
                    sortAction: #selector(cycleAccountSort),
                    filterAction: #selector(toggleAccountFilter),
                    offlineSince: offlineSince,
                    liveResetCredits: liveResetCredits,
                    contextMenuProvider: { [weak self] accountId in
                        self?.showAccountMenu(accountId)
                        return nil
                    }
                )
                var panels: [NSView] = [accountsPanel]
                if let date = scheduledReset, date > Date() {
                    let panel = RoundedPanelView(width: VisualStyle.menuWidth, height: 36)
                    let formatter = DateFormatter()
                    formatter.setLocalizedDateFormatFromTemplate("MMMdjmmz")
                    let header = sectionHeader("Scheduled reset", meta: formatter.string(from: date))
                    header.toolTip = "codex-resets.com"
                    panel.addSubview(header)
                    NSLayoutConstraint.activate([
                        header.leadingAnchor.constraint(equalTo: panel.leadingAnchor, constant: 12),
                        header.trailingAnchor.constraint(equalTo: panel.trailingAnchor, constant: -12),
                        header.centerYAnchor.constraint(equalTo: panel.centerYAnchor)
                    ])
                    panels.append(panel)
                }
                if !MenuProfile.preview && settings.showUsageSummary {
                    panels.append(UsageSummaryView(overview: overview, period: settings.usagePeriod, chartStyle: settings.usageChartStyle))
                }
                menu.addItem(viewItem(StackedPanelView(panels: panels)))
            } else {
                menu.addItem(viewItem(StatusMessageView(
                    title: appDisplayName,
                    message: MenuProfile.preview ? "No local accounts found." : "Add a ChatGPT account in Settings.",
                    detail: "Server: \(settings.baseURLString)"
                )))
            }
        } else if let latestError {
            menu.addItem(viewItem(StatusMessageView(
                title: latestError.hasPrefix("Unlock accounts in Settings") ? "Login required" : "Codex LB Connection Error",
                message: latestError,
                detail: "Server: \(settings.baseURLString)"
            )))
        } else {
            menu.addItem(viewItem(StatusMessageView(
                title: appDisplayName,
                message: isRefreshing ? "Refreshing usage data..." : "Starting local engine…",
                detail: "Server: \(settings.baseURLString)"
            )))
        }

        menu.addItem(.separator())
        // macOS adds a gear to "Settings..." on its own; give every row an icon so titles share one column.
        func withIcon(_ item: NSMenuItem, _ symbol: String) -> NSMenuItem {
            item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
            return item
        }
        if engine.running && authSession?.authenticated == true && authSession?.passwordRequired == true {
            menu.addItem(withIcon(actionItem("Lock Accounts", #selector(signOut)), "lock"))
        }
        let settingsItem = actionItem("Settings...", #selector(openSettings))
        settingsItem.keyEquivalent = ","
        menu.addItem(withIcon(settingsItem, "gearshape"))
        menu.addItem(.separator())
        let quitItem = actionItem("Quit", #selector(quit))
        quitItem.keyEquivalent = "q"
        menu.addItem(withIcon(quitItem, "power"))
        menu.addItem(versionFooterItem())
        if updateVisiblePanel,
           let visibleItem = previousMenu?.items.first,
           let container = visibleItem.view as? MenuContentContainerView,
           let updatedView = menu.items.first?.view as? MenuContentContainerView,
           let updatedContent = updatedView.subviews.first {
            container.replaceContent(with: updatedContent)
            if let footer = previousMenu?.items.first(where: { $0.identifier == serverVersionMenuItemIdentifier }) {
                footer.view = VersionFooterView(text: versionFooterText())
            }
            previousMenu?.update()
        } else {
            statusItem.menu = menu
        }
    }

    private func viewItem(_ view: NSView) -> NSMenuItem {
        let item = NSMenuItem()
        item.view = MenuContentContainerView(content: view)
        return item
    }

    @objc private func refreshNow() {
        let menuWasOpen = isMenuOpen
        Task {
            await refresh(menuWasOpen: menuWasOpen)
        }
    }

    @objc private func toggleAccountStatus(_ sender: BadgeView) {
        guard authSession?.role == "admin",
              let accountId = sender.accountId,
              let status = sender.currentValue else {
            return
        }
        if reauthFlows[accountId] != nil || accountNeedsReauthentication(status) {
            afterMenuCloses { [weak self] in
                self?.presentRecoveryOptions(accountId: accountId)
            }
            return
        }
        switch status {
        case "active":
            performAccountMutation(accountId: accountId, mutation: .pause)
        case "paused":
            performAccountMutation(accountId: accountId, mutation: .reactivate)
        default:
            return
        }
    }

    private func performAccountMutation(accountId: String, mutation: AccountMutation) {
        guard authSession?.role == "admin", accountMutations[accountId] == nil else {
            return
        }
        accountMutations[accountId] = mutation
        let menuWasOpen = isMenuOpen
        rebuildMenu(updateVisiblePanel: menuWasOpen)

        Task {
            do {
                switch mutation {
                case .pause:
                    try await client.pauseAccount(accountId)
                case .reactivate:
                    try await client.reactivateAccount(accountId)
                case .alias(let alias):
                    try await client.setAlias(accountId: accountId, alias: alias)
                case .limitWarmup(let enabled):
                    try await client.setLimitWarmup(accountId: accountId, enabled: enabled)
                case .resetCredit, .reauth:
                    // Handled by their dedicated flows (confirmation / OAuth polling).
                    break
                }
                await refreshWhenIdle(menuWasOpen: menuWasOpen)
            } catch {
                accountMutations.removeValue(forKey: accountId)
                rebuildMenu(updateVisiblePanel: isMenuOpen)
                showError(error.localizedDescription)
                return
            }
            accountMutations.removeValue(forKey: accountId)
            rebuildMenu(updateVisiblePanel: isMenuOpen)
        }
    }

    private func refreshWhenIdle(menuWasOpen: Bool) async {
        while isRefreshing {
            try? await Task.sleep(nanoseconds: 50_000_000)
        }
        await refresh(menuWasOpen: menuWasOpen)
    }

    // MARK: - Reset credits

    /// The overview's reset-credit count comes from a replica-local in-memory snapshot: a replica that
    /// has not refreshed (or whose fetch failed) reports zero for every account while the credits
    /// exist, which is what the dashboard avoids by reading a live endpoint. For accounts the overview
    /// reports as empty, ask that endpoint — at most once every five minutes per account.
    private func probeLiveResetCredits(accounts: [AccountSummary]) async {
        guard !isProbingResetCredits, authSession?.authenticated == true, offlineSince == nil else {
            return
        }
        let now = Date()
        let due = accounts.filter { account in
            guard (account.availableResetCredits ?? 0) == 0 else {
                return false
            }
            guard !accountsWithoutConsumableCredits.contains(account.accountId) else {
                return false
            }
            guard canRedeemResetCredit(status: account.status, availableCount: 1) else {
                return false
            }
            return now.timeIntervalSince(resetCreditProbeDates[account.accountId] ?? .distantPast) >= 300
        }
        guard !due.isEmpty else {
            return
        }
        isProbingResetCredits = true
        defer { isProbingResetCredits = false }
        var changed = false
        for account in due {
            guard let count = try? await client.getUsageResetCredits(account.accountId) else {
                continue
            }
            resetCreditProbeDates[account.accountId] = now
            if liveResetCredits[account.accountId] != count {
                liveResetCredits[account.accountId] = count
                changed = true
            }
        }
        if changed, overview != nil {
            rebuildMenu(updateVisiblePanel: isMenuOpen)
        }
    }

    @objc private func resetCreditTapped(_ sender: ResetCreditButton) {
        let accountId = sender.accountId
        guard authSession?.role == "admin", accountMutations[accountId] == nil else {
            return
        }
        afterMenuCloses { [weak self] in
            self?.confirmAndRedeemResetCredit(accountId: accountId)
        }
    }

    private func confirmAndRedeemResetCredit(accountId: String) {
        guard let account = account(withId: accountId) else {
            return
        }
        Task {
            // Fresh snapshot: the confirmation must show the credit that will actually be consumed.
            let snapshot: ResetCreditsSnapshot?
            do {
                snapshot = try await client.getResetCredits(accountId)
            } catch {
                showError("Could not load reset credits: \(error.localizedDescription)")
                return
            }
            if snapshot == nil, let liveCount = liveResetCredits[accountId], liveCount > 0 {
                // The replica serving this client has no cached snapshot while the live endpoint says
                // credits exist (codex-lb#2693). The expiry detail is unavailable, so confirm without
                // it — the server resolves the soonest credit when it consumes one.
                let message = resetCreditConfirmationText(
                    accountName: accountTitle(account),
                    availableCount: liveCount,
                    soonestExpiresAt: nil,
                    otherExpiries: [],
                    formatDate: { DateFormatters.dateTime.string(from: $0) }
                )
                guard confirmDestructive(
                    title: "Use a reset credit?",
                    message: message,
                    confirmTitle: "Use Reset Credit"
                ) else {
                    return
                }
                await redeemResetCredit(account: account, redeemRequestId: UUID().uuidString)
                return
            }
            guard let snapshot, snapshot.availableCount > 0 else {
                showError(snapshot == nil
                    ? "Reset credit details are not loaded on the server yet. Try again after the next refresh."
                    : "No reset credits are available for \(accountTitle(account)).")
                await refreshWhenIdle(menuWasOpen: isMenuOpen)
                return
            }
            let expiries = snapshot.credits
                .filter { $0.status == "available" }
                .map { $0.expiresAt ?? .distantFuture }
                .sorted()
            let soonest = expiries.first.flatMap { $0 == .distantFuture ? nil : $0 }
            let others = expiries.dropFirst().filter { $0 != .distantFuture }
            let message = resetCreditConfirmationText(
                accountName: accountTitle(account),
                availableCount: snapshot.availableCount,
                soonestExpiresAt: soonest,
                otherExpiries: Array(others),
                formatDate: { DateFormatters.dateTime.string(from: $0) }
            )
            guard confirmDestructive(
                title: "Use a reset credit?",
                message: message,
                confirmTitle: "Use Reset Credit"
            ) else {
                return
            }
            await redeemResetCredit(account: account, redeemRequestId: UUID().uuidString)
        }
    }

    private func redeemResetCredit(account: AccountSummary, redeemRequestId: String) async {
        let accountId = account.accountId
        guard accountMutations[accountId] == nil else {
            return
        }
        accountMutations[accountId] = .resetCredit
        rebuildMenu(updateVisiblePanel: isMenuOpen)
        do {
            let result = try await client.consumeResetCredit(accountId, redeemRequestId: redeemRequestId)
            accountMutations.removeValue(forKey: accountId)
            await refreshWhenIdle(menuWasOpen: isMenuOpen)
            showInfo(title: "Reset credit used", message: "\(accountTitle(account)): \(resetCreditResultText(windowsReset: result.windowsReset))")
        } catch {
            accountMutations.removeValue(forKey: accountId)
            rebuildMenu(updateVisiblePanel: isMenuOpen)
            if case ClientError.server(let statusCode, _) = error, statusCode == 409 {
                // The server refuses because the replica that answered has no redeemable snapshot for
                // the account (codex-lb#2693) — the count the app probed comes from the usage payload,
                // which can disagree. Drop it, remember not to show it again until the server's own
                // summary reports credits, and explain instead of offering a retry that cannot help.
                liveResetCredits.removeValue(forKey: accountId)
                resetCreditProbeDates.removeValue(forKey: accountId)
                accountsWithoutConsumableCredits.insert(accountId)
                showInfo(
                    title: "No usable reset credit",
                    message: "The server has no reset credit it can redeem for \(accountTitle(account)) right now, so nothing was used. Its usage counter can disagree with the credits the server can actually consume."
                )
                await refreshWhenIdle(menuWasOpen: isMenuOpen)
                return
            }
            // Retrying with the same redeemRequestId is idempotent on the server, so a lost
            // response cannot burn a second credit.
            if confirmRetry(title: "Reset credit failed", message: error.localizedDescription) {
                await redeemResetCredit(account: account, redeemRequestId: redeemRequestId)
            } else {
                await refreshWhenIdle(menuWasOpen: isMenuOpen)
            }
        }
    }

    // MARK: - Re-authentication

    private func presentRecoveryOptions(accountId: String) {
        showSettings()
        settingsWindow?.showAccounts()
        signIn(accountId, action: .automatic)
    }

    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        settingsWindow?.signInAnchor ?? ASPresentationAnchor()
    }

    private func signIn(_ id: String?, action: SignInAction) {
        let accountId = id ?? newAccount
        if let flow = reauthFlows[accountId] {
            switch action {
            case .browser: openBrowser(flow)
            case .manual:
                if let url = promptText(title: "Paste callback URL", message: "Paste the complete localhost URL from the failed redirect.", defaultValue: "", secure: true),
                   !url.isEmpty, reauthFlows[accountId] === flow {
                    submitManualCallback(url, flow: flow)
                }
            case .copyCode:
                if let code = flow.userCode {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(code, forType: .string)
                }
            case .cancel: cancelReauth(flow)
            default: break
            }
            return
        }
        guard engine.running, authSession?.authenticated == true, authSession?.role == "admin",
              startingSignIn == nil, reauthFlows.isEmpty, accountMutations[accountId] == nil else { return }
        let account = account(withId: accountId)
        guard id == nil || account != nil else { return }
        if action == .reactivate, account?.status == "deactivated" {
            performAccountMutation(accountId: accountId, mutation: .reactivate)
            return
        }
        guard [.automatic, .browser, .device].contains(action) else { return }
        let method = action == .device ? "device" : "browser"
        let attempt = UUID()
        startingSignIn = attempt
        accountMutations[accountId] = .reauth
        rebuildMenu(updateVisiblePanel: isMenuOpen)

        Task { [self] in
            let response: OAuthStartResponse
            do {
                response = try await client.startOAuth(method: method, accountId: account?.accountId)
                guard startingSignIn == attempt else { return }
                startingSignIn = nil
            } catch {
                guard startingSignIn == attempt else { return }
                startingSignIn = nil
                accountMutations.removeValue(forKey: accountId)
                rebuildMenu(updateVisiblePanel: isMenuOpen)
                showError("Could not start sign-in: \(error.localizedDescription)")
                return
            }
            let flow = ReauthFlow(accountId: accountId, accountName: account.map(accountTitle) ?? "your ChatGPT account", response: response)
            // The server falls back to device flow if it cannot bind the browser callback port.
            if flow.method == "browser", flow.authorizationURL?.scheme != "https" {
                accountMutations.removeValue(forKey: accountId)
                rebuildMenu(updateVisiblePanel: isMenuOpen)
                showError("The server did not return a sign-in URL.")
                return
            }
            reauthFlows[accountId] = flow
            syncAccounts()
            flow.pollTask = Task { [weak self] in
                await self?.pollReauth(flow)
            }
            if flow.method == "device" {
                if let code = flow.userCode {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(code, forType: .string)
                }
                if flow.deviceAuthId != nil, flow.userCode != nil {
                    _ = try? await client.completeOAuth(flowId: flow.flowId, deviceAuthId: flow.deviceAuthId, userCode: flow.userCode)
                }
                guard reauthFlows[accountId] === flow else { return }
                openBrowser(flow)
            } else if action == .automatic, let url = flow.authorizationURL,
                      settingsWindow?.signInAnchor.isVisible == true {
                presentSystemSignIn(flow, url: url)
            } else {
                openBrowser(flow)
            }
        }
    }

    private func openBrowser(_ flow: ReauthFlow) {
        flow.closeSession()
        let url = flow.method == "device" ? flow.verificationURL : flow.authorizationURL
        guard let url, url.scheme == "https", NSWorkspace.shared.open(url) else {
            cancelReauth(flow)
            showError("Could not open the sign-in page. Try another method in Sign-in options.")
            return
        }
    }

    private func presentSystemSignIn(_ flow: ReauthFlow, url: URL) {
        // The engine owns the HTTP loopback callback. Never intercept a generic http scheme.
        // Its status endpoint confirms the account before we dismiss the session.
        let session = ASWebAuthenticationSession(url: url, callbackURLScheme: nil) { [weak self, weak flow] _, error in
            Task { @MainActor in
                guard let self, let flow, self.reauthFlows[flow.accountId] === flow,
                      flow.webSession != nil else { return }
                flow.webSession = nil
                if (error as? ASWebAuthenticationSessionError)?.code == .canceledLogin {
                    // The user can also close the sheet just after completing the redirect.
                    let status = try? await self.client.oauthStatus(flowId: flow.flowId)
                    guard self.reauthFlows[flow.accountId] === flow else { return }
                    if status?.status == "success" {
                        await self.finishReauth(flow, errorMessage: nil)
                    } else {
                        self.cancelReauth(flow)
                    }
                } else if error != nil {
                    self.openBrowser(flow)
                }
            }
        }
        session.presentationContextProvider = self
        session.prefersEphemeralWebBrowserSession = flow.accountId == newAccount
        flow.webSession = session
        if !session.canStart || !session.start() { openBrowser(flow) }
    }

    private func submitManualCallback(_ callbackURL: String, flow: ReauthFlow) {
        Task {
            do {
                let result = try await client.submitOAuthCallback(callbackURL, flowId: flow.flowId)
                if result.status == "success" {
                    await finishReauth(flow, errorMessage: nil)
                } else {
                    showError("Sign-in callback was rejected: \(result.errorMessage ?? "unknown error")")
                }
            } catch {
                showError("Could not submit the callback URL: \(error.localizedDescription)")
            }
        }
    }

    private func pollReauth(_ flow: ReauthFlow) async {
        var consecutiveFailures = 0
        while !Task.isCancelled, Date() < flow.expiresAt {
            try? await Task.sleep(nanoseconds: UInt64(flow.intervalSeconds) * 1_000_000_000)
            guard !Task.isCancelled, reauthFlows[flow.accountId] === flow else {
                return
            }
            do {
                let status = try await client.oauthStatus(flowId: flow.flowId)
                consecutiveFailures = 0
                switch oauthFlowOutcome(status.status) {
                case .pending:
                    continue
                case .success:
                    // Same as the dashboard: confirm completion for the specific flow.
                    _ = try? await client.completeOAuth(flowId: flow.flowId, deviceAuthId: flow.deviceAuthId, userCode: flow.userCode)
                    await finishReauth(flow, errorMessage: nil)
                    return
                case .error:
                    await finishReauth(flow, errorMessage: status.errorMessage ?? "Sign-in failed.")
                    return
                }
            } catch ClientError.unauthorized {
                await finishReauth(flow, errorMessage: "Local session expired. Log in again and retry.")
                return
            } catch {
                consecutiveFailures += 1
                if consecutiveFailures >= 5 {
                    await finishReauth(flow, errorMessage: "Lost contact with the server: \(error.localizedDescription)")
                    return
                }
            }
        }
        if !Task.isCancelled {
            await finishReauth(flow, errorMessage: "Sign-in timed out. Start again from Settings.")
        }
    }

    private func finishReauth(_ flow: ReauthFlow, errorMessage: String?) async {
        // Both the poller and a manual callback can finish a flow; only the first one wins.
        guard reauthFlows[flow.accountId] === flow else {
            return
        }
        reauthFlows.removeValue(forKey: flow.accountId)
        accountMutations.removeValue(forKey: flow.accountId)
        flow.closeSession()
        flow.pollTask = nil
        syncAccounts()
        if errorMessage == nil { settingsWindow?.signedIn() }
        await refreshWhenIdle(menuWasOpen: isMenuOpen)
        if let errorMessage { showError("Sign-in failed: \(errorMessage)") }
    }

    private func cancelReauth(_ flow: ReauthFlow) {
        guard reauthFlows[flow.accountId] === flow else {
            return
        }
        // No server-side cancel endpoint exists; the pending flow expires by TTL.
        flow.closeSession()
        flow.pollTask?.cancel()
        reauthFlows.removeValue(forKey: flow.accountId)
        accountMutations.removeValue(forKey: flow.accountId)
        rebuildMenu(updateVisiblePanel: isMenuOpen)
    }

    private func cancelAllReauthFlows() {
        startingSignIn = nil
        accountMutations = accountMutations.filter { if case .reauth = $0.value { return false }; return true }
        for flow in Array(reauthFlows.values) {
            cancelReauth(flow)
        }
    }

    // MARK: - Helpers

    private func account(withId accountId: String) -> AccountSummary? {
        overview?.accounts.first { $0.accountId == accountId }
    }

    /// Runs `work` after the status menu has finished tracking, so modal alerts don't fight the open menu.
    private func afterMenuCloses(_ work: @escaping @MainActor () -> Void) {
        statusItem.menu?.cancelTracking()
        RunLoop.main.perform(inModes: [.default]) {
            Task { @MainActor in
                work()
            }
        }
    }

    @objc private func toggleLaunchAtLogin() {
        let service = SMAppService.mainApp
        do {
            switch service.status {
            case .enabled:
                try service.unregister()
            case .requiresApproval:
                SMAppService.openSystemSettingsLoginItems()
            case .notRegistered, .notFound:
                try service.register()
            @unknown default:
                try service.register()
            }
            settingsWindow?.reload()
        } catch {
            settingsWindow?.reload()
            showError("Could not update Launch at Login: \(error.localizedDescription)")
        }
    }

    @objc private func loginAdmin() {
        guard let password = promptText(
            title: "Admin login",
            message: "Enter the existing codex-lb admin password.",
            defaultValue: "",
            secure: true
        ) else {
            return
        }
        Task {
            do {
                let baseURL = settings.baseURLString
                let session = try await client.loginPassword(password)
                if session.totpRequiredOnLogin {
                    guard let code = promptText(
                        title: "TOTP required",
                        message: "Enter the local TOTP code.",
                        defaultValue: "",
                        secure: false
                    ) else {
                        return
                    }
                    _ = try await client.verifyTotp(code)
                }
                let status = DashboardPasswordStore.save(password, role: .admin, for: baseURL)
                settings.setLoginRole(.admin, for: baseURL)
                await refreshWhenIdle(menuWasOpen: isMenuOpen)
                settingsWindow?.reload()
                if status != errSecSuccess {
                    showError("Admin login succeeded, but the password could not be saved in Keychain (error \(status)).")
                }
            } catch {
                showError(error.localizedDescription)
            }
        }
    }

    /// Ends the dashboard session. Saved Keychain passwords stay (use Forget Saved Login), but automatic
    /// sign-in is suppressed until the next manual login so the app doesn't sign straight back in.
    @objc private func signOut() {
        Task {
            do {
                try await client.logout()
            } catch {
                showError("Could not sign out: \(error.localizedDescription)")
                return
            }
            cancelAllReauthFlows()
            autoLoginAttemptedForURL = settings.baseURLString
            authSession = nil
            await refreshWhenIdle(menuWasOpen: isMenuOpen)
        }
    }

    @objc private func forgetSavedLogin() {
        let baseURL = settings.baseURLString
        guard confirmDestructive(title: "Forget the shared admin login?",
            message: "This removes the saved local password from Keychain for both menu apps. Connected ChatGPT accounts stay signed in.",
            confirmTitle: "Forget Login") else { return }
        let statuses = [DashboardPasswordStore.delete(.admin, for: baseURL), DashboardPasswordStore.delete(.guest, for: baseURL)]
        settingsWindow?.reload()
        if let failure = statuses.first(where: { $0 != errSecSuccess }) {
            showError("Could not remove the saved login from Keychain (error \(failure)).")
        } else {
            showInfo(title: "Saved login removed", message: "Passwords for \(baseURL) were removed from Keychain. The current session stays signed in until it expires.")
        }
    }

    // MARK: - Account list

    @objc private func cycleAccountSort() {
        settings.accountSort = settings.accountSort.next
        rebuildMenu(updateVisiblePanel: isMenuOpen)
    }

    @objc private func toggleAccountFilter() {
        settings.accountFilter = settings.accountFilter == .all ? .attention : .all
        rebuildMenu(updateVisiblePanel: isMenuOpen)
    }

    private func accountContextMenu(_ accountId: String) -> NSMenu? {
        guard let account = account(withId: accountId) else {
            return nil
        }
        let menu = NSMenu()
        let header = NSMenuItem(title: accountTitle(account), action: nil, keyEquivalent: "")
        header.isEnabled = false
        menu.addItem(header)
        func item(_ title: String, _ selector: Selector, symbol: String, enabled: Bool = true) -> NSMenuItem {
            let menuItem = NSMenuItem(title: title, action: enabled ? selector : nil, keyEquivalent: "")
            menuItem.target = self
            menuItem.representedObject = accountId
            menuItem.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
            menuItem.isEnabled = enabled
            return menuItem
        }
        menu.addItem(item("Copy Email", #selector(copyAccountEmail(_:)), symbol: "envelope", enabled: !account.email.isEmpty))
        menu.addItem(item("Copy Account ID", #selector(copyAccountID(_:)), symbol: "number"))
        let canWrite = authSession?.role == "admin" && offlineSince == nil && accountMutations[accountId] == nil
        menu.addItem(.separator())
        menu.addItem(item("Rename...", #selector(renameAccount(_:)), symbol: "pencil", enabled: canWrite))
        let warmup = item("Limit Warm-up", #selector(toggleAccountWarmup(_:)), symbol: "flame", enabled: canWrite)
        warmup.state = account.limitWarmupEnabled == true ? .on : .off
        menu.addItem(warmup)
        let credits = account.availableResetCredits ?? 0
        if credits > 0 {
            menu.addItem(item("Use Reset Credit...", #selector(useResetCreditFromMenu(_:)), symbol: "arrow.counterclockwise",
                              enabled: canWrite && canRedeemResetCredit(status: account.status, availableCount: credits)))
        }
        if accountNeedsReauthentication(account.status) {
            menu.addItem(item("Re-authenticate...", #selector(reauthFromMenu(_:)), symbol: "person.badge.key", enabled: canWrite))
        }
        if authSession?.role != "admin" {
            menu.addItem(.separator())
            let hint = NSMenuItem(title: MenuProfile.preview ? "Read-only preview" : "Admin login required to change accounts", action: nil, keyEquivalent: "")
            hint.isEnabled = false
            menu.addItem(hint)
        }
        return menu
    }

    private func showAccountMenu(_ accountId: String) {
        afterMenuCloses { [weak self] in
            guard let self, let menu = self.accountContextMenu(accountId), let button = self.statusItem.button else {
                return
            }
            menu.popUp(positioning: nil, at: NSPoint(x: 0, y: button.bounds.height + 4), in: button)
        }
    }

    /// Maps a click inside the status button to an accounts-meter cell, or nil when the click
    /// isn't on one of the account bars (graph, other meter styles, gaps, the `+N` marker).
    private func statusBarAccountIndex(at point: NSPoint, in button: NSButton) -> Int? {
        let style = settings.meterStyle
        guard settings.statusBarComponents.usage,
              style == .accounts || style == .accountsLabeled,
              !statusBarAccountIDs.isEmpty,
              let cell = button.cell else {
            return nil
        }
        let imageRect = cell.imageRect(forBounds: button.bounds)
        guard imageRect.contains(point) else {
            return nil
        }
        let x = point.x - imageRect.minX
        guard x < statusBarMeterWidth else {
            return nil
        }
        var cursor: CGFloat = 0
        for (index, width) in statusBarCellWidths.enumerated() {
            if x >= cursor, x < cursor + width {
                return index
            }
            cursor += width + AccountMeterMetrics.gap
        }
        return nil
    }

    @objc private func copyAccountEmail(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String, let account = account(withId: id) else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(account.email, forType: .string)
    }

    @objc private func copyAccountID(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(id, forType: .string)
    }

    @objc private func renameAccount(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String, let account = account(withId: id) else { return }
        afterMenuCloses { [weak self] in
            guard let self, let value = self.promptText(
                title: "Rename \(accountTitle(account))",
                message: "Set a display alias for \(account.email). Leave empty to use the account name.",
                defaultValue: account.alias ?? "",
                secure: false
            ) else {
                return
            }
            let alias = value.isEmpty ? nil : String(value.prefix(255))
            self.performAccountMutation(accountId: id, mutation: .alias(alias))
        }
    }

    @objc private func toggleAccountWarmup(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String, let account = account(withId: id) else { return }
        performAccountMutation(accountId: id, mutation: .limitWarmup(!(account.limitWarmupEnabled ?? false)))
    }

    @objc private func useResetCreditFromMenu(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String else { return }
        afterMenuCloses { [weak self] in
            self?.confirmAndRedeemResetCredit(accountId: id)
        }
    }

    @objc private func reauthFromMenu(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String else { return }
        afterMenuCloses { [weak self] in
            self?.presentRecoveryOptions(accountId: id)
        }
    }

    // MARK: - Global shortcut

    private func updateGlobalHotKey() {
        if !MenuProfile.preview && settings.globalHotKeyEnabled {
            if hotKey == nil {
                hotKey = GlobalHotKey { [weak self] in
                    NSApp.activate(ignoringOtherApps: true)
                    self?.statusItem.button?.performClick(nil)
                }
                if hotKey == nil {
                    showError("\(GlobalHotKey.displayString) is already used by another app.")
                }
            }
        } else {
            hotKey = nil
        }
    }

    // MARK: - Settings

    @objc private func openSettings() {
        afterMenuCloses { [weak self] in self?.showSettings() }
    }

    private func showSettings() {
        if settingsWindow == nil {
            settingsWindow = SettingsWindowController(settings: settings) { [weak self] change in
                self?.handleSettingsChange(change)
            }
        }
        syncAccounts()
        settingsWindow?.show(appVersion: MenuProfile.version)
        refreshActivity()
    }

    private func syncAccounts() {
        settingsWindow?.updateAccounts(overview?.accounts ?? [], running: engine.running,
            ready: overview != nil && (MenuProfile.preview || (authSession?.authenticated == true && authSession?.role == "admin")),
            error: latestError, flow: reauthFlows.values.first, starting: startingSignIn != nil,
            main: mainAccount, saving: savingMain)
    }

    private func handleSettingsChange(_ change: SettingsChange) {
        switch change {
        case .selectMain(let id, let reserve, let margin):
            guard !savingMain, engine.running, account(withId: id) != nil,
                  MenuProfile.preview || (authSession?.authenticated == true && authSession?.role == "admin"),
                  mainAccount != nil else {
                syncAccounts()
                return
            }
            savingMain = true
            settingsWindow?.setMainBusy()
            let generation = refreshGeneration
            Task {
                defer {
                    savingMain = false
                    syncAccounts()
                }
                do {
                    let updated = try await client.changeMainAccount(id, reserve: reserve, buffer: margin)
                    guard generation == refreshGeneration else { return }
                    self.mainAccount = updated
                    self.updateStatusTitle()
                    self.rebuildMenu(updateVisiblePanel: true)
                } catch {
                    self.mainAccount = nil
                    await refreshWhenIdle(menuWasOpen: false)
                    showError("Could not confirm the main account. " + error.localizedDescription)
                }
            }
        case .signIn(let id, let action): signIn(id, action: action)
        case .unlock: loginAdmin()
        case .retryEngine:
            latestError = nil
            engine.start()
            rebuildMenu()
        case .launchAtLogin:
            toggleLaunchAtLogin()
        case .notifications(let enabled):
            setNotifications(enabled)
        case .display:
            updateStatusTitle()
            rebuildMenu(updateVisiblePanel: true)
        case .menuContent(let periodChanged):
            if periodChanged {
                Task { await refreshWhenIdle(menuWasOpen: false) }
            } else {
                rebuildMenu()
            }
        case .chartStyle:
            // The style drives both the status-bar sparkline and the menu chart.
            updateStatusTitle()
            rebuildMenu()
        case .appearance:
            applyAppearance()
        case .hotKey:
            updateGlobalHotKey()
        case .forgetSavedLogin:
            forgetSavedLogin()
        }
    }

    private func applyAppearance() {
        switch settings.theme {
        case .system:
            NSApp.appearance = nil
        case .light:
            NSApp.appearance = NSAppearance(named: .aqua)
        case .dark:
            NSApp.appearance = NSAppearance(named: .darkAqua)
        }
        VisualStyle.intensity = CGFloat(surfaceIntensity(brightness: settings.brightness))
        rebuildMenu(updateVisiblePanel: isMenuOpen)
    }

    /// Accessory apps have no visible main menu, but its key equivalents still route Cmd-C/V/X/A/Z
    /// to text fields (passwords, OAuth callback URL).
    private func installEditMenu() {
        let main = NSMenu()
        let editItem = NSMenuItem()
        let edit = NSMenu(title: "Edit")
        edit.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        edit.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "Z")
        edit.addItem(.separator())
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        edit.addItem(.separator())
        edit.addItem(withTitle: "Close Window", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        editItem.submenu = edit
        main.addItem(editItem)
        NSApp.mainMenu = main
    }

    @objc private func quit() {
        if engine.running && !MenuProfile.preview {
            guard confirmDestructive(
                title: "Quit and stop the local proxy?",
                message: "Codex uses this app on port 2455. Quitting may interrupt active chats and prevents new requests until the proxy starts again.",
                confirmTitle: "Quit and Stop Proxy"
            ) else { return }
        }
        NSApp.terminate(nil)
    }

    private func promptText(title: String, message: String, defaultValue: String, secure: Bool) -> String? {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.alertStyle = .informational
        alert.addButton(withTitle: "OK")
        alert.addButton(withTitle: "Cancel")

        let field: NSTextField = secure
            ? NSSecureTextField(frame: NSRect(x: 0, y: 0, width: 360, height: 24))
            : NSTextField(frame: NSRect(x: 0, y: 0, width: 360, height: 24))
        field.stringValue = defaultValue
        alert.accessoryView = field
        // Lay out first so the accessory field (not a button) gets initial focus (PR #3).
        alert.layout()
        alert.window.initialFirstResponder = field

        let response = alert.runModal()
        guard response == .alertFirstButtonReturn else {
            return nil
        }
        return field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func showError(_ message: String) {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = "Codex LB Menu"
        alert.informativeText = message
        alert.alertStyle = .warning
        alert.addButton(withTitle: "OK")
        alert.runModal()
    }

    private func showInfo(title: String, message: String) {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.alertStyle = .informational
        alert.addButton(withTitle: "OK")
        alert.runModal()
    }

    /// Confirmation where Return/Escape both choose Cancel, so a stray keypress can't trigger the action.
    private func confirmDestructive(title: String, message: String, confirmTitle: String) -> Bool {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.alertStyle = .warning
        let confirm = alert.addButton(withTitle: confirmTitle)
        confirm.hasDestructiveAction = true
        confirm.keyEquivalent = ""
        let cancel = alert.addButton(withTitle: "Cancel")
        cancel.keyEquivalent = "\r"
        return alert.runModal() == .alertFirstButtonReturn
    }

    private func confirmRetry(title: String, message: String) -> Bool {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.alertStyle = .warning
        alert.addButton(withTitle: "Retry")
        alert.addButton(withTitle: "Close")
        return alert.runModal() == .alertFirstButtonReturn
    }

    private func actionItem(_ title: String, _ selector: Selector) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: selector, keyEquivalent: "")
        item.target = self
        return item
    }

    @objc private func toggleNotifications() {
        setNotifications(!settings.notificationsEnabled)
    }

    private func setNotifications(_ enable: Bool) {
        Task {
            let granted = await notifier.setEnabled(enable)
            settingsWindow?.reload()
            if enable && !granted {
                showError("Notifications are blocked. Allow \"Codex LB Menu\" in System Settings > Notifications.")
            }
        }
    }

    /// Small caption under Quit: "Status Bar v0.3.1 · codex-lb v1.24.0". Not selectable.
    private func versionFooterItem() -> NSMenuItem {
        let item = NSMenuItem()
        item.identifier = serverVersionMenuItemIdentifier
        item.view = VersionFooterView(text: versionFooterText())
        return item
    }

    private func versionFooterText() -> String {
        var parts = ["Codex LB Menu v\(MenuProfile.version)"]
        if let server = client.serverVersion?.trimmingCharacters(in: .whitespaces), !server.isEmpty {
            parts.append("codex-lb v\(server.hasPrefix("v") ? String(server.dropFirst()) : server)")
        }
        return parts.joined(separator: " · ")
    }

}

private func formatPercent(_ value: Double) -> String {
    "\(percentInt(value))%"
}

private func formatOptionalPercent(_ value: Double?) -> String {
    guard let value else {
        return "--"
    }
    return formatPercent(value)
}

private func relativeTime(_ date: Date) -> String {
    let seconds = Int(date.timeIntervalSinceNow)
    if seconds <= 0 {
        return "now"
    }
    let days = seconds / 86_400
    let hours = (seconds % 86_400) / 3_600
    let minutes = (seconds % 3_600) / 60
    if days > 0 {
        return "\(days)d \(hours)h"
    }
    if hours > 0 {
        return "\(hours)h \(minutes)m"
    }
    return "\(max(1, minutes))m"
}

@main
private enum CodexLBStatusBarMain {
    @MainActor
    static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.run()
    }
}
