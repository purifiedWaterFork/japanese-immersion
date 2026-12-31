import Foundation

struct CaptionTrack: Sendable {
    let url: URL
    let automatic: Bool
    let userAgent: String
}

/// Japanese caption tracks with their provenance. Translated tracks are never used.
enum YouTubeCaptions {
    private static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        config.urlCache = nil
        config.timeoutIntervalForRequest = 15
        return URLSession(configuration: config)
    }()

    static func parseTracks(_ root: ObjectMap, userAgent: String) -> [CaptionTrack] {
        guard let tracks = FeedParser.first("captionTracks", in: root["captions"]) as? [ObjectMap] else { return [] }
        return tracks.compactMap { track in
            guard let code = track["languageCode"] as? String,
                  code == "ja" || code.hasPrefix("ja-"),
                  let raw = track["baseUrl"] as? String,
                  var url = URLComponents(string: raw),
                  url.scheme == "https", ["www.youtube.com", "youtube.com"].contains(url.host ?? ""),
                  url.path == "/api/timedtext", url.user == nil, url.password == nil, url.port == nil,
                  !(url.queryItems ?? []).contains(where: { $0.name == "tlang" }) else { return nil }
            url.percentEncodedQueryItems = (url.percentEncodedQueryItems ?? []).filter { $0.name != "fmt" }
                + [.init(name: "fmt", value: "json3")]
            guard let address = url.url else { return nil }
            return CaptionTrack(url: address, automatic: track["kind"] as? String == "asr", userAgent: userAgent)
        }
    }

    static func tracks(videoID: String) async throws -> [CaptionTrack] {
        guard Clip.valid(videoID) else { return [] }
        let agent = "com.google.ios.youtube/20.10.4 (iPhone16,2; U; CPU iOS 18_3_2 like Mac OS X;)"
        var request = URLRequest(url: URL(string: "https://www.youtube.com/youtubei/v1/player?prettyPrint=false")!)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(agent, forHTTPHeaderField: "User-Agent")
        request.setValue("5", forHTTPHeaderField: "X-YouTube-Client-Name")
        request.setValue("20.10.4", forHTTPHeaderField: "X-YouTube-Client-Version")
        let client = ["clientName": "IOS", "clientVersion": "20.10.4", "hl": "ja", "deviceModel": "iPhone16,2"]
        request.httpBody = try JSONSerialization.data(withJSONObject: ["context": ["client": client], "videoId": videoID] as ObjectMap)
        let (data, response) = try await session.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200,
              let root = try JSONSerialization.jsonObject(with: data) as? ObjectMap else {
            throw URLError(.badServerResponse)
        }
        return parseTracks(root, userAgent: agent)
    }

    static func cues(_ track: CaptionTrack) async throws -> [Cue] {
        var request = URLRequest(url: track.url)
        request.setValue(track.userAgent, forHTTPHeaderField: "User-Agent")
        let (data, response) = try await session.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        return cues(from: try CaptionCue.decode(data))
    }

    static func cues(from events: [CaptionCue]) -> [Cue] {
        var result: [Cue] = []
        for event in events {
            guard let startMs = event.tStartMs else { continue }
            let text = SubtitleFile.clean(event.text)
            guard !text.isEmpty else { continue }
            let start = Double(startMs) / 1000
            let end = start + Double(event.dDurationMs ?? 2000) / 1000
            // Rolling captions overlap the next line; keep one line on screen.
            if let last = result.indices.last, result[last].end > start { result[last].end = start }
            if end > start { result.append(Cue(start: start, end: end, text: text)) }
        }
        return result.filter { $0.end > $0.start }
    }
}
