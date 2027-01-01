import Foundation

/// Asks GitHub which release is the newest. It never downloads or installs anything.
enum Updates {
    static let page = URL(string: "https://github.com/dmarcos89/leftovers/releases/latest")!
    private static let api = URL(string: "https://api.github.com/repos/dmarcos89/leftovers/releases/latest")!

    /// The newest version, such as `1.2.0`, or `nil` if GitHub couldn't be reached or the answer makes no sense.
    static func latest(current: String) async -> String? {
        let settings = URLSessionConfiguration.ephemeral // No cookies and nothing kept on disk.
        settings.timeoutIntervalForRequest = 15
        var request = URLRequest(url: api)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("Leftovers/\(current)", forHTTPHeaderField: "User-Agent")
        let session = URLSession(configuration: settings)
        defer { session.finishTasksAndInvalidate() }
        guard let (data, response) = try? await session.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return version(in: data)
    }

    static func version(in data: Data) -> String? {
        struct Release: Decodable { var tag_name: String }
        guard let tag = (try? JSONDecoder().decode(Release.self, from: data))?.tag_name else { return nil }
        let version = tag.hasPrefix("v") ? String(tag.dropFirst()) : tag
        return numbers(version) == nil ? nil : version
    }

    static func isNewer(_ candidate: String, than current: String) -> Bool {
        guard let a = numbers(candidate), let b = numbers(current) else { return false }
        for i in 0..<max(a.count, b.count) {
            let x = i < a.count ? a[i] : 0, y = i < b.count ? b[i] : 0
            if x != y { return x > y }
        }
        return false
    }

    /// `nil` for anything but plain versions such as `1.10.2`.
    private static func numbers(_ version: String) -> [Int]? {
        let parts = version.split(separator: ".", omittingEmptySubsequences: false)
        guard (1...4).contains(parts.count), version.count <= 20 else { return nil }
        let found = parts.compactMap { $0.allSatisfy { ("0"..."9").contains($0) } ? Int($0) : nil }
        return found.count == parts.count ? found : nil
    }
}
