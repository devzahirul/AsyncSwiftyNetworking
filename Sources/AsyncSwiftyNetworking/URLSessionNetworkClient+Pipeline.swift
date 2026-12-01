import Foundation

// MARK: - Request Pipeline

// The steps `perform` runs, kept in an extension so the class body stays readable.
// They are internal (not private) only because they live in a separate file from the class.
extension URLSessionNetworkClient {

    /// Runs the request interceptors in order.
    func applyRequestInterceptors(to request: URLRequest) async throws -> URLRequest {
        var interceptedRequest = request
        for interceptor in requestInterceptors {
            interceptedRequest = try await interceptor.intercept(interceptedRequest)
        }
        return interceptedRequest
    }

    /// Headers the client uses to pass per-request settings to interceptors.
    static let internalHeaderNames = [
        LoggingInterceptor.loggingEnabledHeader,
        LoggingInterceptor.logLevelHeader,
        AuthInterceptor.skipAuthenticationHeader,
        RefreshTokenInterceptor.refreshRetryHeader,
        RefreshTokenInterceptor.sessionHeader
    ]

    /// A copy of `request` without the client's internal headers.
    static func removingInternalHeaders(from request: URLRequest) -> URLRequest {
        var outgoing = request
        for name in internalHeaderNames {
            outgoing.setValue(nil, forHTTPHeaderField: name)
        }
        return outgoing
    }

    /// Sends the request and maps transport errors to `NetworkError`.
    func transmit(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let data: Data
        let response: URLResponse

        do {
            (data, response) = try await session.data(for: request)
        } catch is CancellationError {
            throw CancellationError()
        } catch let urlError as URLError where urlError.code == .cancelled && Task.isCancelled {
            // URLSession reports task cancellation as URLError(.cancelled). Surface it as the
            // CancellationError Swift concurrency code expects, not as a network failure.
            throw CancellationError()
        } catch let urlError as URLError {
            // Callers get the NetworkError; the retry logic also needs the code it came from,
            // which NetworkError.from(_:) can't keep (most codes become `.underlying`).
            throw RetryableFailure(error: NetworkError.from(urlError), transportCode: urlError.code)
        } catch {
            throw NetworkError.underlying(error.localizedDescription)
        }

        guard let httpResponse = response as? HTTPURLResponse else {
            throw NetworkError.unknown
        }
        return (data, httpResponse)
    }

    /// Runs the response interceptors in order.
    /// `RefreshTokenError.tokenRefreshed` propagates so `perform` can retry the request.
    func applyResponseInterceptors(
        to data: Data,
        response: HTTPURLResponse,
        request: URLRequest
    ) async throws -> Data {
        var interceptedData = data
        for interceptor in responseInterceptors {
            interceptedData = try await interceptor.intercept(response, data: interceptedData, for: request)
        }
        return interceptedData
    }

    /// Throws the matching `NetworkError` for a status code outside 200...299.
    func validateStatus(of response: HTTPURLResponse, data: Data) throws {
        switch response.statusCode {
        case 200...299:
            return
        case 401:
            throw NetworkError.unauthorized
        case 404:
            throw NetworkError.notFound
        case 429:
            let retryAfter = RetryPolicy.retryAfterInterval(from: response.value(forHTTPHeaderField: "Retry-After"))
            throw NetworkError.rateLimited(retryAfter: retryAfter)
        default:
            // Try to parse error message from response body
            let errorMessage = (try? decoder.decode(APIErrorResponse.self, from: data))?.combinedMessage
            let error = NetworkError.serverError(statusCode: response.statusCode, message: errorMessage, data: data)
            // RFC 9110: a 503 can say when to try again, like a 429.
            if response.statusCode == 503,
               let retryAfter = RetryPolicy.retryAfterInterval(from: response.value(forHTTPHeaderField: "Retry-After")) {
                throw RetryableFailure(error: error, retryAfter: retryAfter)
            }
            throw error
        }
    }

    /// Decodes the response body. `RawDataResponse` gets the raw bytes, and `VoidResponse`
    /// skips decoding so empty bodies (such as `204 No Content`) succeed.
    func decode<T: HTTPResponseDecodable>(_ data: Data, response: HTTPURLResponse) throws -> T {
        if T.self == VoidResponse.self,
           let empty = VoidResponse(statusCode: response.statusCode) as? T {
            return empty
        }
        if T.self == RawDataResponse.self,
           let raw = RawDataResponse(data: data, statusCode: response.statusCode) as? T {
            return raw
        }
        do {
            var decodedResponse = try decoder.decode(T.self, from: data)
            decodedResponse.statusCode = response.statusCode
            return decodedResponse
        } catch {
            throw NetworkError.decodingError(error.localizedDescription)
        }
    }
}
