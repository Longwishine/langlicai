import Foundation
import Testing
@testable import MacPortfolioDashboard

@Suite("OneDrive 跨设备流水备份")
struct OneDriveLedgerTests {
    private let password = "跨设备同步🧪-Pass1234"

    // Created by Android's VerifiedLedgerSnapshot with a synthetic three-entry HKD ledger.
    private var androidFixture: Data {
        Data(base64Encoded: """
        TEFOR0xJQ0FJAbNOQxGvbxXmkjtXoIaXb75vmO9YlGMtzwAAAuhkTrfkgUsJfc5EUbsxEhnKWQlxugw1GczPOKD2HarQE/A7
        jhdznEv8l1wKclyZ/D98xoKoFLqXGCbTSBpjLoqlgQNIaTtn2JOaTuNEOmpYJDEYBKDSznlqQ+QyhRoGfOQe66LZLqdq6PVY
        DnVZYT7+DGVrYvu/6LCfCMO/mvXKZEDJjeY7smOpCqL1AlXUE/kQ2H0L3q9LSXuwOQm8zlp5jqH0s7T/9FOJX1H3OmhRBLxY
        54/+MuokQEbopuyGM9wIO2p3Cc5gilv7/QWAx1a1HY5Clr4lKU0z9yNEBGhsCoiRY8VN7/r4dOx2J3Xi6Z7kCRJf/yx3SDUX
        jWQWClCR2J9wrPF4fbMzO0N8O4RY5ASRFq9UTb5qr3WYWa8pF1ML4rJZy4axXifZLvNx/daKp8G0sUbLgMXHV3Wx8C5mjn3o
        qg1SNbZUV60fBGO2fqSBhgSGvS6KkOT6+JAHlddxZO1JetGX6c03LvlQc+me6Zj0ANKSJYgm5jN2OmyfLWwWBPKBdUo7E5HN
        9gASz2uZWhAQREGGy/tMV1naA/R+HBYTcnA2YLVSruWeNpLUyMBlGJ8VEyisurOkBfERr67mPUfHJH6S0NO3jOis/VXOKkeC
        L2E/yreEzfCCG+ap5YlVgsm9ae4ZLOAA0Ab4LtbL1zt9zB+ATUKn6ZLEWWOvhLmulhbQJ837fFut0wMY70S+jJHlw1qLQuD0
        ZxFqp1j6dXCQYi4/Jvsx6otpwP3OsbkXvhj7QtIok/XITTlbgeLp3mi97TMfWgJxDVVXajIkGP/CH9eTFWaklZJWQH4EsHZT
        HYR1rf0ui+EXqYy2onUucw4bdO9EYDskbjV4tqk57aJKBw6QyPRgDTfnh4+Q+APY+EBdb4Gg9OUt+JWWE/ojQXiJkqHoYgK3
        nLJ5RFJsn9JEsYDE0kkta5ZDNu0srQzVosRnpBqQZUrjMVDX11vBn0c2+uWXG1jYz1t0D3w/dihFUUAgXgIEd6gXzQ91QH69
        jsa7SajGAAAAAIU66uEQs2B8YwnfCrS2uv4=
        """, options: .ignoreUnknownCharacters)!
    }

    @Test("Android 备份保留高精度金额、市场标记、币种、作废和多行备注")
    func androidArchive() throws {
        let imported = try OneDriveLedgerBackup.restore(androidFixture, password: password)
        #expect(imported.count == 3)
        let deposit = try #require(imported.last)
        #expect(deposit.currency == .hkd && deposit.market == .hongKong)
        #expect(deposit.symbol == "AAPL" && !deposit.marketVerified)
        #expect(deposit.note == "\u{0301}首行, \"带引号\"\r\n第二行")
        #expect(deposit.date == Date(timeIntervalSince1970: 1_767_225_600.123456))
        #expect(PortfolioLedgerCSV.decimals(for: deposit).amount == "1234.125000000000000000000001")
        #expect(imported.first?.isVoided == true && imported[1].symbol == "HK00700")
        let mac = try OneDriveLedgerBackup.make(imported, forUpload: true)
        #expect(mac != androidFixture)
        #expect(try OneDriveLedgerBackup.restore(mac) == imported)
    }

    @Test("免密备份拒绝旧版密文、截断、内容损坏和尾随数据")
    func passwordless() throws {
        let ledger = try OneDriveLedgerBackup.restore(androidFixture, password: password)
        let data = try OneDriveLedgerBackup.make(ledger, forUpload: true)
        var damaged = data
        damaged[60] ^= 1
        for invalid in [androidFixture, Data(data.dropLast()), damaged, data + Data([0]), Data()] {
            #expect(throws: OneDriveLedgerBackup.Failure.self) { try OneDriveLedgerBackup.restore(invalid) }
        }
        #expect(throws: OneDriveLedgerBackup.Failure.self) { try OneDriveLedgerBackup.make([], forUpload: true) }
        if let directory = ProcessInfo.processInfo.environment["LL_INTEROP_DIR"] {
            let base = URL(fileURLWithPath: directory)
            try data.write(to: base.appendingPathComponent("mac.llbackup"))
            let lite = base.appendingPathComponent("lite.llbackup")
            if FileManager.default.fileExists(atPath: lite.path) {
                let returned = try OneDriveLedgerBackup.restore(Data(contentsOf: lite))
                #expect(returned == ledger)
            }
        }
    }

    @Test("多块数据、错误密码、尾部篡改和截断")
    func authenticatedEndRecord() throws {
        let plaintext = Data(String(repeating: "流水", count: 30_000).utf8)
        let archive = try OneDriveLedgerBackup.encrypt(plaintext, password: password)
        #expect(try OneDriveLedgerBackup.decrypt(archive, password: password) == plaintext)
        #expect(throws: OneDriveLedgerBackup.Failure.self) {
            try OneDriveLedgerBackup.decrypt(archive, password: "wrong password 1234")
        }
        var changed = archive
        changed[changed.count - 1] ^= 1
        for invalid in [changed, Data(archive.dropLast()), archive + Data([0])] {
            #expect(throws: OneDriveLedgerBackup.Failure.self) {
                try OneDriveLedgerBackup.decrypt(invalid, password: password)
            }
        }
    }

    @Test("负现金和融资买入可以随 OneDrive 备份恢复")
    func roundTripsFinancing() throws {
        let ledger = [
            PortfolioTransaction(sequence: 2, kind: .withdrawal, amount: 1.25),
            PortfolioTransaction(sequence: 1, kind: .buy, symbol: "TEST", shares: 1, price: 75, amount: 75)
        ]
        let archive = try OneDriveLedgerBackup.make(ledger, forUpload: true)
        let restored = try OneDriveLedgerBackup.restore(archive)
        #expect(restored.map(\.amount) == [1.25, 75])
        #expect(restored.map(\.kind) == [.withdrawal, .buy])
    }

    @Test("Android 无法重放的超量卖出不会生成云备份")
    func rejectsUnportableReplay() {
        let ledger = [
            PortfolioTransaction(sequence: 2, kind: .sell, symbol: "TEST", shares: 1.0000001, price: 10, amount: 10.000001),
            PortfolioTransaction(sequence: 1, kind: .buy, symbol: "TEST", shares: 1, price: 10, amount: 10)
        ]
        #expect(throws: OneDriveLedgerBackup.Failure.self) {
            try OneDriveLedgerBackup.make(ledger, forUpload: true)
        }
    }

    @Test("流水时间与 JSON 存储精度一致，云恢复仍识别其他改动")
    func checksPersistedLedgerTimestamp() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = PortfolioLedgerStore(directoryURL: directory)
        let date = Date(timeIntervalSinceReferenceDate: 820_005_731.088_576_4)
        let entry = PortfolioTransaction(sequence: 1, kind: .withdrawal, date: date, amount: 25)
        try #require(store.save([entry]))
        #expect(store.matchesPersistedLedger([entry]))

        var edited = entry
        edited.note = "edited"
        #expect(!store.matchesPersistedLedger([edited]))
        edited = entry
        edited.date = date.addingTimeInterval(0.001)
        #expect(!store.matchesPersistedLedger([edited]))
    }

    @Test("账本恢复先保存免密快照，并拒绝过期预览或无效记录")
    @MainActor func restoreLedger() async throws {
        let identifier = "OneDriveLedgerTests-\(UUID())"
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(identifier)
        let preferences = try #require(UserDefaults(suiteName: identifier))
        preferences.set(true, forKey: PortfolioViewModel.systemRecommendationsSeededKey)
        defer {
            try? FileManager.default.removeItem(at: directory)
            preferences.removePersistentDomain(forName: identifier)
        }
        let snapshot = PortfolioSnapshot(cash: 1000, holdings: [], historyDates: [], priceHistory: [:],
                                         indices: [], etfExposures: [], usdCnyRate: 7, dataDate: "2026-11-15")
        let model = PortfolioViewModel(snapshot: snapshot, storageDirectory: directory, preferences: preferences)
        model.isQuoteFetchingPaused = true
        let before = model.transactions
        let imported = try OneDriveLedgerBackup.restore(androidFixture, password: password)
        await #expect(throws: OneDriveLedgerBackup.Failure.self) {
            try await model.restoreOneDriveLedger(imported, replacing: [])
        }
        let invalid = [PortfolioTransaction(sequence: 1, kind: .sell, symbol: "AAPL", shares: 1, price: 1, amount: 1)]
        await #expect(throws: PortfolioLedgerCSV.Failure.self) {
            try await model.restoreOneDriveLedger(invalid, replacing: before)
        }
        #expect(model.transactions == before)
        #expect(try model.ledgerRecoverySnapshots().isEmpty)

        try await model.restoreOneDriveLedger(imported, replacing: before)
        #expect(model.cashBalance(for: .hkd) == 1_031)
        #expect(model.holdings.first?.shares == 0.5)
        let local = try #require(model.ledgerRecoverySnapshots().first)
        #expect(try OneDriveLedgerBackup.restore(Data(contentsOf: local.url)) == before)
        let persisted = PortfolioLedgerStore(directoryURL: directory).load { [] }
        #expect(persisted == imported)
    }

    @Test("OAuth 使用现有移动端注册，并验证回调地址和 state")
    func oauthCallback() throws {
        let auth = try LedgerOneDriveClient.authorization()
        let parameters = try #require(URLComponents(url: auth.url, resolvingAgainstBaseURL: false)?.queryItems)
        #expect(parameters.contains(.init(name: "redirect_uri", value: "com.langlicai.portfolio://auth")))
        #expect(parameters.contains(.init(name: "code_challenge_method", value: "S256")))
        #expect(parameters.contains(.init(name: "state", value: auth.state)))
        let callback = try #require(URL(string: "com.langlicai.portfolio://auth?state=\(auth.state)&code=test"))
        #expect(try auth.code(from: callback) == "test")
        let normalized = try #require(URL(string: "com.langlicai.portfolio://auth/?code=test&state=\(auth.state)"))
        #expect(try auth.code(from: normalized) == "test")
        for bad in ["com.langlicai.portfolio://auth?state=other&code=test",
                    "com.langlicai.portfolio://other?state=\(auth.state)&code=test",
                    "com.langlicai.portfolio://auth/extra?state=\(auth.state)&code=test",
                    "com.langlicai.portfolio://auth/%2F?state=\(auth.state)&code=test",
                    "com.langlicai.portfolio://auth/?state=\(auth.state)&code=test&code=other",
                    "com.langlicai.portfolio://auth/?state=\(auth.state)&state=\(auth.state)&code=test",
                    "com.langlicai.portfolio://auth/?state=\(auth.state)&code=test#fragment"] {
            #expect(throws: LedgerOneDriveClient.Failure.self) {
                try auth.code(from: #require(URL(string: bad)))
            }
        }
    }

    @Test("Graph 分页、归档过滤、持仓快照、分块上传及下载链接授权隔离")
    func graphProtocol() async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [OneDriveGraphStub.self]
        let vault = TestOneDriveTokens()
        let client = LedgerOneDriveClient(configuration: config, refreshTokens: vault)
        let authorization = try LedgerOneDriveClient.authorization()
        let callback = try #require(URL(string: "com.langlicai.portfolio://auth/?state=\(authorization.state)&code=test"))
        try await client.connect(authorization, callback: callback)
        #expect(vault.read() == "refresh")
        let items = try await client.list()
        #expect(items.map(\.id) == ["new", "old"])
        let item = try #require(items.first)
        #expect(try await client.download(item) == Data([1, 2, 3]))
        try await client.upload(Data(repeating: 0, count: 3_276_801))
        let snapshot = try PortfolioAssetSnapshot.encode(
            positions: [], cash: ["USD": -10], reference: nil,
            capturedAt: Date(timeIntervalSince1970: 1_767_225_600), extendedQuotes: false
        )
        try await client.publishPortfolioSnapshot(snapshot)
        try await client.disconnect()
        #expect(try await !client.isConnected())
    }
}

private final class TestOneDriveTokens: OneDriveRefreshTokens, @unchecked Sendable {
    private let lock = NSLock()
    private var token: String?

    func read() -> String? { lock.withLock { token } }
    func save(_ token: String) { lock.withLock { self.token = token } }
    func remove() { lock.withLock { token = nil } }
}

private final class OneDriveGraphStub: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        do {
            let url = try #require(request.url)
            let (status, headers, data) = try response(to: url)
            let response = try #require(HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: headers))
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }

    override func stopLoading() {}

    private func response(to url: URL) throws -> (Int, [String: String], Data) {
        let bearer = request.value(forHTTPHeaderField: "Authorization")
        func json(_ body: String) -> (Int, [String: String], Data) { (200, [:], Data(body.utf8)) }
        if url.host == "graph.microsoft.com" { try #require(bearer == "Bearer access") }
        else { try #require(bearer == nil) }

        switch (url.host, url.path) {
        case ("login.microsoftonline.com", "/consumers/oauth2/v2.0/token"):
            try #require(request.httpMethod == "POST")
            return json(#"{"access_token":"access","refresh_token":"refresh","expires_in":3600}"#)
        case ("graph.microsoft.com", "/v1.0/me/drive/special/approot"):
            return json(#"{"id":"root"}"#)
        case ("graph.microsoft.com", "/v1.0/me/drive/items/root/children"):
            if url.query == "page=2" {
                return json(#"{"value":[{"id":"new","name":"LangLiCai-Lite-new.llbackup","size":3,"createdDateTime":"2026-12-12T01:00:00.001Z","file":{}}]}"#)
            }
            return json(#"{"value":[{"id":"old","name":"LangLiCai-old.llcloud","createdDateTime":"2026-12-12T00:00:00Z","file":{}},{"id":"asset","name":"portfolio-holdings-v1.json","file":{}},{"id":"folder","name":"LangLiCai-fake.llcloud","folder":{}}],"@odata.nextLink":"https://graph.microsoft.com/v1.0/me/drive/items/root/children?page=2"}"#)
        case ("graph.microsoft.com", "/v1.0/me/drive/items/new/content"):
            return (302, ["Location": "https://onedrive.example/download"], Data())
        case ("graph.microsoft.com", "/v1.0/me/drive/items/root:/portfolio-holdings-v1.json:/content"):
            try #require(request.httpMethod == "PUT")
            try #require(request.value(forHTTPHeaderField: "Content-Type") == "application/json")
            return json(#"{"id":"asset"}"#)
        case ("graph.microsoft.com", let path) where path.hasPrefix("/v1.0/me/drive/items/root:/LangLiCai-Mac-") && path.hasSuffix(".llbackup:/createUploadSession"):
            try #require(request.httpMethod == "POST")
            return json(#"{"uploadUrl":"https://onedrive.example/upload"}"#)
        case ("onedrive.example", "/download"):
            return (200, [:], Data([1, 2, 3]))
        case ("onedrive.example", "/upload"):
            try #require(request.httpMethod == "PUT")
            switch request.value(forHTTPHeaderField: "Content-Range") {
            case "bytes 0-3276799/3276801": return (202, [:], Data())
            case "bytes 3276800-3276800/3276801": return (201, [:], Data())
            default: throw URLError(.badServerResponse)
            }
        default:
            throw URLError(.unsupportedURL)
        }
    }
}
