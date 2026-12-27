import Foundation

public enum TiboResetSignal: String, Codable, Sendable {
    case none, possible, planned, completed

    public var label: String {
        switch self {
        case .none: return "未见重置信号"
        case .possible: return "可能涉及重置，尚未确认"
        case .planned: return "作者预告重置，尚未确认到账"
        case .completed: return "作者称已重置，请核对账户"
        }
    }
}

public struct TiboAnalysis: Codable, Sendable {
    public let id: String
    public let chinese: String
    public let signal: TiboResetSignal
    public let reason: String
}

public struct TiboPost: Codable, Identifiable, Sendable {
    public let id: String
    public let text: String
    public let publishedAt: Date
    public let parentID: String?
    public var analysis: TiboAnalysis?
    public var unread = true
    public var notifyEligible = false
    public var notified = false
    public var url: URL { URL(string: "https://x.com/thsottiaux/status/\(id)")! }
}

public struct TiboFeedSnapshot: Sendable {
    public let posts: [TiboPost]
    public let sourceCheckedAt: Date

    public static func decode(_ data: Data, now: Date = Date()) throws -> Self {
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              (root["profile"] as? [String: Any])?["handle"] as? String == "thsottiaux",
              root["source_scope"] as? String == "timeline",
              let fetched = root["fetched_at"] as? String,
              let checkedAt = DateCoding.parseISO8601(fetched),
              checkedAt <= now.addingTimeInterval(300),
              now.timeIntervalSince(checkedAt) < 1800,
              root["stale"] as? Bool == false,
              let tweets = root["tweets"] as? [[String: Any]] else {
            throw TiboMonitorError.invalidFeed
        }
        let context = root["radar_context"] as? [[String: Any]] ?? []
        var seen = Set<String>()
        var posts: [TiboPost] = []
        for row in tweets + context {
            guard let id = row["id"] as? String, (10...25).contains(id.count),
                  id.allSatisfy({ $0.isASCII && $0.isNumber }),
                  let text = row["text"] as? String, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  text.count <= 20_000,
                  let stamp = row["at"] as? String, let at = DateCoding.parseISO8601(stamp),
                  at <= now.addingTimeInterval(300),
                  let urlText = row["url"] as? String, let url = URL(string: urlText),
                  ["x.com", "twitter.com"].contains(url.host?.lowercased() ?? ""),
                  url.path == "/thsottiaux/status/\(id)",
                  seen.insert(id).inserted else { continue }
            posts.append(TiboPost(id: id, text: text, publishedAt: at,
                                  parentID: row["in_reply_to_tweet_id"] as? String))
        }
        guard !posts.isEmpty else { throw TiboMonitorError.invalidFeed }
        return Self(posts: posts.sorted { $0.publishedAt > $1.publishedAt }, sourceCheckedAt: checkedAt)
    }
}

public struct TiboMonitorState: Codable, Sendable {
    public var posts: [TiboPost] = []
    public var seenIDs: [String] = []
    public var startedAt: Date?
    public var sourceCheckedAt: Date?
    public var lastCheckedAt: Date?
    public init() {}

    public mutating func merge(_ snapshot: TiboFeedSnapshot, now: Date = Date()) {
        let firstSync = startedAt == nil
        let seen = Set(seenIDs)
        let incoming = firstSync ? Array(snapshot.posts.prefix(15)) : snapshot.posts.filter { !seen.contains($0.id) }
        for var post in incoming where !posts.contains(where: { $0.id == post.id }) {
            post.notifyEligible = !firstSync && post.publishedAt >= (startedAt ?? now)
            posts.append(post)
        }
        posts.sort { $0.publishedAt > $1.publishedAt }
        posts = Array(posts.prefix(50))
        // Keep recent IDs even when their cards leave the bounded history.
        seenIDs = Array((snapshot.posts.map(\.id) + seenIDs).reduce(into: [String]()) {
            if !$0.contains($1) { $0.append($1) }
        }.prefix(2048))
        if firstSync { startedAt = now }
        sourceCheckedAt = snapshot.sourceCheckedAt
        lastCheckedAt = now
    }

    public mutating func apply(_ results: [TiboAnalysis], expectedIDs: Set<String>) throws {
        guard results.count == expectedIDs.count, Set(results.map(\.id)) == expectedIDs,
              results.allSatisfy({ !$0.chinese.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && $0.chinese.count <= 20_000 && !$0.reason.isEmpty && $0.reason.count <= 2000 })
        else { throw TiboMonitorError.invalidAnalysis }
        for result in results {
            if let index = posts.firstIndex(where: { $0.id == result.id }) { posts[index].analysis = result }
        }
    }

    public mutating func markRead() {
        for index in posts.indices { posts[index].unread = false }
    }
}

public enum TiboMonitorError: Error, LocalizedError {
    case invalidFeed, invalidAnalysis, missingCLI, analysisFailed
    public var errorDescription: String? {
        switch self {
        case .invalidFeed: return "帖子源过期、账号不符或格式异常，无法确认是否有新帖。"
        case .invalidAnalysis: return "翻译或语义分析结果不完整，下次检查会重试。"
        case .missingCLI: return "找不到本机 Codex CLI，暂时只能显示原文。"
        case .analysisFailed: return "Codex 翻译或分析未成功，下次检查会重试。"
        }
    }
}
