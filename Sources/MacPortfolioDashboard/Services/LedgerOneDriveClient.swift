import CryptoKit
import Foundation
import Security

// The Android client and Mac share this public client registration and its OneDrive App Folder.
actor LedgerOneDriveClient {
    private static let clientID = "22e77069-0e76-493c-9540-9a3978caa050"
    static let callbackScheme = "com.langlicai.portfolio"
    private static let redirect = "\(callbackScheme)://auth"
    private static let login = "https://login.microsoftonline.com/consumers/oauth2/v2.0/"
    private static let scope = "Files.ReadWrite.AppFolder offline_access"
    private static let graph = "https://graph.microsoft.com/v1.0"
    private static let appRoot = "/me/drive/special/approot"
    private static let jsonLimit = 2 * 1_024 * 1_024

    struct Failure: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    struct Authorization {
        let url: URL
        let state: String
        let verifier: String

        func code(from url: URL) throws -> String {
            // Microsoft adds a slash to the query-mode callback when the registered URI has no path.
            guard let callback = URLComponents(url: url, resolvingAgainstBaseURL: false),
                  callback.scheme == LedgerOneDriveClient.callbackScheme, callback.percentEncodedHost == "auth",
                  ["", "/"].contains(callback.percentEncodedPath), callback.user == nil,
                  callback.password == nil, callback.port == nil, callback.fragment == nil else {
                throw Failure(message: "微软登录回调无效，请重新登录。")
            }
            let query = callback.queryItems ?? []
            let states = query.filter { $0.name == "state" }
            let codes = query.filter { $0.name == "code" }
            guard states.count == 1, states.first?.value == state else {
                throw Failure(message: "微软登录回调无效，请重新登录。")
            }
            guard !query.contains(where: { $0.name == "error" }),
                  codes.count == 1, let code = codes.first?.value, !code.isEmpty else {
                throw Failure(message: "微软登录未完成，请重试。")
            }
            return code
        }
    }

    struct Snapshot: Decodable, Identifiable, Sendable {
        let id: String
        let name: String
        let createdDateTime: String?
        let size: Int?
        private let file: FileFacet?

        fileprivate var isBackup: Bool { file != nil && name.hasPrefix("LangLiCai-") && OneDriveLedgerBackup.supported(name) }
        private struct FileFacet: Decodable {}

        var date: Date? {
            guard let createdDateTime else { return nil }
            let formatter = ISO8601DateFormatter()
            if let date = formatter.date(from: createdDateTime) { return date }
            formatter.formatOptions.insert(.withFractionalSeconds)
            return formatter.date(from: createdDateTime)
        }
    }

    private struct Page: Decodable {
        let value: [Snapshot]
        let next: String?
        enum CodingKeys: String, CodingKey {
            case value
            case next = "@odata.nextLink"
        }
    }

    private struct Tokens: Decodable {
        let access_token: String
        let refresh_token: String?
        let expires_in: Int
    }

    private struct DriveItem: Decodable { let id: String }
    private struct UploadSession: Decodable { let uploadUrl: String }
    private struct TokenError: Decodable { let error: String }

    private let session: URLSession
    private let refreshTokens: any OneDriveRefreshTokens
    private var token: String?
    private var expiration: ContinuousClock.Instant?

    init(configuration: URLSessionConfiguration = .ephemeral,
         refreshTokens: any OneDriveRefreshTokens = KeychainOneDriveRefreshTokens()) {
        configuration.httpShouldSetCookies = false
        configuration.urlCache = nil
        configuration.timeoutIntervalForRequest = 30
        configuration.timeoutIntervalForResource = 180
        self.refreshTokens = refreshTokens
        session = URLSession(configuration: configuration, delegate: NoRedirects(), delegateQueue: nil)
    }

    deinit { session.invalidateAndCancel() }

    nonisolated static func authorization() throws -> Authorization {
        func base64URL<D: DataProtocol>(_ data: D) -> String {
            Data(data).base64EncodedString()
                .replacingOccurrences(of: "+", with: "-")
                .replacingOccurrences(of: "/", with: "_")
                .replacingOccurrences(of: "=", with: "")
        }
        let state = base64URL(try OneDriveLedgerBackup.randomBytes(count: 32))
        let verifier = base64URL(try OneDriveLedgerBackup.randomBytes(count: 48))
        let challenge = base64URL(Data(SHA256.hash(data: Data(verifier.utf8))))
        var url = URLComponents(string: login + "authorize")!
        url.queryItems = [
            .init(name: "client_id", value: clientID),
            .init(name: "redirect_uri", value: redirect),
            .init(name: "response_type", value: "code"),
            .init(name: "response_mode", value: "query"),
            .init(name: "scope", value: scope),
            .init(name: "state", value: state),
            .init(name: "code_challenge", value: challenge),
            .init(name: "code_challenge_method", value: "S256"),
            .init(name: "prompt", value: "select_account")
        ]
        return Authorization(url: url.url!, state: state, verifier: verifier)
    }

    func isConnected() throws -> Bool {
        if token != nil { return true }
        return try refreshTokens.read() != nil
    }

    func connect(_ authorization: Authorization, callback: URL) async throws {
        let code = try authorization.code(from: callback)
        try await exchange([
            ("grant_type", "authorization_code"), ("code", code), ("code_verifier", authorization.verifier),
            ("redirect_uri", Self.redirect)
        ], needsRefreshToken: true)
    }

    func disconnect() throws {
        try refreshTokens.remove()
        token = nil
        expiration = nil
    }

    func list() async throws -> [Snapshot] {
        let folderID = try await folder()
        var next = Self.graph + "/me/drive/items/\(Self.escape(folderID))/children?$top=200&$select=id,name,createdDateTime,size,file"
        var snapshots: [Snapshot] = []
        var seen = Set<String>()
        for _ in 0..<100 {
            guard next.hasPrefix(Self.graph + "/"), let url = Self.httpsURL(next) else {
                throw Failure(message: "OneDrive 列表分页地址无效。")
            }
            let page: Page = try await graphJSON(url)
            snapshots.append(contentsOf: page.value.filter { $0.isBackup && seen.insert($0.id).inserted })
            guard let link = page.next else {
                return snapshots.sorted {
                    let left = $0.date ?? .distantPast
                    let right = $1.date ?? .distantPast
                    return left == right ? $0.name > $1.name : left > right
                }
            }
            next = link
        }
        throw Failure(message: "OneDrive 备份过多，无法列出全部快照。")
    }

    func upload(_ archive: Data) async throws {
        guard (1...OneDriveLedgerBackup.maximumArchiveSize).contains(archive.count) else {
            throw Failure(message: "备份文件大小超出限制。")
        }
        let folderID = try await folder()
        let stamp = DateFormatter()
        stamp.locale = Locale(identifier: "en_US_POSIX")
        stamp.dateFormat = "yyyyMMdd-HHmmss-SSS"
        let name = "LangLiCai-Mac-\(stamp.string(from: Date()))-\(UUID().uuidString.lowercased()).llbackup"
        let path = "/me/drive/items/\(Self.escape(folderID)):/\(name):/createUploadSession"
        let body = Data(#"{"item":{"@microsoft.graph.conflictBehavior":"fail"}}"#.utf8)
        let upload: UploadSession = try await graphJSON(Self.graphURL(path), method: "POST", body: body)
        guard let url = Self.httpsURL(upload.uploadUrl) else { throw Failure(message: "OneDrive 上传地址无效。") }
        let chunkSize = 320 * 1_024 * 10
        for offset in stride(from: 0, to: archive.count, by: chunkSize) {
            let end = min(offset + chunkSize, archive.count)
            let headers = ["Content-Type": "application/octet-stream",
                           "Content-Range": "bytes \(offset)-\(end - 1)/\(archive.count)"]
            let request = Self.request(url, method: "PUT", headers: headers, body: archive.subdata(in: offset..<end))
            let (_, response) = try await send(request, limit: Self.jsonLimit)
            let status = response.statusCode
            guard end == archive.count ? (status == 200 || status == 201) : status == 202 else {
                throw Failure(message: "OneDrive 未确认上传完成（HTTP \(status)）。")
            }
        }
    }

    func publishPortfolioSnapshot(_ snapshot: Data) async throws {
        guard (1...Self.jsonLimit).contains(snapshot.count) else {
            throw Failure(message: "持仓快照大小超出限制。")
        }
        let folderID = try await folder()
        let path = "/me/drive/items/\(Self.escape(folderID)):/\(PortfolioAssetSnapshot.filename):/content"
        let _: DriveItem = try await graphJSON(Self.graphURL(path), method: "PUT", body: snapshot)
    }

    func download(_ item: Snapshot) async throws -> Data {
        let limit = OneDriveLedgerBackup.maximumArchiveSize
        guard item.isBackup, item.size.map({ (1...limit).contains($0) }) != false else {
            throw Failure(message: "备份文件大小或格式无效。")
        }
        let path = "/me/drive/items/\(Self.escape(item.id))/content"
        var (data, response) = try await graphRequest(Self.graphURL(path), limit: limit)
        for _ in 0..<4 {
            if response.statusCode == 200 { return data }
            guard [301, 302, 303, 307, 308].contains(response.statusCode),
                  let location = response.value(forHTTPHeaderField: "Location"), let url = Self.httpsURL(location) else { break }
            // Microsoft Graph's download URL is preauthenticated. Never forward the Graph token to it.
            (data, response) = try await send(Self.request(url), limit: limit)
        }
        if response.statusCode == 200 { return data }
        throw Failure(message: "OneDrive 下载未完成（HTTP \(response.statusCode)）。")
    }

    private func folder() async throws -> String {
        let item: DriveItem = try await graphJSON(Self.graphURL(Self.appRoot))
        return item.id
    }

    private func accessToken() async throws -> String {
        if let token, let expiration, expiration > ContinuousClock.now { return token }
        guard let refresh = try refreshTokens.read() else { throw Failure(message: "请先连接 OneDrive。") }
        try await exchange([("grant_type", "refresh_token"), ("refresh_token", refresh)], needsRefreshToken: false)
        guard let token else { throw Failure(message: "未取得 OneDrive 授权。") }
        return token
    }

    private func exchange(_ fields: [(String, String)], needsRefreshToken: Bool) async throws {
        let pairs = fields + [("client_id", Self.clientID), ("scope", Self.scope)]
        let body = Data(pairs.map { "\(Self.escape($0.0))=\(Self.escape($0.1))" }.joined(separator: "&").utf8)
        let request = Self.request(URL(string: Self.login + "token")!, method: "POST",
                                   headers: ["Content-Type": "application/x-www-form-urlencoded"], body: body)
        let (data, response) = try await send(request, limit: Self.jsonLimit)
        guard response.statusCode == 200 else {
            if !needsRefreshToken, (try? JSONDecoder().decode(TokenError.self, from: data).error) == "invalid_grant" {
                try disconnect()
                throw Failure(message: "OneDrive 登录已过期，请重新连接。")
            }
            throw Failure(message: "微软授权未完成（HTTP \(response.statusCode)）。")
        }
        guard let tokens = try? JSONDecoder().decode(Tokens.self, from: data), !tokens.access_token.isEmpty else {
            throw Failure(message: "微软授权响应无效。")
        }
        if let refresh = tokens.refresh_token, !refresh.isEmpty {
            try refreshTokens.save(refresh)
        } else if needsRefreshToken {
            throw Failure(message: "微软未授予持续访问 OneDrive 的权限，请重新连接。")
        }
        token = tokens.access_token
        expiration = ContinuousClock.now.advanced(by: .seconds(max(0, Double(tokens.expires_in) - 120)))
    }

    private func graphJSON<T: Decodable>(_ url: URL, method: String = "GET", body: Data? = nil) async throws -> T {
        let (data, response) = try await graphRequest(url, method: method, body: body, limit: Self.jsonLimit)
        guard (200..<300).contains(response.statusCode) else {
            throw Failure(message: "OneDrive 请求失败（HTTP \(response.statusCode)）。")
        }
        guard let result = try? JSONDecoder().decode(T.self, from: data) else {
            throw Failure(message: "OneDrive 返回的数据格式无效。")
        }
        return result
    }

    private func graphRequest(_ url: URL, method: String = "GET", body: Data? = nil, limit: Int) async throws -> (Data, HTTPURLResponse) {
        var headers = ["Authorization": "Bearer \(try await accessToken())"]
        if body != nil { headers["Content-Type"] = "application/json" }
        var result = try await send(Self.request(url, method: method, headers: headers, body: body), limit: limit)
        if result.1.statusCode == 401 {
            expiration = nil
            headers["Authorization"] = "Bearer \(try await accessToken())"
            result = try await send(Self.request(url, method: method, headers: headers, body: body), limit: limit)
        }
        return result
    }

    private func send(_ request: URLRequest, limit: Int) async throws -> (Data, HTTPURLResponse) {
        let (bytes, response) = try await session.bytes(for: request)
        guard let response = response as? HTTPURLResponse else { throw Failure(message: "OneDrive 网络响应无效。") }
        guard response.expectedContentLength <= limit else { throw Failure(message: "OneDrive 响应超过大小上限。") }
        var data = Data()
        if response.expectedContentLength > 0 { data.reserveCapacity(Int(response.expectedContentLength)) }
        for try await byte in bytes {
            guard data.count < limit else { throw Failure(message: "OneDrive 响应超过大小上限。") }
            data.append(byte)
        }
        return (data, response)
    }

    private static func request(_ url: URL, method: String = "GET", headers: [String: String] = [:], body: Data? = nil) -> URLRequest {
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData)
        request.httpMethod = method
        request.allHTTPHeaderFields = headers
        request.httpBody = body
        return request
    }

    private static func escape(_ value: String) -> String {
        value.addingPercentEncoding(withAllowedCharacters: CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~"))!
    }

    private static func graphURL(_ path: String) -> URL { URL(string: graph + path)! }

    private static func httpsURL(_ value: String) -> URL? {
        guard let url = URL(string: value), url.scheme == "https", let host = url.host, !host.isEmpty,
              url.user == nil, url.password == nil else { return nil }
        return url
    }

    private final class NoRedirects: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
            completionHandler(nil)
        }
    }
}

protocol OneDriveRefreshTokens: Sendable {
    func read() throws -> String?
    func save(_ token: String) throws
    func remove() throws
}

struct KeychainOneDriveRefreshTokens: OneDriveRefreshTokens {
    private var item: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: "com.longwishine.MacPortfolioDashboard.OneDrive",
         kSecAttrAccount as String: "refresh-token",
         kSecAttrSynchronizable as String: false]
    }

    func read() throws -> String? {
        var query = item
        query[kSecReturnData as String] = true
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        try check(status)
        guard let data = result as? Data, let token = String(data: data, encoding: .utf8), !token.isEmpty else {
            throw LedgerOneDriveClient.Failure(message: "钥匙串中的 OneDrive 授权无效。")
        }
        return token
    }

    func save(_ token: String) throws {
        let data = Data(token.utf8)
        let status = SecItemUpdate(item as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if status == errSecItemNotFound {
            var query = item
            query[kSecValueData as String] = data
            try check(SecItemAdd(query as CFDictionary, nil))
        } else {
            try check(status)
        }
    }

    func remove() throws {
        let status = SecItemDelete(item as CFDictionary)
        if status != errSecItemNotFound { try check(status) }
    }

    private func check(_ status: OSStatus) throws {
        guard status == errSecSuccess else {
            throw LedgerOneDriveClient.Failure(message: "无法访问钥匙串中的 OneDrive 授权（\(status)）。")
        }
    }
}
