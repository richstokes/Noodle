import Foundation

/// The kinds of chord in the chordbook, in the order they're offered.
public enum ChordQuality: String, CaseIterable, Sendable, Identifiable {
    case major, minor, power
    case dominant7, major7, minor7
    case sus2, sus4, sevenSus4
    case six, minor6, add9, nine
    case diminished, diminished7, halfDiminished, augmented

    public var id: String { rawValue }

    /// What follows the root in the chord's name, e.g. "m7" in Am7.
    public var suffix: String {
        switch self {
        case .major: return ""
        case .minor: return "m"
        case .power: return "5"
        case .dominant7: return "7"
        case .major7: return "maj7"
        case .minor7: return "m7"
        case .sus2: return "sus2"
        case .sus4: return "sus4"
        case .sevenSus4: return "7sus4"
        case .six: return "6"
        case .minor6: return "m6"
        case .add9: return "add9"
        case .nine: return "9"
        case .diminished: return "dim"
        case .diminished7: return "dim7"
        case .halfDiminished: return "m7b5"
        case .augmented: return "aug"
        }
    }

    /// The name in words, e.g. "minor 7th".
    public var label: String {
        switch self {
        case .major: return "major"
        case .minor: return "minor"
        case .power: return "power chord"
        case .dominant7: return "dominant 7th"
        case .major7: return "major 7th"
        case .minor7: return "minor 7th"
        case .sus2: return "suspended 2nd"
        case .sus4: return "suspended 4th"
        case .sevenSus4: return "7th suspended 4th"
        case .six: return "major 6th"
        case .minor6: return "minor 6th"
        case .add9: return "added 9th"
        case .nine: return "dominant 9th"
        case .diminished: return "diminished"
        case .diminished7: return "diminished 7th"
        case .halfDiminished: return "half-diminished"
        case .augmented: return "augmented"
        }
    }

    /// Semitones above the root, with the scale degree each one is spelled as.
    var tones: [(semitones: Int, degree: Int)] {
        switch self {
        case .major: return [(0, 1), (4, 3), (7, 5)]
        case .minor: return [(0, 1), (3, 3), (7, 5)]
        case .power: return [(0, 1), (7, 5)]
        case .dominant7: return [(0, 1), (4, 3), (7, 5), (10, 7)]
        case .major7: return [(0, 1), (4, 3), (7, 5), (11, 7)]
        case .minor7: return [(0, 1), (3, 3), (7, 5), (10, 7)]
        case .sus2: return [(0, 1), (2, 2), (7, 5)]
        case .sus4: return [(0, 1), (5, 4), (7, 5)]
        case .sevenSus4: return [(0, 1), (5, 4), (7, 5), (10, 7)]
        case .six: return [(0, 1), (4, 3), (7, 5), (9, 6)]
        case .minor6: return [(0, 1), (3, 3), (7, 5), (9, 6)]
        case .add9: return [(0, 1), (4, 3), (7, 5), (2, 2)]
        case .nine: return [(0, 1), (4, 3), (7, 5), (10, 7), (2, 2)]
        case .diminished: return [(0, 1), (3, 3), (6, 5)]
        case .diminished7: return [(0, 1), (3, 3), (6, 5), (9, 7)]
        case .halfDiminished: return [(0, 1), (3, 3), (6, 5), (10, 7)]
        case .augmented: return [(0, 1), (4, 3), (8, 5)]
        }
    }

    /// Whether the root is named the way minor keys are (C#m, but Db major).
    var isMinorish: Bool { tones.contains { $0.semitones == 3 } }
}

public struct Chord: Sendable, Hashable {
    public let root: Int // pitch class, 0 = C
    public let quality: ChordQuality
    public let rootName: String

    /// `rootName` is for chords named in the context of a key. Left out, the
    /// root gets its most usual name.
    public init(root: Int, quality: ChordQuality, rootName: String? = nil) {
        self.root = ((root % 12) + 12) % 12
        self.quality = quality
        self.rootName = rootName ?? MusicalKey(tonic: root, isMinor: quality.isMinorish).tonicName
    }

    public var name: String { rootName + quality.suffix }
    public var longName: String { "\(rootName) \(quality.label)" }
    /// Root first.
    public var pitchClasses: [Int] { quality.tones.map { (root + $0.semitones) % 12 } }
    public var notes: [String] { pitchClasses.map(noteName) }

    /// Spells a chord tone by its degree, so C minor has an Eb and not a D#.
    /// Double sharps and flats get their everyday name instead.
    public func noteName(_ pc: Int) -> String {
        let letters = ["C", "D", "E", "F", "G", "A", "B"]
        let naturals = [0, 2, 4, 5, 7, 9, 11]
        let flats = rootName.hasSuffix("b")
        guard let tone = quality.tones.first(where: { (root + $0.semitones) % 12 == pc }),
              let rootLetter = letters.firstIndex(of: String(rootName.prefix(1))) else { return Note.name(pc, flats: flats) }
        let i = (rootLetter + tone.degree - 1) % 7
        switch (pc - naturals[i] + 12) % 12 {
        case 0: return letters[i]
        case 1: return letters[i] + "#"
        case 11: return letters[i] + "b"
        default: return Note.name(pc, flats: flats)
        }
    }

    /// Ways to play it on a standard-tuned guitar: open chords first, then up the neck.
    public var voicings: [ChordVoicing] {
        let open = ChordShapes.open.filter { $0.root == root && $0.quality == quality }.map(\.voicing)
        let movable = (ChordShapes.movable[quality] ?? []).compactMap { $0.placed(root: root) }
            .sorted { $0.position < $1.position }
        return open + movable
    }

    /// Ways to play it on a piano with the right hand: root position, then each inversion.
    public var pianoVoicings: [PianoVoicing] {
        pitchClasses.indices.map { PianoVoicing(pitchClasses: pitchClasses, inversion: $0) }
    }
}

/// A chord in close position, so all of it is within an octave of the lowest note.
public struct PianoVoicing: Sendable, Hashable {
    /// Notes low to high, in semitones above a C. The lowest is in the first octave.
    public let notes: [Int]
    /// Right hand, 1 (thumb) to 5 (little finger).
    public let fingers: [Int]
    /// 0 is root position; 1 has the third (or the sus note) at the bottom, and so on.
    public let inversion: Int

    init(pitchClasses: [Int], inversion: Int) {
        let bass = pitchClasses[inversion]
        notes = pitchClasses.map { bass + ($0 - bass + 12) % 12 }.sorted()
        self.inversion = inversion
        fingers = Self.fingers(for: notes)
    }

    public var name: String {
        ["Root position", "1st inversion", "2nd inversion", "3rd inversion", "4th inversion"][inversion]
    }

    /// The usual fingerings: thumb and little finger on the outside, with the
    /// gaps deciding which fingers take the middle (C E G is 1 3 5, E G C is 1 2 5).
    private static func fingers(for notes: [Int]) -> [Int] {
        let gaps = zip(notes.dropFirst(), notes).map { $0 - $1 }
        switch notes.count {
        case 2: return [1, 5]
        case 3: return [1, gaps[1] <= 2 ? 4 : gaps[1] >= 5 && gaps[0] < 5 ? 2 : 3, 5]
        case 4: return [1, 2, gaps[2] <= 2 ? 4 : 3, 5]
        default: return Array(1...notes.count)
        }
    }
}

/// One way to hold a chord down. Strings run low E to high E.
public struct ChordVoicing: Sendable, Hashable {
    /// Standard tuning as pitch classes.
    public static let openStrings = [4, 9, 2, 7, 11, 4]

    /// nil is a muted string, 0 an open one.
    public let frets: [Int?]
    /// 1 (index) to 4 (little finger); 0 where nothing is pressed.
    public let fingers: [Int]

    /// The lowest fret that's held down.
    public var position: Int { frets.compactMap { $0 }.filter { $0 > 0 }.min() ?? 0 }
    public var isOpen: Bool { frets.contains(0) }
    /// As written in tab: "x32010", with dashes once a fret needs two digits.
    public var tab: String {
        let parts = frets.map { $0.map(String.init) ?? "x" }
        return parts.joined(separator: parts.contains { $0.count > 1 } ? "-" : "")
    }

    public struct Barre: Sendable, Hashable {
        public let finger: Int
        public let fret: Int
        public let strings: ClosedRange<Int>
    }
    /// Fingers that hold down more than one string.
    public var barres: [Barre] {
        (1...4).compactMap { finger in
            let strings = fingers.indices.filter { fingers[$0] == finger }
            guard strings.count > 1, let fret = frets[strings[0]] else { return nil }
            return Barre(finger: finger, fret: fret, strings: strings[0]...strings[strings.count - 1])
        }
    }

    public func pitchClass(string: Int) -> Int? {
        frets[string].map { (Self.openStrings[string] + $0) % 12 }
    }
}

/// Hand-picked shapes. They're the ones guitarists actually use, which is why
/// they're listed and not generated. `ChordTests` checks the notes and fingers
/// of every chord they make.
enum ChordShapes {
    struct Open {
        let root: Int
        let quality: ChordQuality
        let voicing: ChordVoicing
    }

    /// A shape with no open strings, written with its lowest fret as 0.
    struct Movable {
        let rootString: Int
        let frets: [Int?]
        let fingers: [Int]

        /// Slides the shape to where its root lands on `root`.
        func placed(root: Int) -> ChordVoicing? {
            guard let offset = frets[rootString] else { return nil }
            let atZero = ChordVoicing.openStrings[rootString] + offset
            let shift = ((root - atZero) % 12 + 12) % 12
            let base = shift == 0 ? 12 : shift       // at 0 it would be an open chord
            let placed = frets.map { $0.map { $0 + base } }
            guard (placed.compactMap { $0 }.max() ?? 0) <= 15 else { return nil }
            return ChordVoicing(frets: placed, fingers: fingers)
        }
    }

    private static func digits(_ s: String) -> [Int?] { s.map { $0.wholeNumberValue } }

    private static func open(_ root: Int, _ quality: ChordQuality, _ frets: String, _ fingers: String) -> Open {
        Open(root: root, quality: quality,
             voicing: ChordVoicing(frets: digits(frets), fingers: digits(fingers).map { $0 ?? 0 }))
    }

    /// The root is always the lowest note played.
    private static func shape(_ frets: String, _ fingers: String) -> Movable {
        let f = digits(frets)
        return Movable(rootString: f.firstIndex { $0 != nil } ?? 0, frets: f, fingers: digits(fingers).map { $0 ?? 0 })
    }

    private static let c = 0, d = 2, e = 4, f = 5, g = 7, a = 9, b = 11

    // Frets, then fingers, low E to high E. x is a muted string.
    static let open: [Open] = [
        open(c, .major, "x32010", "x32010"), open(a, .major, "x02220", "x01230"),
        open(g, .major, "320003", "210003"), open(e, .major, "022100", "023100"),
        open(d, .major, "xx0232", "xx0132"),
        open(a, .minor, "x02210", "x02310"), open(e, .minor, "022000", "023000"),
        open(d, .minor, "xx0231", "xx0231"),
        open(e, .power, "022xxx", "012xxx"), open(a, .power, "x022xx", "x012xx"),
        open(d, .power, "xx023x", "xx013x"),

        open(a, .dominant7, "x02020", "x02030"), open(e, .dominant7, "020100", "020100"),
        open(d, .dominant7, "xx0212", "xx0213"), open(g, .dominant7, "320001", "320001"),
        open(c, .dominant7, "x32310", "x32410"), open(b, .dominant7, "x21202", "x21304"),
        open(c, .major7, "x32000", "x32000"), open(a, .major7, "x02120", "x02130"),
        open(d, .major7, "xx0222", "xx0111"), open(e, .major7, "021100", "031200"),
        open(f, .major7, "xx3210", "xx3210"), open(g, .major7, "320002", "320001"),
        open(a, .minor7, "x02010", "x02010"), open(e, .minor7, "022030", "012030"),
        open(e, .minor7, "020000", "020000"), open(d, .minor7, "xx0211", "xx0211"),
        open(b, .minor7, "x20202", "x10203"),

        open(a, .sus2, "x02200", "x01200"), open(d, .sus2, "xx0230", "xx0130"),
        open(c, .sus2, "x3001x", "x3001x"), open(g, .sus2, "300233", "200134"),
        open(e, .sus2, "024400", "013400"), open(f, .sus2, "xx3013", "xx3014"),
        open(a, .sus4, "x02230", "x01230"), open(d, .sus4, "xx0233", "xx0134"),
        open(e, .sus4, "022200", "023400"), open(g, .sus4, "3x0013", "3x0014"),
        open(c, .sus4, "x3301x", "x3401x"),
        open(a, .sevenSus4, "x02030", "x01030"), open(e, .sevenSus4, "020200", "010200"),
        open(d, .sevenSus4, "xx0213", "xx0213"), open(g, .sevenSus4, "3x0011", "3x0011"),

        open(c, .six, "x32210", "x42310"), open(a, .six, "x02222", "x01111"),
        open(d, .six, "xx0202", "xx0102"), open(e, .six, "022120", "023140"),
        open(g, .six, "320000", "210000"),
        open(a, .minor6, "x02212", "x02314"), open(e, .minor6, "022020", "012030"),
        open(d, .minor6, "xx0201", "xx0201"),
        open(c, .add9, "x32030", "x21030"), open(g, .add9, "300003", "200003"),
        open(a, .add9, "x02420", "x01320"), open(e, .add9, "022102", "023104"),
        open(d, .add9, "x54230", "x43120"),
        open(e, .nine, "020102", "020103"), open(a, .nine, "x02423", "x01312"),
        open(g, .nine, "300001", "300001"),

        open(a, .diminished, "x0121x", "x0132x"), open(d, .diminished, "xx0131", "xx0132"),
        open(e, .diminished, "0120xx", "0120xx"),
        open(a, .diminished7, "x01212", "x01324"), open(d, .diminished7, "xx0101", "xx0102"),
        open(e, .diminished7, "012020", "012030"),
        open(a, .halfDiminished, "x0101x", "x0102x"), open(d, .halfDiminished, "xx0111", "xx0111"),
        open(e, .halfDiminished, "010030", "010030"), open(b, .halfDiminished, "x20201", "x20301"),
        open(c, .augmented, "x32110", "x43120"), open(e, .augmented, "032110", "043120"),
        open(a, .augmented, "x03221", "x04231"), open(d, .augmented, "xx0332", "xx0231"),
        open(g, .augmented, "321003", "321004"),
    ]

    static let movable: [ChordQuality: [Movable]] = [
        .major: [shape("022100", "134211"), shape("x02220", "x12341"), shape("x32010", "x43121"),
                 shape("xx0232", "xx1243"), shape("32000x", "43111x"), shape("xx2100", "xx3211")],
        .minor: [shape("022000", "134111"), shape("x02210", "x13421"), shape("xx0231", "xx1342"),
                 shape("x3101x", "x4213x")],
        .power: [shape("022xxx", "134xxx"), shape("x022xx", "x134xx"), shape("xx023x", "xx134x")],
        .dominant7: [shape("020100", "131211"), shape("x02020", "x13141"), shape("x2120x", "x3241x"),
                     shape("xx0212", "xx1324")],
        .major7: [shape("0x110x", "1x342x"), shape("x02120", "x13241"), shape("x32000", "x43111"),
                  shape("xx0222", "xx1333")],
        .minor7: [shape("020000", "131111"), shape("x02010", "x13121"), shape("xx0211", "xx1322")],
        .sus2: [shape("x02200", "x13411"), shape("xx0230", "xx1341"), shape("x3001x", "x4112x")],
        .sus4: [shape("022200", "123411"), shape("x02230", "x12341"), shape("xx0233", "xx1234"),
                shape("x3301x", "x3412x")],
        .sevenSus4: [shape("020200", "131411"), shape("x02030", "x13141"), shape("xx0213", "xx1324")],
        .six: [shape("1x021x", "2x143x"), shape("x02222", "x13333"), shape("xx0202", "xx1314"),
               shape("x2110x", "x4231x")],
        .minor6: [shape("1x011x", "2x134x"), shape("x1x021", "x2x143"), shape("xx0201", "xx1312")],
        .add9: [shape("x32030", "x32141"), shape("x02420", "x12431"), shape("xx2102", "xx3214")],
        .nine: [shape("x10111", "x21333"), shape("020102", "131214"), shape("xx1021", "xx2143")],
        .diminished: [shape("x0121x", "x1243x"), shape("xx0131", "xx1243"), shape("0120xx", "1231xx")],
        .diminished7: [shape("x1202x", "x2314x"), shape("xx0101", "xx1324"), shape("1x010x", "2x131x")],
        .halfDiminished: [shape("x0101x", "x1324x"), shape("1x110x", "2x341x"), shape("xx0111", "xx1333")],
        .augmented: [shape("x0322x", "x1423x"), shape("xx0332", "xx1342"), shape("0x211x", "1x423x"),
                     shape("x2100x", "x3211x")],
    ]
}
