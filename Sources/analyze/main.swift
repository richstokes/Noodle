import Foundation
import NoodleCore

// Usage:
//   analyze "Artist" "Title"        analyse one song
//   analyze --fetch eval/set.tsv    download + cache preview clips for a labelled set (--source itunes for the second clip)
//   analyze --eval eval/set.tsv     score the analyser against the cached clips (-v per song; --clips deezer|itunes|both;
//                                   --need both to only count songs that have both clips)
//
//   analyze --dump eval/set.tsv    export pitch features for the Python experiments in eval/
//
// Sets are TSV: artist, title, key (e.g. F#m), optional bpm. Clips are cached in
// eval/previews/<set>/.

struct Item {
    let index: Int
    let artist: String
    let title: String
    let key: MusicalKey?   // nil for tempo-only sets ("-" in the key column)
    let bpm: Double?
}

func parseKey(_ s: String) -> MusicalKey? {
    let minor = s.hasSuffix("m")
    let root = minor ? String(s.dropLast()) : s
    let names = ["C": 0, "C#": 1, "Db": 1, "D": 2, "D#": 3, "Eb": 3, "E": 4, "Fb": 4, "F": 5, "F#": 6, "Gb": 6,
                 "G": 7, "G#": 8, "Ab": 8, "A": 9, "A#": 10, "Bb": 10, "B": 11, "Cb": 11]
    guard let pc = names[root] else { return nil }
    return MusicalKey(tonic: pc, isMinor: minor)
}

func loadSet(_ path: String) -> [Item] {
    guard let text = try? String(contentsOfFile: path, encoding: .utf8) else {
        print("can't read \(path)"); exit(1)
    }
    var out: [Item] = []
    for (i, line) in text.split(separator: "\n").enumerated() {
        let f = line.components(separatedBy: "\t")
        guard f.count >= 3 else { continue }
        let key = parseKey(f[2])
        let bpm = f.count > 3 ? Double(f[3]).flatMap { $0 > 0 ? $0 : nil } : nil
        guard key != nil || bpm != nil else { continue }
        out.append(Item(index: i, artist: f[0], title: f[1], key: key, bpm: bpm))
    }
    return out
}

func clipDir(for setPath: String) -> URL {
    let set = URL(fileURLWithPath: setPath)
    return set.deletingLastPathComponent()
        .appendingPathComponent("previews")
        .appendingPathComponent(set.deletingPathExtension().lastPathComponent)
}

func clipURL(_ dir: URL, _ item: Item, _ source: PreviewSource = .deezer) -> URL {
    dir.appendingPathComponent(String(format: "%04d.%@", item.index, source == .deezer ? "mp3" : "m4a"))
}

/// Every cached clip for a song (Deezer first), limited to `sources` if given.
func clips(_ dir: URL, _ item: Item, _ sources: [PreviewSource] = PreviewSource.allCases) -> [URL] {
    sources.map { clipURL(dir, item, $0) }.filter { FileManager.default.fileExists(atPath: $0.path) }
}

func option(_ name: String) -> String? {
    guard let i = args.firstIndex(of: name), i + 1 < args.count else { return nil }
    return args[i + 1]
}

func relation(_ found: MusicalKey, _ expected: MusicalKey) -> String {
    if found == expected { return "exact" }
    if found.relative == expected { return "relative" }
    let diff = ((found.tonic - expected.tonic) % 12 + 12) % 12
    if found.isMinor == expected.isMinor && (diff == 5 || diff == 7) { return "fifth" }
    if found.tonic == expected.tonic { return "parallel" }
    return "wrong"
}

func describe(_ a: AudioAnalysis) -> String {
    let alts = a.candidates.dropFirst().prefix(2).map { $0.key.shortName }.joined(separator: ", ")
    return String(format: "%@ (conf %.2f, then %@)  %.1f BPM  tuning %+.0fc", a.key.shortName, a.keyConfidence, alts, a.bpm, a.tuningCents)
}

let args = Array(CommandLine.arguments.dropFirst())
let verbose = args.contains("-v")
let source = PreviewSource(rawValue: option("--source") ?? "deezer") ?? .deezer
// --clips deezer|itunes|both: which cached clips --eval feeds the analyser.
let evalSources: [PreviewSource] = {
    switch option("--clips") ?? "deezer" {
    case "itunes": return [.itunes]
    case "both": return [.deezer, .itunes]
    default: return [.deezer]
    }
}()

if args.first == "--fetch", args.count >= 2 {
    let items = loadSet(args[1])
    let dir = clipDir(for: args[1])
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    // A few workers in parallel, each pausing between songs to stay under Deezer's rate limit.
    let workers = 4
    let counts = await withTaskGroup(of: (Int, Int, Int).self) { group -> (Int, Int, Int) in
        for w in 0..<workers {
            group.addTask {
                var fetched = 0, missing = 0, had = 0
                for item in items where item.index % workers == w {
                    let dest = clipURL(dir, item, source)
                    if FileManager.default.fileExists(atPath: dest.path) { had += 1; continue }
                    do {
                        let clip = try await SongAnalyzer.fetchPreview(
                            for: TrackInfo(id: "eval", title: item.title, artist: item.artist), source: source, to: dest)
                        fetched += 1
                        if verbose { print("\(item.artist) - \(item.title)  ->  \(clip.matchedArtist) - \(clip.matchedTitle)") }
                    } catch {
                        missing += 1
                        if verbose { print("\(item.artist) - \(item.title): \(error.localizedDescription)") }
                    }
                    // iTunes allows roughly 20 searches a minute; Deezer is far more generous.
                    try? await Task.sleep(nanoseconds: source == .itunes ? 3_200_000_000 * UInt64(workers) : 150_000_000)
                }
                return (fetched, missing, had)
            }
        }
        var total = (0, 0, 0)
        for await c in group { total = (total.0 + c.0, total.1 + c.1, total.2 + c.2) }
        return total
    }
    let (fetched, missing, had) = counts
    print("fetched \(fetched), already had \(had), not found \(missing)")
} else if args.first == "--eval", args.count >= 2 {
    let dir = clipDir(for: args[1])
    // Only songs that have every requested clip, so deezer / itunes / both compare like for like.
    let need = option("--need").map { $0 == "both" ? PreviewSource.allCases : evalSources } ?? evalSources
    let items = loadSet(args[1]).filter { clips(dir, $0, need).count == need.count }
    var results = [AudioAnalysis?](repeating: nil, count: items.count)
    let lock = NSLock()
    DispatchQueue.concurrentPerform(iterations: items.count) { i in
        // --chunks N feeds the clips through the live-audio path in N second pieces.
        let a = try? AudioAnalyzer.evidence(fileURLs: clips(dir, items[i], evalSources),
                                            liveChunkSeconds: option("--chunks").flatMap(Double.init)).analysis()
        lock.lock(); results[i] = a; lock.unlock()
    }
    // --known uses the annotated key when the song is in the lookup table,
    // which is what the app does.
    var knownHits = 0
    if args.contains("--known") {
        for i in items.indices {
            guard var a = results[i], let k = KnownKeys.shared.lookup(artist: items[i].artist, title: items[i].title) else { continue }
            knownHits += 1
            a.key = k.key
            results[i] = a
        }
        print("\(knownHits) of \(items.count) songs found in the lookup table")
    }

    var tally: [String: Int] = [:]
    var tempoOK = 0, tempoOctave = 0, tempoN = 0, n = 0, keyN = 0
    for (item, result) in zip(items, results) {
        guard let a = result else { continue }
        n += 1
        var rel = "-"
        if let key = item.key {
            rel = relation(a.key, key)
            tally[rel, default: 0] += 1
            keyN += 1
        }
        var t = ""
        if let bpm = item.bpm {
            tempoN += 1
            if abs(a.bpm - bpm) <= bpm * 0.04 { tempoOK += 1; t = "ok" }
            else if abs(a.bpm * 2 - bpm) <= bpm * 0.04 || abs(a.bpm / 2 - bpm) <= bpm * 0.04 { tempoOctave += 1; t = "x2" }
            else { t = "off" }
            t = "  want \(Int(bpm)) [tempo \(t)]"
        }
        if verbose {
            let name = "\(item.artist) - \(item.title)".padding(toLength: 46, withPad: " ", startingAt: 0)
            print("\(name) want \((item.key?.shortName ?? "-").padding(toLength: 4, withPad: " ", startingAt: 0)) got \(describe(a)) [key \(rel)]\(t)")
        }
    }
    func pct(_ k: String) -> String { String(format: "%@ %d (%.1f%%)", k, tally[k] ?? 0, 100 * Double(tally[k] ?? 0) / Double(max(1, keyN))) }
    // MIREX key score: exact 1, fifth 0.5, relative 0.3, parallel 0.2.
    let mirex = (Double(tally["exact"] ?? 0) + 0.5 * Double(tally["fifth"] ?? 0) + 0.3 * Double(tally["relative"] ?? 0) + 0.2 * Double(tally["parallel"] ?? 0)) / Double(max(1, keyN))
    if keyN > 0 { print("\(keyN) songs. Key: " + ["exact", "relative", "fifth", "parallel", "wrong"].map(pct).joined(separator: ", ") + String(format: "  | MIREX %.3f", mirex)) }
    if tempoN > 0 { print("Tempo: \(tempoOK) right, \(tempoOctave) half/double, \(tempoN - tempoOK - tempoOctave) off, of \(tempoN)") }
} else if args.first == "--logits", args.count >= 2 {
    print(try AudioAnalyzer.keyLogits(fileURL: URL(fileURLWithPath: args[1])).map { String(format: "%.4f", $0) }.joined(separator: " "))
} else // --scales set.tsv: which scales the app would suggest for each song, given the
// labelled key (so this tests the scale choice, not the key detection).
if args.first == "--scales", args.count >= 2 {
    let dir = clipDir(for: args[1])
    let items = loadSet(args[1]).filter { $0.key != nil && FileManager.default.fileExists(atPath: clipURL(dir, $0).path) }
    var lines = [String](repeating: "", count: items.count)
    let lock = NSLock()
    DispatchQueue.concurrentPerform(iterations: items.count) { i in
        guard let a = try? AudioAnalyzer.analyze(fileURL: clipURL(dir, items[i])), let key = items[i].key else { return }
        // --known also uses the annotated mode from the lookup table, as the app does.
        let known = args.contains("--known") ? KnownKeys.shared.lookup(artist: items[i].artist, title: items[i].title) : nil
        let names = Theory.suggestions(for: key, chroma: a.chroma, known: known.flatMap { $0.key == key ? $0.mode : nil }).map { $0.name.split(separator: " ").dropFirst().joined(separator: " ") }
        let rolled = (0..<12).map { String(format: "%.3f", a.chroma[(key.tonic + $0) % 12]) }.joined(separator: " ")
        lock.lock(); lines[i] = "\(items[i].index)\t\(names.joined(separator: "|"))\t\(rolled)"; lock.unlock()
    }
    print(lines.filter { !$0.isEmpty }.joined(separator: "\n"))
    exit(0)
}

// --lookup set.tsv...: how many songs the lookup table finds, and what the
// loose matching adds over exact names.
if args.first == "--lookup", args.count >= 2 {
    var total = 0, exact = 0, extra = 0, agree = 0, differ = 0
    for path in args.dropFirst() where !path.hasPrefix("--") {
        for item in loadSet(path) {
            total += 1
            if KnownKeys.shared.lookup(artist: item.artist, title: item.title, loose: false) != nil { exact += 1; continue }
            guard let k = KnownKeys.shared.lookup(artist: item.artist, title: item.title) else { continue }
            extra += 1
            if let label = item.key { if label == k.key { agree += 1 } else { differ += 1 } }
            print("\(item.artist) / \(item.title)\t\(item.key?.name ?? "?")\t\(k.key.name)")
        }
    }
    print("songs \(total), exact \(exact), loose adds \(extra) (key agrees \(agree), differs \(differ), unlabelled \(extra - agree - differ))")
    exit(0)
}
if args.first == "--dump", args.count >= 2 {
    // Writes, for the Python experiments in eval/:
    //   features/<set>.f32         frames x 72 semitone bins per song
    //   features/<set>.spec.f32    frames x 144 log-frequency bands per song
    //   features/<set>.tempo.f32   288 tempogram values per song
    //   features/<set>.labels.tsv  index, tonic, minor, pitch frames, tuning, name, spec frames, bpm, estimated bpm
    let dir = clipDir(for: args[1])
    let items = loadSet(args[1]).filter { FileManager.default.fileExists(atPath: clipURL(dir, $0).path) }
    var results = [(pitch: [[Float]], logSpec: [[Float]], tuning: Double, tempo: [Float], bpm: Double)?](repeating: nil, count: items.count)
    let lock = NSLock()
    DispatchQueue.concurrentPerform(iterations: items.count) { i in
        let r = try? AudioAnalyzer.exportFeatures(fileURL: clipURL(dir, items[i]))
        lock.lock(); results[i] = r; lock.unlock()
    }
    let outDir = URL(fileURLWithPath: args[1]).deletingLastPathComponent().appendingPathComponent("features")
    try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)
    let name = URL(fileURLWithPath: args[1]).deletingPathExtension().lastPathComponent
    var blob = Data(), specBlob = Data(), tempoBlob = Data()
    var labels = ""
    for (item, r) in zip(items, results) {
        guard let r else { continue }
        r.pitch.flatMap { $0 }.withUnsafeBufferPointer { blob.append(Data(buffer: $0)) }
        r.logSpec.flatMap { $0 }.withUnsafeBufferPointer { specBlob.append(Data(buffer: $0)) }
        r.tempo.withUnsafeBufferPointer { tempoBlob.append(Data(buffer: $0)) }
        labels += "\(item.index)\t\(item.key?.tonic ?? -1)\t\((item.key?.isMinor ?? false) ? 1 : 0)\t\(r.pitch.count)\t\(r.tuning)\t\(item.artist) - \(item.title)\t\(r.logSpec.count)\t\(item.bpm ?? 0)\t\(r.bpm)\n"
    }
    try blob.write(to: outDir.appendingPathComponent("\(name).f32"))
    try specBlob.write(to: outDir.appendingPathComponent("\(name).spec.f32"))
    try tempoBlob.write(to: outDir.appendingPathComponent("\(name).tempo.f32"))
    try labels.write(to: outDir.appendingPathComponent("\(name).labels.tsv"), atomically: true, encoding: .utf8)
    print("dumped \(labels.split(separator: "\n").count) songs to \(outDir.path)/\(name).*")
} else if args.count >= 2, !args[0].hasPrefix("--") {
    let r = try await SongAnalyzer.analyze(TrackInfo(id: "cli", title: args[1], artist: args[0]))
    print("Matched: \(r.matchedArtist) - \(r.matchedTitle)")
    print(describe(r.analysis))
    for s in Theory.suggestions(for: r.analysis.key, chroma: r.analysis.chroma) {
        print("  \(s.name): \(s.notes.joined(separator: " ")) - \(s.tip)")
    }
    print("  Chords: " + Theory.diatonicChords(for: r.analysis.key).map { "\($0.numeral) \($0.chord.name)" }.joined(separator: "  "))
} else {
    print("usage: analyze \"Artist\" \"Title\" | analyze --fetch set.tsv [-v] | analyze --eval set.tsv [-v]")
}
