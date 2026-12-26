import Foundation

enum AnalysisAIModel: String, CaseIterable, Identifiable {
    case deepSeekFlash
    case deepSeekPro
    case xiaomiMiMoFlash
    case xiaomiMiMoPro
    case zhipuGLM52
    case kimiK25
    case minimaxM27
    case qwen37Max

    var id: String { rawValue }

    init?(storedValue: String) {
        switch storedValue {
        case "deepSeek":
            self = .deepSeekFlash
        case "xiaomiMiMo":
            self = .xiaomiMiMoFlash
        default:
            self.init(rawValue: storedValue)
        }
    }

    var displayName: String {
        switch self {
        case .deepSeekFlash:
            return "DeepSeek V4.1 Flash"
        case .deepSeekPro:
            return "DeepSeek V4.1 深度检索"
        case .xiaomiMiMoFlash:
            return "小米 MiMo v2.5"
        case .xiaomiMiMoPro:
            return "小米 MiMo v2.5 Pro"
        case .zhipuGLM52:
            return "智谱 GLM5.2"
        case .kimiK25:
            return "kimi-k2.5"
        case .minimaxM27:
            return "MiniMax-M2.7"
        case .qwen37Max:
            return "qwen3.7-max"
        }
    }

    var modeBadge: String {
        switch self {
        case .deepSeekFlash:
            return "联网"
        case .deepSeekPro:
            return "深度检索"
        case .xiaomiMiMoFlash:
            return "flash"
        case .xiaomiMiMoPro:
            return "pro"
        case .zhipuGLM52:
            return "限量"
        case .kimiK25, .minimaxM27, .qwen37Max:
            return "beta"
        }
    }

    var modelName: String {
        switch self {
        case .deepSeekFlash:
            return "deepseek-flash"
        case .deepSeekPro:
            return "deepseek-flash"
        case .xiaomiMiMoFlash:
            return "mimo-v2.5"
        case .xiaomiMiMoPro:
            return "mimo-v2.5-pro"
        case .zhipuGLM52:
            return "glm-5.2"
        case .kimiK25:
            return "kimi-k2.5"
        case .minimaxM27:
            return "MiniMax-M2.7"
        case .qwen37Max:
            return "qwen3.7-max"
        }
    }

    var baseURL: String {
        switch self {
        case .deepSeekFlash, .deepSeekPro:
            return "https://api.deepseek.com"
        case .xiaomiMiMoFlash, .xiaomiMiMoPro:
            return "https://api.xiaomimimo.com/v1"
        case .zhipuGLM52:
            return AppConfig.zhipuGLMBaseURL
        case .kimiK25, .minimaxM27, .qwen37Max:
            return AppConfig.frontierTestModelsBaseURL
        }
    }

    var apiKey: String {
        switch self {
        case .deepSeekFlash, .deepSeekPro:
            return AppConfig.deepSeekAPIKey
        case .xiaomiMiMoFlash, .xiaomiMiMoPro:
            return AppConfig.xiaomiMiMoAPIKey
        case .zhipuGLM52:
            return AppConfig.zhipuGLMAPIKey
        case .kimiK25, .minimaxM27, .qwen37Max:
            return AppConfig.frontierTestModelsAPIKey
        }
    }

    var maxTokensParameterName: String {
        switch self {
        case .deepSeekFlash, .deepSeekPro:
            return "max_tokens"
        case .xiaomiMiMoFlash, .xiaomiMiMoPro:
            return "max_completion_tokens"
        case .zhipuGLM52, .kimiK25, .minimaxM27, .qwen37Max:
            return "max_tokens"
        }
    }

    var requestTimeoutSeconds: TimeInterval {
        switch self {
        case .deepSeekFlash:
            return 60
        case .deepSeekPro:
            return 120
        case .xiaomiMiMoFlash, .xiaomiMiMoPro:
            return 180
        case .zhipuGLM52:
            return 240
        case .kimiK25, .minimaxM27, .qwen37Max:
            return 300
        }
    }

    var provider: String {
        switch self {
        case .deepSeekFlash, .deepSeekPro:
            return "DeepSeek"
        case .xiaomiMiMoFlash, .xiaomiMiMoPro:
            return "小米 MiMo"
        case .zhipuGLM52:
            return "智谱"
        case .kimiK25:
            return "Moonshot"
        case .minimaxM27:
            return "MiniMax"
        case .qwen37Max:
            return "Qwen"
        }
    }

    var additionalHeaders: [String: String] {
        switch self {
        case .xiaomiMiMoFlash, .xiaomiMiMoPro, .zhipuGLM52, .kimiK25, .minimaxM27, .qwen37Max:
            return ["api-key": apiKey]
        case .deepSeekFlash, .deepSeekPro:
            return [:]
        }
    }

    var authenticationFailureHint: String {
        switch self {
        case .zhipuGLM52:
            return "智谱 GLM5.2 认证失败：当前通过 PackyAPI 解析，请检查 GLM Key 是否仍有效，并确认该 Key 可调用 glm-5.2。"
        case .kimiK25, .minimaxM27, .qwen37Max:
            return "\(provider) 模型认证失败：当前通过 PackyAPI 解析，请检查 Key 是否仍有效，并确认该 Key 可调用当前模型。"
        default:
            return "\(displayName) 认证失败：请检查 API Key 是否有效。"
        }
    }

    var detail: String {
        switch self {
        case .deepSeekFlash:
            return "V4.1 Flash，官方联网检索后分析"
        case .deepSeekPro:
            return "V4.1 Flash 服务端规划搜索，兼容原 Reasoner 偏好"
        case .xiaomiMiMoFlash:
            return "中文语感顺，摘要不端着"
        case .xiaomiMiMoPro:
            return "更像耐心读完材料的人"
        case .zhipuGLM52:
            return "媲美 GPT5.5 的深度长文本分析"
        case .kimiK25:
            return "长上下文大胃王，适合啃材料"
        case .minimaxM27:
            return "报告感最强，擅长把乱事拆开"
        case .qwen37Max:
            return "理工脑明显，代码和推理更硬"
        }
    }

    var strength: String {
        switch self {
        case .deepSeekFlash:
            return "适合日常组合问答、新闻速览。"
        case .deepSeekPro:
            return "适合复杂归因、策略推演。"
        case .xiaomiMiMoFlash:
            return "适合中文长文归纳。"
        case .xiaomiMiMoPro:
            return "适合高质量综合报告。"
        case .zhipuGLM52:
            return "耗费量较大，限量供应。"
        case .kimiK25:
            return "采用中转方案可能面临更高延迟。"
        case .minimaxM27:
            return "采用中转方案可能面临更高延迟。"
        case .qwen37Max:
            return "采用中转方案可能面临更高延迟。"
        }
    }
}

enum AppConfig {
    static var deepSeekAPIKey: String { APIKeyStore.read("deepSeekAPIKey") }
    static let deepSeekBaseURL = "https://api.deepseek.com"
    static let deepSeekModel = "deepseek-flash"
    static var xiaomiMiMoAPIKey: String { APIKeyStore.read("xiaomiMiMoAPIKey") }
    static let xiaomiMiMoBaseURL = "https://api.xiaomimimo.com/v1"
    static let xiaomiMiMoTTSModel = "mimo-v2.5-tts"
    static let xiaomiMiMoTTSVoice = "冰糖"
    static var zhipuGLMAPIKey: String { APIKeyStore.read("zhipuGLMAPIKey") }
    static let zhipuGLMBaseURL = "https://api-slb.packyapi.com/v1"
    static var frontierTestModelsAPIKey: String { APIKeyStore.read("frontierTestModelsAPIKey") }
    static let frontierTestModelsBaseURL = "https://api-slb.packyapi.com/v1"

    static let searchProvider = "bing"
    static let searchTimeoutSeconds: TimeInterval = 8
    static let searchMaxResults = 6
}
