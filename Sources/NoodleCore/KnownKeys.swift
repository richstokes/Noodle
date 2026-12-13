import Foundation

/// A song whose key people have worked out by hand.
public struct KnownSong: Sendable {
    public let key: MusicalKey
    /// Beats per minute from the annotators' beat alignment, if they agree.
    public let bpm: Double?
    /// How many annotated sections of the song are in `key`, out of how many exist.
    /// Fewer than all means some part of the song (often the chorus or solo) changes key.
    public let agreeing: Int
    public let sections: Int
    /// Dorian, Mixolydian and so on, when the annotators say so.
    public let mode: ScaleMode
}

/// Human-annotated keys for ~14,000 songs, from the Hooktheory dataset
/// (CC BY-NC-SA 3.0). When a song is in here this beats anything worked out
/// from the audio, so the app uses it first and the networks as the fallback.
public final class KnownKeys: @unchecked Sendable {
    public static let shared = KnownKeys()

    private var songs: [String: KnownSong] = [:]
    /// Second index for near-misses: names with all separators squeezed out, so
    /// "OneRepublic" finds "one-republic" and "Funkytown" finds "funky-town".
    /// Entries where two different songs squeeze to the same name are left out.
    private var loose: [String: KnownSong] = [:]

    private init() {
        var clashes = Set<String>()
        for line in KnownKeysData.tsv.split(separator: "\n") {
            let p = line.split(separator: "\t", omittingEmptySubsequences: false)
            guard p.count == 7, let k = Int(p[2]), let bpm = Double(p[3]), let agree = Int(p[4]), let n = Int(p[5]) else { continue }
            let song = KnownSong(key: MusicalKey(tonic: k % 12, isMinor: k >= 12),
                                 bpm: bpm > 0 ? bpm : nil, agreeing: agree, sections: n,
                                 mode: Int(p[6]).flatMap(ScaleMode.init) ?? (k >= 12 ? .minor : .major))
            songs["\(p[0])\t\(p[1])"] = song
            // The dataset's own names are untidy: "crazy-in-love-ft-jay-z", "born-slippy-%28nuxx%29".
            var title = String(p[1]).replacingOccurrences(of: "%[0-9a-f]{2}", with: "-", options: [.regularExpression, .caseInsensitive])
            let full = Self.looseKey(String(p[0]), title)
            title = title.replacingOccurrences(of: "-(ft|feat|featuring)-.*$", with: "", options: .regularExpression)
            for key in Set([full, Self.looseKey(String(p[0]), title)]) {
                if let other = loose[key], other.key != song.key { clashes.insert(key) }
                loose[key] = song
            }
        }
        for key in clashes { loose[key] = nil }
    }

    private static func looseKey(_ artist: String, _ title: String) -> String {
        let a = artist.hasPrefix("the-") ? String(artist.dropFirst(4)) : artist
        return a.filter { $0.isLetter || $0.isNumber } + "\t" + title.filter { $0.isLetter || $0.isNumber }
    }

    public var count: Int { songs.count }

    /// Exact match on tidied-up names, trying the usual spelling variants
    /// (with and without "The", "&" as "and", remaster/live suffixes removed).
    /// Failing that, `loose` also ignores spacing and punctuation and drops a
    /// bracketed subtitle. It never guesses at spelling: on a wide test, typo
    /// and prefix matching found little and paired remixes with the original.
    public func lookup(artist: String, title: String, loose allowLoose: Bool = true) -> KnownSong? {
        let artists = [artist, Fuzzy.primaryArtist(artist)].flatMap(Self.slugs)
        let titles = [title, Fuzzy.cleanTitle(title)].flatMap(Self.slugs)
        for a in artists {
            let short = a.hasPrefix("the-") ? String(a.dropFirst(4)) : a
            for t in titles {
                if let s = songs["\(a)\t\(t)"] ?? songs["\(short)\t\(t)"] ?? songs["the-\(short)\t\(t)"] { return s }
            }
        }
        guard allowLoose else { return nil }
        let bare = title.replacingOccurrences(of: #"\s*[\(\[][^\)\]]*[\)\]]"#, with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
        let looseTitles = titles + (bare.isEmpty ? [] : Self.slugs(bare))
        for a in artists {
            for t in looseTitles {
                if let s = loose[Self.looseKey(a, t)] { return s }
            }
        }
        return nil
    }

    /// "Guns N' Roses" -> ["guns-n-roses"]; "Simon & Garfunkel" -> with "and" and without.
    static func slugs(_ s: String) -> [String] {
        let plain = s.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil).lowercased()
            .replacingOccurrences(of: "'", with: "").replacingOccurrences(of: "’", with: "")
        func slug(_ t: String) -> String {
            t.split(whereSeparator: { !($0.isASCII && ($0.isLetter || $0.isNumber)) }).joined(separator: "-")
        }
        let variants = [slug(plain.replacingOccurrences(of: "&", with: " and ")), slug(plain)]
        return variants.filter { !$0.isEmpty }.reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
    }
}
