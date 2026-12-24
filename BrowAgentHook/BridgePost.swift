import Foundation

enum BridgePost {
    /// Posts one hook event and returns what Brow answers for the agent.
    static func sendEvent(
        source: String, payload: [String: Any], context: HookRuntimeContext, timeout: TimeInterval
    ) -> Data? {
        var envelope: [String: Any] = ["source": source, "payload": payload]
        if let data = try? JSONEncoder().encode(context), let object = try? JSONSerialization.jsonObject(with: data) {
            envelope["context"] = object
        }
        let response = post(envelope, to: "/event", timeout: timeout)
        return response?.isEmpty == false ? response : nil
    }

    /// The body of a successful answer, nil if Brow is not there or refused.
    @discardableResult
    static func post(_ body: [String: Any], to path: String, timeout: TimeInterval) -> Data? {
        guard let data = try? JSONSerialization.data(withJSONObject: body) else { return nil }
        var request = URLRequest(url: URL(string: "http://127.0.0.1:\(port)\(path)")!)
        request.httpMethod = "POST"
        request.httpBody = data
        request.timeoutInterval = timeout
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")

        let done = DispatchSemaphore(value: 0)
        var result: Data?
        URLSession.shared.dataTask(with: request) { data, response, _ in
            if (response as? HTTPURLResponse)?.statusCode == 200 { result = data ?? Data() }
            done.signal()
        }.resume()
        _ = done.wait(timeout: .now() + timeout + 2)
        return result
    }

    /// Only a development build listens elsewhere.
    private static var port: Int {
        ProcessInfo.processInfo.environment["BROW_PORT"].flatMap(Int.init) ?? 21064
    }
}
