import Foundation
import Testing
@testable import StoryMentor

struct AIRequestPolicyTests {
    @Test func importedAnalysisCanDisableHTTPRetries() async throws {
        let request = URLRequest(url: URL(string: "https://example.test/v1/chat/completions")!)
        let response429 = try #require(HTTPURLResponse(
            url: request.url!, statusCode: 429, httpVersion: nil,
            headerFields: ["Retry-After": "0"]
        ))
        let response502 = try #require(HTTPURLResponse(
            url: request.url!, statusCode: 502, httpVersion: nil,
            headerFields: ["Retry-After": "0"]
        ))

        let attempts429 = AttemptCounter()
        let result429 = try await AIRequestPolicy.perform(
            request, retryHTTPStatuses: false
        ) {
            await attempts429.increment()
            return (Data(), response429)
        }
        #expect(result429.statusCode == 429)
        let count429 = await attempts429.value
        #expect(count429 == 1)

        let attempts502 = AttemptCounter()
        let result502 = try await AIRequestPolicy.perform(
            request, retryHTTPStatuses: false
        ) {
            await attempts502.increment()
            return (Data(), response502)
        }
        #expect(result502.statusCode == 502)
        let count502 = await attempts502.value
        #expect(count502 == 1)
    }

    @Test func HTTPRetriesRemainEnabledByDefault() async throws {
        let request = URLRequest(url: URL(string: "https://example.test/v1/chat/completions")!)
        let response = try #require(HTTPURLResponse(
            url: request.url!, statusCode: 502, httpVersion: nil,
            headerFields: ["Retry-After": "0"]
        ))
        let attempts = AttemptCounter()
        let result = try await AIRequestPolicy.perform(request) {
            await attempts.increment()
            return (Data(), response)
        }
        #expect(result.statusCode == 502)
        let count = await attempts.value
        #expect(count == AIRequestPolicy.maxAttempts)
    }
}

private actor AttemptCounter {
    private(set) var value = 0

    func increment() {
        value += 1
    }
}
