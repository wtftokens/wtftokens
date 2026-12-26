import Foundation

private final class Stub: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        precondition(request.httpMethod == "HEAD")
        let url = request.url!
        guard let code = Int(url.lastPathComponent) else {
            client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet))
            return
        }
        let response = HTTPURLResponse(url: url, statusCode: code, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocolDidFinishLoading(self)
    }
}

@main enum FeedTests {
    static func main() async {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [Stub.self]
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }
        for (path, expected) in ["404": FeedStatus.unpublished, "200": .available,
                                 "403": .unreachable, "500": .unreachable, "offline": .unreachable] {
            let result = await FeedStatus.probe(URL(string: "https://example.invalid/" + path), session: session)
            precondition(result == expected)
        }
        precondition(FeedStatus.unpublished.message(version: "0.1.0-beta.8")!.contains("Beta 8"))
        precondition(FeedStatus.unpublished.message(version: "1.0")!.contains("wtftokens 1.0"))
        precondition(FeedStatus.available.message(version: "1.0") == nil)
        precondition(FeedStatus.unreachable.message(version: "1.0")!.contains("try again"))
        print("Feed checks passed")
    }
}
