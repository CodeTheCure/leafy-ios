import Foundation

/// Reads server answers up to a size limit. A full page of the largest records would be over a
/// gigabyte, and iOS ends an app that holds that much. A longer answer is dropped partway and
/// reported as HTTP 413, which the Supabase library doesn't retry.
enum SyncBoundedFetch {
    static let tooLargeStatus = 413

    static func data(for request: URLRequest, limit: Int, session: URLSession = .shared) async throws -> (Data, URLResponse) {
        let (bytes, response) = try await session.bytes(for: request)
        let refused = (response as? HTTPURLResponse)?.statusCode == tooLargeStatus
        guard !refused, response.expectedContentLength <= Int64(limit) else {
            bytes.task.cancel()
            return tooLarge(request)
        }
        var data = Data()
        data.reserveCapacity(max(0, Int(response.expectedContentLength)))
        for try await byte in bytes {
            guard data.count < limit else {
                bytes.task.cancel()
                return tooLarge(request)
            }
            data.append(byte)
        }
        return (data, response)
    }

    /// Always without a body, so the library reports the status instead of the server's own words.
    static func tooLarge(_ request: URLRequest) -> (Data, URLResponse) {
        let url = request.url ?? URL(fileURLWithPath: "/")
        let response = HTTPURLResponse(url: url, statusCode: tooLargeStatus, httpVersion: nil, headerFields: nil)
        return (Data(), response ?? URLResponse(url: url, mimeType: nil, expectedContentLength: 0, textEncodingName: nil))
    }
}
