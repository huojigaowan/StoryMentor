import Foundation

/// Shared transport policy for provider requests.
///
/// This layer deliberately owns only HTTP mechanics. Provider-specific payload
/// decoding and domain errors remain in the provider clients.
nonisolated struct AIHTTPResponse: Sendable {
    let data: Data
    let statusCode: Int
    let headers: [String: String]
    let recordID: UUID?

    init(data: Data, statusCode: Int, headers: [String: String], recordID: UUID? = nil) {
        self.data = data; self.statusCode = statusCode; self.headers = headers; self.recordID = recordID
    }

    var retryAfter: String? {
        headers.first { key, _ in
            key.caseInsensitiveCompare("Retry-After") == .orderedSame
        }?.value
    }
}

nonisolated struct AIHTTPAttemptResult: Sendable {
    let recordID: UUID?
    let statusCode: Int?
    let durationSeconds: Double
    let errorReason: String?
}

nonisolated enum AIRequestPolicy {
    static let maxAttempts = 3
    private static let baseDelayNanoseconds: UInt64 = 500_000_000
    private static let maximumDelayNanoseconds: UInt64 = 8_000_000_000

    static func perform(
        _ request: URLRequest,
        session: URLSession = .shared,
        retryNetworkErrors: Bool = false,
        retryHTTPStatuses: Bool = true,
        onAttempt: (@Sendable () async throws -> UUID?)? = nil,
        onAttemptResult: (@Sendable (AIHTTPAttemptResult) async -> Void)? = nil
    ) async throws -> AIHTTPResponse {
        try await perform(request, retryNetworkErrors: retryNetworkErrors, retryHTTPStatuses: retryHTTPStatuses, onAttempt: onAttempt, onAttemptResult: onAttemptResult) {
            try await session.data(for: request)
        }
    }

    /// Injectable transport seam used by deterministic Debug invariants. The
    /// app's production call path above still uses URLSession unchanged.
    static func perform(
        _ request: URLRequest,
        retryNetworkErrors: Bool = false,
        retryHTTPStatuses: Bool = true,
        onAttempt: (@Sendable () async throws -> UUID?)? = nil,
        onAttemptResult: (@Sendable (AIHTTPAttemptResult) async -> Void)? = nil,
        operation: @escaping @Sendable () async throws -> (Data, URLResponse)
    ) async throws -> AIHTTPResponse {
        for attempt in 0..<maxAttempts {
            try Task.checkCancellation()
            let recordID = try await onAttempt?()
            let data: Data
            let response: URLResponse
            let startedAt = Date()
            do {
                (data, response) = try await operation()
            } catch is CancellationError {
                await onAttemptResult?(AIHTTPAttemptResult(recordID: recordID, statusCode: nil, durationSeconds: Date().timeIntervalSince(startedAt), errorReason: "cancelled"))
                throw CancellationError()
            } catch let error as URLError where error.code == .cancelled {
                await onAttemptResult?(AIHTTPAttemptResult(recordID: recordID, statusCode: nil, durationSeconds: Date().timeIntervalSince(startedAt), errorReason: "cancelled"))
                throw CancellationError()
            } catch let error as URLError where retryNetworkErrors && isTransient(error) && attempt + 1 < maxAttempts {
                await onAttemptResult?(AIHTTPAttemptResult(recordID: recordID, statusCode: nil, durationSeconds: Date().timeIntervalSince(startedAt), errorReason: error.code.rawValue.description))
                try await Task.sleep(nanoseconds: delayNanoseconds(attempt: attempt, retryAfter: nil))
                continue
            } catch {
                await onAttemptResult?(AIHTTPAttemptResult(recordID: recordID, statusCode: nil, durationSeconds: Date().timeIntervalSince(startedAt), errorReason: error.localizedDescription))
                // Network failures are intentionally not retried here. A
                // caller can decide whether a particular operation is safe to
                // retry; status-based retries below are idempotency-neutral.
                throw error
            }

            guard let http = response as? HTTPURLResponse else {
                return AIHTTPResponse(data: data, statusCode: -1, headers: [:], recordID: recordID)
            }

            let headers = http.allHeaderFields.reduce(into: [String: String]()) { result, item in
                guard let key = item.key as? String else { return }
                result[key] = String(describing: item.value)
            }
            let result = AIHTTPResponse(
                data: data,
                statusCode: http.statusCode,
                headers: headers,
                recordID: recordID
            )
            if retryHTTPStatuses && isRetryable(statusCode: http.statusCode) {
                await onAttemptResult?(AIHTTPAttemptResult(recordID: recordID, statusCode: http.statusCode, durationSeconds: Date().timeIntervalSince(startedAt), errorReason: "retryable-http"))
            }

            guard retryHTTPStatuses && isRetryable(statusCode: http.statusCode), attempt + 1 < maxAttempts else {
                return result
            }

            let delay = delayNanoseconds(
                attempt: attempt,
                retryAfter: result.retryAfter
            )
            try await Task.sleep(nanoseconds: delay)
        }

        // The loop always returns or throws; keep a defensive failure for
        // future changes to maxAttempts.
        throw URLError(.cannotLoadFromNetwork)
    }

    static func isRetryable(statusCode: Int) -> Bool {
        statusCode == 408 || statusCode == 429 || (500...599).contains(statusCode)
    }

    private static func isTransient(_ error: URLError) -> Bool {
        [.timedOut, .cannotConnectToHost, .networkConnectionLost, .notConnectedToInternet,
         .dnsLookupFailed, .cannotFindHost].contains(error.code)
    }

    /// Extract a bounded, redacted provider error without surfacing a full
    /// response body (which can contain prompts, credentials, or diagnostics).
    static func sanitizedErrorMessage(
        data: Data,
        statusCode: Int,
        maximumCharacters: Int = 1_024
    ) -> String {
        let fallback = "HTTP \(statusCode)"
        let limit = max(1, maximumCharacters)
        let raw = String(data: data, encoding: .utf8) ?? ""
        let candidate = jsonMessage(in: data) ?? raw
        // Bound work before applying regular expressions to an untrusted body.
        let boundedCandidate = String(candidate.prefix(limit * 4))
        let cleaned = redact(boundedCandidate)
            .components(separatedBy: .controlCharacters)
            .joined(separator: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return fallback }
        return String(cleaned.prefix(limit))
    }

    static func delayNanoseconds(
        attempt: Int,
        retryAfter: String?
    ) -> UInt64 {
        if let retryAfter,
           let seconds = Double(retryAfter.trimmingCharacters(in: .whitespacesAndNewlines)),
           seconds.isFinite,
           seconds >= 0 {
            // Clamp before conversion so a malformed enormous Retry-After
            // value cannot trap UInt64. Provider-directed waits get a larger
            // bound than ordinary exponential backoff.
            return UInt64(min(120, seconds) * 1_000_000_000)
        }
        if let retryAfter,
           let retryAfterDate = httpDate(retryAfter),
           retryAfterDate.timeIntervalSinceNow > 0 {
            return UInt64(min(120, max(0, retryAfterDate.timeIntervalSinceNow)) * 1_000_000_000)
        }

        let exponent = min(attempt, 4)
        let exponential = baseDelayNanoseconds << UInt64(exponent)
        return min(maximumDelayNanoseconds, exponential)
    }

    private static func httpDate(_ value: String) -> Date? {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "EEE',' dd MMM yyyy HH':'mm':'ss z"
        return formatter.date(from: value.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    private static func jsonMessage(in data: Data) -> String? {
        guard let object = try? JSONSerialization.jsonObject(with: data) else {
            return nil
        }
        if let root = object as? [String: Any] {
            if let message = root["message"] as? String { return message }
            if let error = root["error"] as? String { return error }
            if let error = root["error"] as? [String: Any],
               let message = error["message"] as? String {
                return message
            }
        }
        return nil
    }

    private static func redact(_ text: String) -> String {
        var result = text
        let patterns = [
            "(?i)bearer\\s+[A-Za-z0-9._~+/=-]+",
            "(?i)(api[-_ ]?key|access[-_ ]?token|authorization)\\s*[:=]\\s*[^,;\\s}\\]]+",
            "(?i)sk-[A-Za-z0-9_-]+"
        ]
        for pattern in patterns {
            guard let expression = try? NSRegularExpression(pattern: pattern) else { continue }
            let range = NSRange(result.startIndex..., in: result)
            result = expression.stringByReplacingMatches(
                in: result,
                range: range,
                withTemplate: "[REDACTED]"
            )
        }
        return result
    }
}
