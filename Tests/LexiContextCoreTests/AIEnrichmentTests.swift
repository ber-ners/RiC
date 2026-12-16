import Foundation
import Testing
@testable import LexiContextCore

private final class RetryDelayRecorder: @unchecked Sendable {
  var values: [Duration] = []
}

@Suite("DeepSeek AI Enrichment Tests", .serialized)
struct AIEnrichmentTests {
  @Test func deepSeekEnrichmentComprehensive() async throws {
    // 1. Base URL 规范化（默认 / 带 /v1 / 完整路径 / 空白回退默认模型）
    let cfgDefault = DeepSeekEnrichmentConfiguration(apiKey: " sk-test ", baseURL: "https://api.deepseek.com", model: "  ")
    #expect(cfgDefault.apiKey == "sk-test")
    #expect(cfgDefault.model == "deepseek-chat")
    #expect(cfgDefault.chatCompletionsURL?.absoluteString == "https://api.deepseek.com/v1/chat/completions")

    let cfgV1 = DeepSeekEnrichmentConfiguration(apiKey: "sk-test", baseURL: "https://api.deepseek.com/v1/", model: "deepseek-reasoner")
    #expect(cfgV1.chatCompletionsURL?.absoluteString == "https://api.deepseek.com/v1/chat/completions")
    #expect(cfgV1.model == "deepseek-reasoner")

    let cfgFull = DeepSeekEnrichmentConfiguration(apiKey: "sk-test", baseURL: "https://proxy.example.com/v1/chat/completions")
    #expect(cfgFull.chatCompletionsURL?.absoluteString == "https://proxy.example.com/v1/chat/completions")

    let cfgNoScheme = DeepSeekEnrichmentConfiguration(apiKey: "sk-test", baseURL: "api.deepseek.com")
    #expect(cfgNoScheme.chatCompletionsURL?.absoluteString == "https://api.deepseek.com/v1/chat/completions")

    let cfgInvalid = DeepSeekEnrichmentConfiguration(apiKey: "sk-test", baseURL: "ftp://api.deepseek.com")
    #expect(cfgInvalid.chatCompletionsURL == nil, "Unsupported scheme should yield nil endpoint")

    // 2. 缺少 API Key 时精准抛出 missingAPIKey
    let emptyProvider = DeepSeekEnrichmentProvider(
      configuration: DeepSeekEnrichmentConfiguration(apiKey: "   "),
      session: makeMockDeepSeekSession()
    )
    do {
      _ = try await emptyProvider.enrich(word: "Free Spaced Repetition Scheduler", surfaceForm: "Free Spaced Repetition Scheduler", contextSentence: nil)
      Issue.record("Expected missingAPIKey error when API key is empty")
    } catch VocabularyEnrichmentError.missingAPIKey {
      // expected
    }

    // 3. 正常结构化 JSON 响应（含短语术语解释、词构拆解、例句）+ 验证请求头与路径
    let session = makeMockDeepSeekSession()
    let provider = DeepSeekEnrichmentProvider(
      configuration: DeepSeekEnrichmentConfiguration(apiKey: "sk-live-123", baseURL: "https://api.deepseek.com", model: "deepseek-chat"),
      session: session
    )

    MockDeepSeekURLProtocol.handler = { request in
      #expect(request.url?.absoluteString == "https://api.deepseek.com/v1/chat/completions")
      #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer sk-live-123")
      #expect(request.httpMethod == "POST")
      let innerJSON = """
      {"contextualMeaning":"自由间隔重复调度器（FSRS）。一种基于记忆稳定性与难度的现代开源间隔重复算法。","morphologyBreakdown":"Free（自由/开源）+ Spaced Repetition（间隔重复）+ Scheduler（调度器）","supplementaryExamples":["Anki adopted the Free Spaced Repetition Scheduler to optimize review intervals."]}
      """
      let envelope: [String: Any] = [
        "choices": [
          ["message": ["content": innerJSON]]
        ]
      ]
      let data = try JSONSerialization.data(withJSONObject: envelope)
      let resp = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
      return (resp, data)
    }

    let enriched = try await provider.enrich(
      word: "Free Spaced Repetition Scheduler",
      surfaceForm: "Free Spaced Repetition Scheduler",
      contextSentence: "FSRS stands for Free Spaced Repetition Scheduler."
    )
    #expect(enriched.providerName == "DeepSeek AI")
    #expect(enriched.contextualMeaning.contains("自由间隔重复调度器"))
    #expect(enriched.morphologyBreakdown?.contains("Scheduler") == true)
    #expect(enriched.supplementaryExamples.count == 1)

    // 4. 兼容被 ```json ... ``` 包裹的返回内容
    MockDeepSeekURLProtocol.handler = { request in
      let fenced = """
      ```json
      {
        "contextualMeaning": "持久存储；在系统重启或断电后仍保留数据的存储方式。",
        "morphologyBreakdown": "persistent（持久的）+ storage（存储）",
        "supplementaryExamples": []
      }
      ```
      """
      let envelope: [String: Any] = ["choices": [["message": ["content": fenced]]]]
      let data = try JSONSerialization.data(withJSONObject: envelope)
      let resp = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
      return (resp, data)
    }
    let fencedResult = try await provider.enrich(word: "persistent storage", surfaceForm: "persistent storage", contextSentence: nil)
    #expect(fencedResult.contextualMeaning.contains("持久存储"))
    #expect(fencedResult.supplementaryExamples.count == 0)

    // JSON 模式可能返回全空格，模型也可能在生成完整对象前达到输出上限。
    for (finishReason, firstContent) in [("stop", "   "), ("length", #"{"contextualMeaning":"#)] {
      var attempts = 0
      MockDeepSeekURLProtocol.handler = { request in
        attempts += 1
        let content = attempts == 1
          ? firstContent
          : #"{"contextualMeaning":"仅凭拼写无法确认此词的含义。","supplementaryExamples":[]}"#
        let envelope: [String: Any] = [
          "choices": [["finish_reason": attempts == 1 ? finishReason : "stop", "message": ["content": content]]]
        ]
        let data = try JSONSerialization.data(withJSONObject: envelope)
        let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
        return (response, data)
      }
      let result = try await provider.enrich(word: "tinycast", surfaceForm: "tinycast", contextSentence: nil)
      #expect(result.contextualMeaning == "仅凭拼写无法确认此词的含义。")
      #expect(attempts == 2)
    }

    var blankAttempts = 0
    MockDeepSeekURLProtocol.handler = { request in
      blankAttempts += 1
      let data = Data(#"{"choices":[{"finish_reason":"stop","message":{"content":"  "}}]}"#.utf8)
      let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
      return (response, data)
    }
    do {
      _ = try await provider.enrich(word: "tinycast", surfaceForm: "tinycast", contextSentence: nil)
      Issue.record("Expected empty response after one retry")
    } catch VocabularyEnrichmentError.emptyResponse {
      #expect(blankAttempts == 2)
    }

    // 5. HTTP 错误码映射（401 / 402 / 429）
    for (code, expectedKeyword) in [(401, "401"), (402, "余额不足"), (429, "频繁")] {
      MockDeepSeekURLProtocol.handler = { request in
        let errData = Data(#"{"error":{"message":"mock error"}}"#.utf8)
        let resp = HTTPURLResponse(url: request.url!, statusCode: code, httpVersion: nil, headerFields: nil)!
        return (resp, errData)
      }
      do {
        _ = try await provider.enrich(word: "test", surfaceForm: "test", contextSentence: nil)
        Issue.record("Expected HTTP \(code) error")
      } catch let err as VocabularyEnrichmentError {
        let desc = err.localizedDescription
        #expect(desc.contains(expectedKeyword), "HTTP \(code) message '\(desc)' should contain '\(expectedKeyword)'")
      }
    }

    // 6. testConnection() 连通性测试
    MockDeepSeekURLProtocol.handler = { request in
      let envelope: [String: Any] = ["choices": [["message": ["content": "OK"]]]]
      let data = try JSONSerialization.data(withJSONObject: envelope)
      let resp = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
      return (resp, data)
    }
    let pingReply = try await provider.testConnection()
    #expect(pingReply == "OK")

    // 7. TLS 错误不重试并附带主机诊断提示
    var tlsAttempts = 0
    MockDeepSeekURLProtocol.handler = { _ in
      tlsAttempts += 1
      throw URLError(.secureConnectionFailed)
    }
    do {
      _ = try await provider.testConnection()
      Issue.record("Expected TLS error")
    } catch let err as VocabularyEnrichmentError {
      #expect(tlsAttempts == 1)
      let desc = err.localizedDescription
      #expect(desc.contains("api.deepseek.com"), "TLS error '\(desc)' should include host name")
    }

    // 8. 对话拆词与逐词解释（非整段直接翻译）
    let dialogue = """
    Alice: Did you negotiate the contract?
    Bob: We reached a compromise after an intense discussion.
    """
    let extractedFromDialogue = CaptureFilterPipeline.extractDialogueWords(from: dialogue)
    let extractedWordKeys = Set(extractedFromDialogue.map { ($0.lemma ?? $0.normalizedWord).lowercased() })
    #expect(!extractedWordKeys.contains("alice"), "Should strip speaker prefix Alice:")
    #expect(!extractedWordKeys.contains("bob"), "Should strip speaker prefix Bob:")
    #expect(extractedWordKeys.contains("negotiate"), "Should extract negotiate")
    #expect(extractedWordKeys.contains("compromise"), "Should extract compromise")
    if let compromiseItem = extractedFromDialogue.first(where: { ($0.lemma ?? $0.normalizedWord).lowercased() == "compromise" }) {
      #expect(compromiseItem.contextSentence == "We reached a compromise after an intense discussion.")
    }

    MockDeepSeekURLProtocol.handler = { request in
      let innerJSON = """
      {
        "topicSummary": "商务合同谈判",
        "words": [
          {
            "word": "negotiate",
            "surfaceForm": "negotiate",
            "phonetic": "nɪˈɡəʊʃieɪt",
            "partOfSpeech": "v.",
            "meaning": "谈判，协商达成协议",
            "usageNote": "常见搭配: negotiate a contract",
            "contextSentence": "Did you negotiate the contract?"
          },
          {
            "word": "compromise",
            "surfaceForm": "compromise",
            "phonetic": "ˈkɒmprəmaɪz",
            "partOfSpeech": "n.",
            "meaning": "妥协，折中方案",
            "usageNote": "常见搭配: reach a compromise",
            "contextSentence": "We reached a compromise after an intense discussion."
          }
        ]
      }
      """
      let envelope: [String: Any] = ["choices": [["message": ["content": innerJSON]]]]
      let data = try JSONSerialization.data(withJSONObject: envelope)
      let resp = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
      return (resp, data)
    }
    let dialogueAI = try await provider.extractAndExplainWords(from: dialogue)
    #expect(dialogueAI.topicSummary == "商务合同谈判")
    #expect(dialogueAI.words.count == 2)
    #expect(dialogueAI.words.first?.word == "negotiate")

    MockDeepSeekURLProtocol.handler = nil
  }

  @Test func deepSeekBaseURLSchemePolicy() {
    // https 允许任意主机；明文 http 只允许本地开发地址；其他 scheme 一律拒绝。
    let remoteCleartext = DeepSeekEnrichmentConfiguration(
      apiKey: "sk-test", baseURL: "http://api.deepseek.com", model: "deepseek-chat"
    )
    #expect(remoteCleartext.chatCompletionsURL == nil, "Remote http endpoint should be rejected")

    let localhost = DeepSeekEnrichmentConfiguration(
      apiKey: "sk-test", baseURL: "http://localhost:8080/v1", model: "deepseek-chat"
    )
    #expect(localhost.chatCompletionsURL?.absoluteString == "http://localhost:8080/v1/chat/completions")

    let loopbackIPv4 = DeepSeekEnrichmentConfiguration(
      apiKey: "sk-test", baseURL: "http://127.0.0.1:11434/v1", model: "deepseek-chat"
    )
    #expect(loopbackIPv4.chatCompletionsURL?.absoluteString == "http://127.0.0.1:11434/v1/chat/completions")

    let loopbackIPv6 = DeepSeekEnrichmentConfiguration(
      apiKey: "sk-test", baseURL: "http://[::1]:8080/v1", model: "deepseek-chat"
    )
    #expect(loopbackIPv6.chatCompletionsURL?.absoluteString == "http://[::1]:8080/v1/chat/completions")

    let remoteHTTPS = DeepSeekEnrichmentConfiguration(
      apiKey: "sk-test", baseURL: "https://api.deepseek.com", model: "deepseek-chat"
    )
    #expect(remoteHTTPS.chatCompletionsURL?.absoluteString == "https://api.deepseek.com/v1/chat/completions")

    let unsupportedScheme = DeepSeekEnrichmentConfiguration(
      apiKey: "sk-test", baseURL: "ftp://api.deepseek.com", model: "deepseek-chat"
    )
    #expect(unsupportedScheme.chatCompletionsURL == nil, "Unsupported scheme should yield nil endpoint")
  }

  @Test func retryAfterAndSharedAttemptBudget() async throws {
    let session = makeMockDeepSeekSession()
    let delays = RetryDelayRecorder()
    let provider = DeepSeekEnrichmentProvider(
      configuration: DeepSeekEnrichmentConfiguration(apiKey: "sk-test", baseURL: "https://api.deepseek.com"),
      session: session,
      sleepForRetry: { duration in delays.values.append(duration) }
    )

    // 429 后按 Retry-After 等待，再以结构化解析重试成功；总请求数不超过共享预算。
    var attempts = 0
    MockDeepSeekURLProtocol.handler = { request in
      attempts += 1
      if attempts == 1 {
        let response = HTTPURLResponse(
          url: request.url!, statusCode: 429, httpVersion: nil, headerFields: ["Retry-After": "2"]
        )!
        return (response, Data(#"{"error":{"message":"slow down"}}"#.utf8))
      }
      let content = attempts == 2 ? "   " : #"{"contextualMeaning":"限速后恢复","supplementaryExamples":[]}"#
      let data = try JSONSerialization.data(withJSONObject: [
        "choices": [["finish_reason": "stop", "message": ["content": content]]]
      ])
      return (HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!, data)
    }
    let result = try await provider.enrich(word: "rate", surfaceForm: "rate", contextSentence: nil)
    #expect(result.contextualMeaning == "限速后恢复")
    #expect(attempts == 3)
    #expect(delays.values == [.seconds(2)])

    // 两轮重试都耗尽后停在共享预算上限，不再发起第四次请求。
    attempts = 0
    MockDeepSeekURLProtocol.handler = { request in
      attempts += 1
      let data = try JSONSerialization.data(withJSONObject: [
        "choices": [["finish_reason": "stop", "message": ["content": "  "]]]
      ])
      return (HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!, data)
    }
    do {
      _ = try await provider.enrich(word: "rate", surfaceForm: "rate", contextSentence: nil)
      Issue.record("Expected emptyResponse after the shared budget is exhausted")
    } catch VocabularyEnrichmentError.emptyResponse {
      #expect(attempts == 2)
    }
    MockDeepSeekURLProtocol.handler = nil
  }

  @Test func cancellationDuringBackoffIsNotWrappedAsNetworkError() async throws {
    final class TaskHolder: @unchecked Sendable { var task: Task<EnrichedVocabularyResult, Error>? }
    let holder = TaskHolder()
    let session = makeMockDeepSeekSession()
    let provider = DeepSeekEnrichmentProvider(
      configuration: DeepSeekEnrichmentConfiguration(apiKey: "sk-test", baseURL: "https://api.deepseek.com"),
      session: session,
      sleepForRetry: { _ in
        holder.task?.cancel()
        try Task.checkCancellation()
      }
    )
    MockDeepSeekURLProtocol.handler = { request in
      let response = HTTPURLResponse(url: request.url!, statusCode: 429, httpVersion: nil, headerFields: nil)!
      return (response, Data(#"{"error":{"message":"slow down"}}"#.utf8))
    }
    let task = Task<EnrichedVocabularyResult, Error> {
      try await provider.enrich(word: "cancel", surfaceForm: "cancel", contextSentence: nil)
    }
    holder.task = task
    do {
      _ = try await task.value
      Issue.record("Expected cancellation during retry backoff")
    } catch is CancellationError {
      // expected: cancellation is distinct from httpError/networkError
    }
    MockDeepSeekURLProtocol.handler = nil
  }
}
