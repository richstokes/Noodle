import Foundation

public struct TrackInfo: Codable, Sendable, Hashable {
    public var id: String
    public var title: String
    public var artist: String
    public var album: String
    public var durationMs: Int?

    public init(id: String, title: String, artist: String, album: String = "", durationMs: Int? = nil) {
        self.id = id
        self.title = title
        self.artist = artist
        self.album = album
        self.durationMs = durationMs
    }
}

public struct SongReport: Codable, Sendable {
    public var track: TrackInfo
    public var matchedTitle: String
    public var matchedArtist: String
    public var analysis: AudioAnalysis
    public var analyzedAt: Date
    /// The running totals behind `analysis`, kept so live audio can add to them.
    public var evidence: SongEvidence

    public init(track: TrackInfo, matchedTitle: String, matchedArtist: String, evidence: SongEvidence) {
        self.track = track
        self.matchedTitle = matchedTitle
        self.matchedArtist = matchedArtist
        self.evidence = evidence
        self.analysis = evidence.analysis()
        self.analyzedAt = Date()
    }
}

public enum LookupError: Error, LocalizedError {
    case notFound
    case noPreview
    case http(Int)

    public var errorDescription: String? {
        switch self {
        case .notFound: return "Couldn't find a preview clip for this song"
        case .noPreview: return "Found the song, but there's no preview clip to analyse"
        case .http(let code): return "Deezer returned HTTP \(code)"
        }
    }
}

public struct PreviewClip: Sendable {
    public var fileURL: URL
    public var matchedTitle: String
    public var matchedArtist: String
}

/// Where a 30 second preview clip can come from. The two services usually cut
/// their previews from different parts of the song, which is useful: a clip that
/// lands on a bridge in another key gets outvoted.
public enum PreviewSource: String, CaseIterable, Sendable {
    case deezer, itunes

    var fileExtension: String { self == .deezer ? "mp3" : "m4a" }
}

public enum SongAnalyzer {
    /// Finds the song on the given service and downloads its preview to
    /// `destination` (or a temp file).
    public static func fetchPreview(for track: TrackInfo, source: PreviewSource = .deezer, to destination: URL? = nil) async throws -> PreviewClip {
        let match = try await PreviewSearch.bestMatch(for: track, source: source)
        guard let previewURL = URL(string: match.preview), !match.preview.isEmpty else { throw LookupError.noPreview }

        let (tmp, response) = try await URLSession.shared.download(from: previewURL)
        if let http = response as? HTTPURLResponse, http.statusCode != 200 { throw LookupError.http(http.statusCode) }
        let file = destination ?? tmp.deletingPathExtension().appendingPathExtension(source.fileExtension)
        try? FileManager.default.removeItem(at: file)
        try FileManager.default.moveItem(at: tmp, to: file)
        return PreviewClip(fileURL: file, matchedTitle: match.title, matchedArtist: match.artist)
    }

    /// Fetches preview clips from every source that has the song and works out
    /// key and tempo from them together.
    public static func analyze(_ track: TrackInfo) async throws -> SongReport {
        var clips: [PreviewClip] = []
        var firstError: Error?
        await withTaskGroup(of: (Int, Result<PreviewClip, Error>).self) { group in
            for (i, source) in PreviewSource.allCases.enumerated() {
                group.addTask {
                    do { return (i, .success(try await fetchPreview(for: track, source: source))) }
                    catch { return (i, .failure(error)) }
                }
            }
            var found: [(Int, PreviewClip)] = []
            for await (i, result) in group {
                switch result {
                case .success(let clip): found.append((i, clip))
                case .failure(let error): if i == 0 { firstError = error }
                }
            }
            clips = found.sorted { $0.0 < $1.0 }.map { $0.1 }
        }
        guard let first = clips.first else { throw firstError ?? LookupError.notFound }
        defer { clips.forEach { try? FileManager.default.removeItem(at: $0.fileURL) } }

        let urls = clips.map { $0.fileURL }
        let evidence = try await Task.detached(priority: .userInitiated) {
            try AudioAnalyzer.evidence(fileURLs: urls)
        }.value

        return SongReport(track: track, matchedTitle: first.matchedTitle, matchedArtist: first.matchedArtist, evidence: evidence)
    }
}

// MARK: - Preview search (Deezer, iTunes)

struct PreviewCandidate {
    let title: String
    let artist: String
    let duration: Int // seconds
    let preview: String
}

enum PreviewSearch {
    static func bestMatch(for track: TrackInfo, source: PreviewSource) async throws -> PreviewCandidate {
        let title = Fuzzy.cleanTitle(track.title)
        let artist = Fuzzy.primaryArtist(track.artist)

        var candidates: [PreviewCandidate]
        switch source {
        case .deezer:
            candidates = try await deezer("artist:\"\(artist)\" track:\"\(title)\"")
            if candidates.isEmpty { candidates = try await deezer("\(artist) \(title)") }
        case .itunes:
            candidates = try await itunes("\(artist) \(title)")
        }

        let scored = candidates
            .filter { !$0.preview.isEmpty }
            .map { ($0, Fuzzy.score(candidate: $0, title: title, artist: artist, durationMs: track.durationMs)) }
            .sorted { $0.1 > $1.1 }
        guard let best = scored.first, best.1 > 0.5 else { throw LookupError.notFound }
        return best.0
    }

    private static func get(_ base: String, _ items: [URLQueryItem]) async throws -> Data {
        var comps = URLComponents(string: base)!
        comps.queryItems = items
        let (data, response) = try await URLSession.shared.data(from: comps.url!)
        if let http = response as? HTTPURLResponse, http.statusCode != 200 { throw LookupError.http(http.statusCode) }
        return data
    }

    static func deezer(_ query: String) async throws -> [PreviewCandidate] {
        struct Response: Decodable {
            struct Track: Decodable {
                struct Artist: Decodable { let name: String }
                let title: String
                let duration: Int
                let preview: String
                let artist: Artist
            }
            let data: [Track]?
        }
        let data = try await get("https://api.deezer.com/search",
                                 [URLQueryItem(name: "q", value: query), URLQueryItem(name: "limit", value: "15")])
        return (try JSONDecoder().decode(Response.self, from: data)).data?.map {
            PreviewCandidate(title: $0.title, artist: $0.artist.name, duration: $0.duration, preview: $0.preview)
        } ?? []
    }

    static func itunes(_ query: String) async throws -> [PreviewCandidate] {
        struct Response: Decodable {
            struct Track: Decodable {
                let trackName: String?
                let artistName: String?
                let trackTimeMillis: Int?
                let previewUrl: String?
            }
            let results: [Track]
        }
        let data = try await get("https://itunes.apple.com/search", [
            URLQueryItem(name: "term", value: query),
            URLQueryItem(name: "entity", value: "song"),
            URLQueryItem(name: "limit", value: "15"),
        ])
        return (try JSONDecoder().decode(Response.self, from: data)).results.map {
            PreviewCandidate(title: $0.trackName ?? "", artist: $0.artistName ?? "",
                             duration: ($0.trackTimeMillis ?? 0) / 1000, preview: $0.previewUrl ?? "")
        }
    }
}

enum Fuzzy {
    /// Strips the noise Spotify and YouTube add to titles: " - Remastered 2011",
    /// "(feat. X)", "[Live]" and so on.
    static func cleanTitle(_ s: String) -> String {
        var t = s
        let patterns = [
            #"\s+-\s+.*$"#,
            #"\s*[\(\[](feat|ft|with)\.?\s[^\)\]]*[\)\]]"#,
            #"\s*[\(\[][^\)\]]*(remaster|version|edit|mono|stereo|live|mix|deluxe|bonus)[^\)\]]*[\)\]]"#,
        ]
        for p in patterns {
            t = t.replacingOccurrences(of: p, with: "", options: [.regularExpression, .caseInsensitive])
        }
        t = t.trimmingCharacters(in: .whitespaces)
        return t.isEmpty ? s : t
    }

    static func primaryArtist(_ s: String) -> String {
        s.components(separatedBy: ", ").first?.trimmingCharacters(in: .whitespaces) ?? s
    }

    static func normalize(_ s: String) -> String {
        let folded = s.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil).lowercased()
        return String(folded.unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }.map(Character.init))
    }

    /// 0...1-ish similarity from character bigrams (Dice coefficient).
    static func similarity(_ a: String, _ b: String) -> Double {
        let x = normalize(a), y = normalize(b)
        if x == y { return 1 }
        if x.isEmpty || y.isEmpty { return 0 }
        if x.contains(y) || y.contains(x) { return 0.9 }
        func bigrams(_ s: String) -> [String: Int] {
            let c = Array(s)
            var out: [String: Int] = [:]
            for i in 0..<max(0, c.count - 1) { out[String(c[i...i + 1]), default: 0] += 1 }
            return out
        }
        let bx = bigrams(x), by = bigrams(y)
        let overlap = bx.reduce(0) { $0 + min($1.value, by[$1.key] ?? 0) }
        let total = bx.values.reduce(0, +) + by.values.reduce(0, +)
        return total == 0 ? 0 : 2 * Double(overlap) / Double(total)
    }

    static func score(candidate: PreviewCandidate, title: String, artist: String, durationMs: Int?) -> Double {
        let t = similarity(cleanTitle(candidate.title), title)
        let a = similarity(candidate.artist, artist)
        var s = 0.55 * t + 0.35 * a
        if let ms = durationMs, ms > 0 {
            let diff = abs(Double(candidate.duration) - Double(ms) / 1000)
            s += 0.1 * max(0, 1 - diff / 30)
        } else {
            s += 0.05
        }
        return s
    }
}

// MARK: - Cache

public actor ReportCache {
    private var reports: [String: SongReport] = [:]
    private let url: URL

    public init() {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Noodle", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        // Bump the name when the analysis changes so stale results get dropped.
        url = dir.appendingPathComponent("cache-v4.json")
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        if let data = try? Data(contentsOf: url),
           let saved = try? decoder.decode([String: SongReport].self, from: data) {
            reports = saved
        }
    }

    public func report(for id: String) -> SongReport? { reports[id] }

    public func store(_ report: SongReport) {
        reports[report.track.id] = report
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        if let data = try? encoder.encode(reports) {
            try? data.write(to: url, options: .atomic)
        }
    }

    public func remove(_ id: String) { reports[id] = nil }
}
