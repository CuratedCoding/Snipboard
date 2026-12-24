#if arch(x86_64) || MODEL_AI
import AppKit

/// An optional server that makes new pictures for the AI box ("add a picture of a lighthouse"). Anything with
/// OpenAI's images/generations address works.
struct PictureServer: Codable, Equatable {
    var endpoint = ""
    var model = ""
    var hasKey = false

    static let keyID = "pictures"
    var key: String { get throws { hasKey ? try AIKeys.read(Self.keyID) : "" } }

    init() {}
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        endpoint = (try? c.decode(String.self, forKey: .endpoint)) ?? ""
        model = (try? c.decode(String.self, forKey: .model)) ?? ""
        hasKey = (try? c.decode(Bool.self, forKey: .hasKey)) ?? false
    }

    func request(_ subject: String, key: String, plain: Bool) throws -> URLRequest {
        guard let url = URL(string: endpoint + "/images/generations") else { throw AIFailure("The picture server's address isn't valid.") }
        var r = AIRules.authorized(url, key: key)
        r.httpMethod = "POST"
        r.timeoutInterval = 600
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        var body: JSONObject = ["prompt": subject, "n": 1]
        if !model.isEmpty { body["model"] = model }
        if !plain { body["response_format"] = "b64_json"; body["size"] = "512x512" }
        r.httpBody = try JSONSerialization.data(withJSONObject: body, options: [.sortedKeys])
        return r
    }

    /// The picture in a reply: the picture itself, or the address it can be fetched from.
    static func read(_ data: Data) -> (picture: Data?, address: URL?) {
        let first = ((try? JSONSerialization.jsonObject(with: data)) as? JSONObject)?["data"] as? [JSONObject]
        if var b = first?.first?["b64_json"] as? String {
            if b.hasPrefix("data:"), let comma = b.firstIndex(of: ",") { b = String(b[b.index(after: comma)...]) }
            return (Data(base64Encoded: b, options: .ignoreUnknownCharacters), nil)
        }
        let u = (first?.first?["url"] as? String).flatMap(URL.init(string:))
        return (nil, ["http", "https"].contains(u?.scheme?.lowercased() ?? "") ? u : nil)
    }

    func draw(_ subject: String, key: String) async throws -> NSImage {
        let session = URLSession(configuration: .ephemeral)
        defer { session.finishTasksAndInvalidate() }
        func send(_ r: URLRequest) async throws -> (Data, Int) {
            do {
                let (d, resp) = try await session.data(for: r)
                return (d, (resp as? HTTPURLResponse)?.statusCode ?? 0)
            } catch {
                if Task.isCancelled { throw CancellationError() }
                throw AIFailure("The picture server at \(AIRules.host(endpoint)) couldn't be reached (\(error.localizedDescription)).")
            }
        }
        var (d, status) = try await send(request(subject, key: key, plain: false))
        // Some services refuse the size or the form of the reply: ask again with neither.
        if status == 400 || status == 422 { (d, status) = try await send(request(subject, key: key, plain: true)) }
        guard (200..<300).contains(status) else {
            if status == 401 || status == 403 { throw AIFailure("The picture server wants an API key, or refused the one it got.") }
            if status == 404 { throw AIFailure("The server at \(AIRules.host(endpoint)) doesn't make pictures at this address, or doesn't have the model.") }
            let said = String(decoding: d.prefix(200), as: UTF8.self).replacingOccurrences(of: "\n", with: " ")
            throw AIFailure("The picture server answered with error \(status)" + (said.isEmpty ? "." : ": \(said)"))
        }
        let r = Self.read(d)
        var png = r.picture
        if let u = r.address { png = try await send(URLRequest(url: u)).0 }     // without the key: it may be another server
        guard let png, png.count < 40_000_000, let rep = NSBitmapImageRep(data: png), rep.pixelsWide > 0, rep.pixelsHigh > 0 else {
            throw AIFailure("The picture server's reply had no picture in it.")
        }
        // Shown at most 400 points wide on a tile and where it's pasted.
        let k = min(1, 400 / CGFloat(max(rep.pixelsWide, rep.pixelsHigh)))
        rep.size = NSSize(width: CGFloat(rep.pixelsWide) * k, height: CGFloat(rep.pixelsHigh) * k)
        let img = NSImage(size: rep.size)
        img.addRepresentation(rep)
        return img
    }
}
#endif
