import Foundation

struct TencentSecurityMetadata: Hashable {
    let symbol: String
    let name: String
    let fullName: String?
    let sector: String?
    let aliases: [String]
    let vendorSymbol: String?
    let instrumentKind: SecurityInstrumentKind
    let fetchedAt: Date
    let source: String
}

struct TencentSecurityEnrichment: Hashable {
    let metadata: TencentSecurityMetadata?
    let etfExposure: ETFExposure?
    let relatedMetadata: [TencentSecurityMetadata]

    init(
        metadata: TencentSecurityMetadata?,
        etfExposure: ETFExposure?,
        relatedMetadata: [TencentSecurityMetadata] = []
    ) {
        self.metadata = metadata
        self.etfExposure = etfExposure
        self.relatedMetadata = relatedMetadata
    }
}

struct TencentMarketDataService {
    private let session: URLSession

    init(session: URLSession = .shared) {
        self.session = session
    }

    func enrichment(for quote: Quote) async -> TencentSecurityEnrichment {
        switch TradingMarket.inferred(from: quote.symbol) {
        case .chinaA:
            if quote.instrumentKind == .etf {
                return await fetchChinaETFEnrichment(for: quote)
            }
            return TencentSecurityEnrichment(
                metadata: await fetchChinaCompanyMetadata(for: quote),
                etfExposure: nil
            )
        case .us:
            return TencentSecurityEnrichment(
                metadata: await fetchUSMetadata(for: quote),
                etfExposure: nil
            )
        case .hongKong:
            return TencentSecurityEnrichment(
                metadata: await fetchHongKongMetadata(for: quote),
                etfExposure: nil
            )
        }
    }

    private func fetchChinaETFEnrichment(for quote: Quote) async -> TencentSecurityEnrichment {
        let vendorCode = TencentQuoteService.tencentCode(for: quote.symbol)
        guard vendorCode.hasPrefix("sh") || vendorCode.hasPrefix("sz"),
              let base: FundBaseResponse = try? await requestJSON(
                "https://web.ifzq.gtimg.cn/fund/newfund/fundBase/getPriceZone",
                queryItems: [URLQueryItem(name: "symbol", value: vendorCode)]
              ),
              base.code == 0,
              let info = base.data?.info,
              info.jjdm == quote.symbol,
              info.sclx?.lowercased() == String(vendorCode.prefix(2)),
              info.smartboxType?.uppercased().contains("ETF") == true else {
            return TencentSecurityEnrichment(metadata: nil, etfExposure: nil)
        }

        let displayName = nonEmpty(info.jjjc) ?? quote.name
        let fullName = nonEmpty(info.jjqc)
        let now = Date()
        let metadata = TencentSecurityMetadata(
            symbol: quote.symbol,
            name: displayName,
            fullName: fullName,
            sector: "ETF",
            aliases: uniqueNonEmpty([quote.name, displayName, fullName]),
            vendorSymbol: quote.vendorSymbol,
            instrumentKind: .etf,
            fetchedAt: now,
            source: "腾讯基金资料"
        )

        guard let assetResponse: FundAssetResponse = try? await requestJSON(
            "https://zxg.txfund.com/ifzqgtimg/appstock/fund/baseInfo/asset",
            queryItems: [URLQueryItem(name: "code", value: vendorCode)]
        ), assetResponse.code == 0,
           let data = assetResponse.data,
           let reportDate = nonEmpty(data.reportTime) else {
            return TencentSecurityEnrichment(metadata: metadata, etfExposure: nil)
        }

        guard let assetAllocation = allocations(from: data.asset),
              let industryAllocation = allocations(from: data.industry) else {
            return TencentSecurityEnrichment(metadata: metadata, etfExposure: nil)
        }

        let stockItems = data.stock ?? []
        var holdings: [ETFConstituent] = []
        holdings.reserveCapacity(stockItems.count)
        for (index, stock) in stockItems.enumerated() {
            guard let code = nonEmpty(stock.code),
                  let name = nonEmpty(stock.name),
                  let weight = percentage(stock.ratio) else {
                return TencentSecurityEnrichment(metadata: metadata, etfExposure: nil)
            }
            holdings.append(
                ETFConstituent(
                    rank: index + 1,
                    ticker: TradingMarket.normalizedSymbol(code),
                    name: name,
                    weight: weight,
                    sector: "成分股"
                )
            )
        }

        let constituentMetadata = await fetchChinaETFConstituentMetadata(for: holdings)
        let metadataBySymbol = Dictionary(uniqueKeysWithValues: constituentMetadata.map { ($0.symbol, $0) })
        holdings = holdings.map { item in
            guard let company = metadataBySymbol[item.ticker] else { return item }
            return ETFConstituent(
                rank: item.rank,
                ticker: item.ticker,
                name: company.name,
                weight: item.weight,
                sector: company.sector ?? item.sector
            )
        }

        let calculatedDisclosure = holdings.reduce(0) { $0 + $1.weight }
        if let providerDisclosure = percentage(data.totalStock),
           abs(providerDisclosure - calculatedDisclosure) > 0.6 {
            return TencentSecurityEnrichment(metadata: metadata, etfExposure: nil)
        }
        let stockAllocation = assetAllocation.first { $0.name == "股票" }?.weight
        if let stockAllocation, calculatedDisclosure > stockAllocation + 0.6 {
            return TencentSecurityEnrichment(metadata: metadata, etfExposure: nil)
        }

        let exposure = ETFExposure(
            code: quote.symbol,
            name: fullName ?? displayName,
            holdings: holdings,
            reportDate: reportDate,
            fetchedAt: now,
            stockAllocationPct: stockAllocation,
            disclosedStockPct: calculatedDisclosure,
            assetAllocation: assetAllocation,
            industryAllocation: industryAllocation,
            source: "腾讯基金最新披露",
            sourceURL: "https://zxg.txfund.com/ifzqgtimg/appstock/fund/baseInfo/asset?code=\(vendorCode)"
        )
        return TencentSecurityEnrichment(
            metadata: metadata,
            etfExposure: exposure,
            relatedMetadata: constituentMetadata
        )
    }

    private func fetchChinaETFConstituentMetadata(
        for holdings: [ETFConstituent]
    ) async -> [TencentSecurityMetadata] {
        await withTaskGroup(of: TencentSecurityMetadata?.self, returning: [TencentSecurityMetadata].self) { group in
            for item in holdings where TradingMarket.inferred(from: item.ticker) == .chinaA {
                group.addTask {
                    let quote = Quote(
                        symbol: item.ticker,
                        name: item.name,
                        price: 1,
                        change: 0,
                        changePct: 0,
                        changeBasis: .unknown,
                        sector: item.sector,
                        source: "腾讯基金披露",
                        sourceTime: Date(),
                        vendorSymbol: TencentQuoteService.tencentCode(for: item.ticker),
                        instrumentKind: .stock
                    )
                    return await fetchChinaCompanyMetadata(for: quote)
                }
            }

            var metadata: [TencentSecurityMetadata] = []
            for await item in group {
                if let item {
                    metadata.append(item)
                }
            }
            return metadata.sorted { $0.symbol < $1.symbol }
        }
    }

    private func fetchChinaCompanyMetadata(for quote: Quote) async -> TencentSecurityMetadata? {
        let vendorCode = TencentQuoteService.tencentCode(for: quote.symbol)
        guard let response: ChinaCompanyResponse = try? await requestJSON(
            "https://proxy.finance.qq.com/ifzqgtimg/appstock/app/stockinfo/jiankuang",
            queryItems: [
                URLQueryItem(name: "code", value: vendorCode),
                URLQueryItem(name: "app", value: "official_website")
            ]
        ), response.code == 0,
           let company = response.data?.company else {
            return nil
        }
        let sector = company.plates?
            .compactMap { plate -> (Int, String)? in
                guard let name = nonEmpty(plate.name) else { return nil }
                return (Int(plate.level ?? "") ?? 0, name)
            }
            .sorted { $0.0 < $1.0 }
            .last?.1
        let fullName = nonEmpty(company.fullName)
        return TencentSecurityMetadata(
            symbol: quote.symbol,
            name: quote.name,
            fullName: fullName,
            sector: sector,
            aliases: uniqueNonEmpty([quote.name, fullName]),
            vendorSymbol: quote.vendorSymbol,
            instrumentKind: quote.instrumentKind == .unknown ? .stock : quote.instrumentKind,
            fetchedAt: Date(),
            source: "腾讯公司资料"
        )
    }

    private func fetchUSMetadata(for quote: Quote) async -> TencentSecurityMetadata? {
        guard quote.instrumentKind != .index,
              let response: USCompanyResponse = try? await requestJSON(
                "https://proxy.finance.qq.com/ifzqgtimg/appstock/us/introduce/brief",
                queryItems: [
                    URLQueryItem(name: "symbol", value: "us\(quote.symbol)"),
                    URLQueryItem(name: "app", value: "official_website")
                ]
              ),
              response.code == 0,
              let company = response.data?.company else {
            return nil
        }
        let fullName = nonEmpty(company.fullName)
        let sector = nonEmpty(company.industry?.name).flatMap { $0 == "--" ? nil : $0 }
        let kind: SecurityInstrumentKind = quote.instrumentKind == .unknown
            ? (sector == nil && (fullName?.localizedCaseInsensitiveContains("ETF") == true) ? .etf : .stock)
            : quote.instrumentKind
        return TencentSecurityMetadata(
            symbol: quote.symbol,
            name: quote.name,
            fullName: fullName,
            sector: kind == .etf ? "ETF" : sector,
            aliases: uniqueNonEmpty([quote.name, fullName]),
            vendorSymbol: quote.vendorSymbol,
            instrumentKind: kind,
            fetchedAt: Date(),
            source: "腾讯美股资料"
        )
    }

    private func fetchHongKongMetadata(for quote: Quote) async -> TencentSecurityMetadata? {
        guard let response: HongKongPlateResponse = try? await requestJSON(
            "https://proxy.finance.qq.com/ifzqgtimg/stock/corp/hkmoney/plate",
            queryItems: [URLQueryItem(name: "symbol", value: TencentQuoteService.tencentCode(for: quote.symbol))]
        ), response.code == 0 else {
            return nil
        }
        return TencentSecurityMetadata(
            symbol: quote.symbol,
            name: quote.name,
            fullName: nil,
            sector: nonEmpty(response.data?.name),
            aliases: uniqueNonEmpty([quote.name]),
            vendorSymbol: quote.vendorSymbol,
            instrumentKind: quote.instrumentKind == .unknown ? .stock : quote.instrumentKind,
            fetchedAt: Date(),
            source: "腾讯港股资料"
        )
    }

    private func requestJSON<T: Decodable>(_ baseURL: String, queryItems: [URLQueryItem]) async throws -> T {
        guard var components = URLComponents(string: baseURL) else { throw URLError(.badURL) }
        components.queryItems = queryItems
        guard let url = components.url else { throw URLError(.badURL) }
        var request = URLRequest(url: url)
        request.timeoutInterval = 15
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse,
              (200...299).contains(http.statusCode) else {
            throw URLError(.badServerResponse)
        }
        return try JSONDecoder().decode(T.self, from: data)
    }

    private func allocations(from items: [NamedRatio]?) -> [ETFAllocation]? {
        guard let items else { return [] }
        var allocations: [ETFAllocation] = []
        for item in items {
            guard let name = nonEmpty(item.name), let weight = percentage(item.ratio) else { return nil }
            allocations.append(ETFAllocation(name: name, weight: weight))
        }
        return allocations
    }

    private func percentage(_ value: String?) -> Double? {
        guard let value, let number = Double(value), number.isFinite, (0...100).contains(number) else {
            return nil
        }
        return number
    }

    private func nonEmpty(_ value: String?) -> String? {
        let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return USSecurityIdentity.meaningfulMetadata(trimmed)
    }

    private func uniqueNonEmpty(_ values: [String?]) -> [String] {
        var seen = Set<String>()
        return values.compactMap(nonEmpty).filter { seen.insert($0.localizedLowercase).inserted }
    }
}

private struct FundBaseResponse: Decodable {
    let code: Int
    let data: Container?

    struct Container: Decodable {
        let info: Info?
    }

    struct Info: Decodable {
        let jjdm: String?
        let jjqc: String?
        let jjjc: String?
        let sclx: String?
        let smartboxType: String?

        enum CodingKeys: String, CodingKey {
            case jjdm, jjqc, jjjc, sclx
            case smartboxType = "smartbox_type"
        }
    }
}

private struct FundAssetResponse: Decodable {
    let code: Int
    let data: Payload?

    struct Payload: Decodable {
        let reportTime: String?
        let asset: [NamedRatio]?
        let industry: [NamedRatio]?
        let stock: [Stock]?
        let totalStock: String?

        enum CodingKeys: String, CodingKey {
            case asset, industry, stock
            case reportTime = "report_time"
            case totalStock = "total_stock"
        }
    }

    struct Stock: Decodable {
        let name: String?
        let ratio: String?
        let code: String?
    }
}

private struct NamedRatio: Decodable {
    let name: String?
    let ratio: String?
}

private struct ChinaCompanyResponse: Decodable {
    let code: Int
    let data: Payload?

    struct Payload: Decodable {
        let company: Company?

        enum CodingKeys: String, CodingKey {
            case company = "gsjj"
        }
    }

    struct Company: Decodable {
        let fullName: String?
        let plates: [Plate]?

        enum CodingKeys: String, CodingKey {
            case fullName = "gsmz"
            case plates = "plate"
        }
    }

    struct Plate: Decodable {
        let name: String?
        let level: String?
    }
}

private struct USCompanyResponse: Decodable {
    let code: Int
    let data: Payload?

    struct Payload: Decodable {
        let company: Company?

        enum CodingKeys: String, CodingKey {
            case company = "jbxx"
        }
    }

    struct Company: Decodable {
        let fullName: String?
        let industry: Industry?

        enum CodingKeys: String, CodingKey {
            case fullName = "gsmc"
            case industry
        }
    }

    struct Industry: Decodable {
        let name: String?
    }
}

private struct HongKongPlateResponse: Decodable {
    let code: Int
    let data: Payload?

    struct Payload: Decodable {
        let name: String?
    }
}
