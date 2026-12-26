# macOS application conventions

Use the local macOS project independently of iOS/Android. Never modify real account ledger data during testing. Preserve existing local changes; this checkout may not have an initial commit.

## DeepSeek online evidence policy (2026-11-20)

All DeepSeek business invocations MUST use `DeepSeekAnalysisService.performChat` → `DeepSeekOnlineClient.complete`. This includes analyst chat, public search planning, news compression, news impact JSON, all retries and summary repairs. Do not add direct DeepSeek model requests outside the unified client.

Each user operation must perform fresh public research using official `deepseek-flash` server-planned `deepseek_web_search` / `deepseek_read_url` with thinking enabled. Serial steps in the same operation can share the verified public evidence for that scope in memory. Never reuse it for a later refresh or question. Only successful completed search calls with valid sources prove online research; declaring tools or usage counters alone does not. If no successful evidence is returned, call official `/v1/tools/search` once when the failure permits it. If that also has no sources, fail visibly; never silently answer offline.

Research accepts only whitelisted public securities and fixed topic words. Never send raw user questions/history, account values, customer names or ledger data as search queries. Private synthesis is reachable only after this invocation's successful research and consumes the resulting evidence. It omits tools because official web tools reject JSON response_format and because private financial context must not enter model-generated search queries. All JSON/retry workflows follow the same gate.

Retain actual URLs, titles, publication times and citation annotations in source metadata; never render hidden reasoning, signatures or server tool control blocks. Do not fake server tool messages. Legacy Chat/Reasoner preferences migrate to V4.1 Flash; provider configurations for other vendors remain independent. Cancellation, HTTP errors, incomplete SSE, output truncation and timeouts must fail clearly. Stream requests currently remain disabled as in the pre-upgrade app; tolerate valid SSE transport and terminal metadata.

Official contracts: https://api-docs.deepseek.com/guides/web_tools/ and https://api-docs.deepseek.com/guides/search/ . Recheck when changing API schema.
