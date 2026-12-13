import Foundation

public struct MusicalKey: Codable, Sendable, Hashable {
    public var tonic: Int // pitch class, 0 = C
    public var isMinor: Bool

    public init(tonic: Int, isMinor: Bool) {
        self.tonic = ((tonic % 12) + 12) % 12
        self.isMinor = isMinor
    }

    /// Flat keys get flat spellings, everything else sharps.
    public var prefersFlats: Bool {
        let majorTonic = isMinor ? (tonic + 3) % 12 : tonic
        return [5, 10, 3, 8, 1].contains(majorTonic) || tonicName.hasSuffix("b") // F Bb Eb Ab Db
    }

    /// The names guitarists usually use: Eb not D#, but F# not Gb, C#m not Dbm.
    public var tonicName: String {
        let major = [1: "Db", 3: "Eb", 6: "F#", 8: "Ab", 10: "Bb"]
        let minor = [1: "C#", 3: "Eb", 6: "F#", 8: "G#", 10: "Bb"]
        return (isMinor ? minor : major)[tonic] ?? Note.sharps[tonic]
    }
    public var name: String { "\(tonicName) \(isMinor ? "minor" : "major")" }
    public var shortName: String { isMinor ? "\(tonicName)m" : tonicName }

    public var relative: MusicalKey {
        isMinor ? MusicalKey(tonic: tonic + 3, isMinor: false) : MusicalKey(tonic: tonic - 3, isMinor: true)
    }
}

public enum Note {
    static let sharps = ["C", "C#", "D", "D#", "E", "F", "F#", "G", "G#", "A", "A#", "B"]
    static let flats = ["C", "Db", "D", "Eb", "E", "F", "Gb", "G", "Ab", "A", "Bb", "B"]

    public static func name(_ pc: Int, flats useFlats: Bool) -> String {
        let i = ((pc % 12) + 12) % 12
        return useFlats ? flats[i] : sharps[i]
    }

    /// Fret where this pitch class sits on the low E string (0...11).
    public static func lowEFret(_ pc: Int) -> Int { ((pc - 4) % 12 + 12) % 12 }
}

public struct ScaleSuggestion: Identifiable, Sendable, Hashable {
    public var id: String { name }
    public var name: String
    public var notes: [String]
    /// Pitch classes of the scale, root first.
    public var pitchClasses: [Int]
    public var tip: String
}

public struct ScaleType {
    let label: String
    let intervals: [Int]

    static let majorPentatonic = ScaleType(label: "major pentatonic", intervals: [0, 2, 4, 7, 9])
    static let minorPentatonic = ScaleType(label: "minor pentatonic", intervals: [0, 3, 5, 7, 10])
    static let blues = ScaleType(label: "blues", intervals: [0, 3, 5, 6, 7, 10])
    static let major = ScaleType(label: "major (Ionian)", intervals: [0, 2, 4, 5, 7, 9, 11])
    static let naturalMinor = ScaleType(label: "natural minor (Aeolian)", intervals: [0, 2, 3, 5, 7, 8, 10])
    static let dorian = ScaleType(label: "Dorian", intervals: [0, 2, 3, 5, 7, 9, 10])
    static let mixolydian = ScaleType(label: "Mixolydian", intervals: [0, 2, 4, 5, 7, 9, 10])
    static let harmonicMinor = ScaleType(label: "harmonic minor", intervals: [0, 2, 3, 5, 7, 8, 11])
    static let phrygian = ScaleType(label: "Phrygian", intervals: [0, 1, 3, 5, 7, 8, 10])
    static let lydian = ScaleType(label: "Lydian", intervals: [0, 2, 4, 6, 7, 9, 11])
}

/// The flavour of major or minor a song is in, when someone has annotated it.
public enum ScaleMode: Int, Sendable {
    case major, minor, dorian, mixolydian, phrygian, lydian, harmonicMinor

    public var name: String {
        ["major", "minor", "Dorian", "Mixolydian", "Phrygian", "Lydian", "harmonic minor"][rawValue]
    }
    /// Anything other than plain major or minor.
    public var isModal: Bool { self != .major && self != .minor }
}

/// Every scale the app can show, for the "always show" list in Settings.
public enum ScaleKind: String, CaseIterable, Sendable, Identifiable {
    case minorPentatonic, blues, naturalMinor, dorian, phrygian, harmonicMinor
    case majorPentatonic, major, mixolydian, lydian

    public var id: String { rawValue }

    /// Whether it belongs to minor keys (otherwise major keys).
    public var isMinor: Bool {
        switch self {
        case .minorPentatonic, .blues, .naturalMinor, .dorian, .phrygian, .harmonicMinor: return true
        default: return false
        }
    }

    /// Name as it follows the root note, e.g. "harmonic minor" in "A harmonic minor".
    public var label: String {
        switch self {
        case .minorPentatonic: return "minor pentatonic"
        case .blues: return "blues"
        case .naturalMinor: return "natural minor"
        case .dorian: return "Dorian"
        case .phrygian: return "Phrygian"
        case .harmonicMinor: return "harmonic minor"
        case .majorPentatonic: return "major pentatonic"
        case .major: return "major"
        case .mixolydian: return "Mixolydian"
        case .lydian: return "Lydian"
        }
    }

    var type: ScaleType {
        switch self {
        case .minorPentatonic: return .minorPentatonic
        case .blues: return .blues
        case .naturalMinor: return .naturalMinor
        case .dorian: return .dorian
        case .phrygian: return .phrygian
        case .harmonicMinor: return .harmonicMinor
        case .majorPentatonic: return .majorPentatonic
        case .major: return .major
        case .mixolydian: return .mixolydian
        case .lydian: return .lydian
        }
    }

    var summary: String {
        switch self {
        case .minorPentatonic: return "Five notes, hard to go wrong"
        case .blues: return "Minor pentatonic plus the b5"
        case .naturalMinor: return "Full seven-note minor scale"
        case .dorian: return "Natural minor with a raised 6th"
        case .phrygian: return "Natural minor with a b2"
        case .harmonicMinor: return "Natural minor with a raised 7th"
        case .majorPentatonic: return "Five notes, hard to go wrong"
        case .major: return "Full seven-note major scale"
        case .mixolydian: return "Major scale with a b7"
        case .lydian: return "Major scale with a #4"
        }
    }
}

public enum Theory {
    /// Puts the user's pinned scales at the top of the suggestions for `key`.
    /// A pinned scale the app wouldn't have suggested is added, marked as pinned;
    /// one it would have is just moved up. Pins for the other kind of key
    /// (major scales in a minor key and the reverse) are left out.
    public static func applying(pinned: [ScaleKind], to suggestions: [ScaleSuggestion], key: MusicalKey) -> [ScaleSuggestion] {
        var rest = suggestions
        var top: [ScaleSuggestion] = []
        for kind in pinned where kind.isMinor == key.isMinor {
            let name = "\(key.tonicName) \(kind.label)"
            if let i = rest.firstIndex(where: { $0.name == name }) {
                top.append(rest.remove(at: i))
            } else if !top.contains(where: { $0.name == name }) {
                let flats = kind == .phrygian ? true : kind == .lydian ? false : key.prefersFlats
                top.append(ScaleSuggestion(
                    name: name,
                    notes: kind.type.intervals.map { Note.name(key.tonic + $0, flats: kind == .blues && $0 == 6 ? true : flats) },
                    pitchClasses: pcs(kind.type, root: key.tonic),
                    tip: "\(kind.summary). Pinned in Settings; the song itself didn't call for it"
                ))
            }
        }
        return top + rest
    }

    static func pcs(_ scale: ScaleType, root: Int) -> [Int] {
        scale.intervals.map { (($0 + root) % 12 + 12) % 12 }
    }

    static func notes(_ scale: ScaleType, root: Int, flats: Bool) -> [String] {
        scale.intervals.map { Note.name(root + $0, flats: flats) }
    }

    /// Where to put the root: low E string, plus the A string when the E position is high up.
    static func fretText(_ pc: Int) -> String {
        let fret = Note.lowEFret(pc)
        if fret < 3 { return "fret \(fret) or \(fret + 12) on the low E" }
        if fret >= 9 { return "fret \(fret) on the low E (or \((pc - 9 + 12) % 12) on the A string)" }
        return "fret \(fret) on the low E"
    }

    /// Scales to improvise with, most useful first. `chroma` lets us spot modal
    /// colour (a major 6th in a minor song suggests Dorian, a flat 7th in a major
    /// song suggests Mixolydian).
    /// `known` is the annotated mode when the song is in the lookup table. It
    /// settles the modal question, so nothing is guessed from the audio then.
    public static func suggestions(for key: MusicalKey, chroma: [Float]? = nil, known: ScaleMode? = nil) -> [ScaleSuggestion] {
        let t = key.tonic
        let flats = key.prefersFlats
        let name = key.tonicName
        func energy(_ interval: Int) -> Float { chroma?[(t + interval) % 12] ?? 0 }
        /// True when one note clearly shows up and clearly beats its neighbour, so
        /// we don't read modal colour into noise.
        func favours(_ a: Int, over b: Int) -> Bool { energy(a) > 0.2 && energy(a) > energy(b) * 1.5 }
        /// Offer a mode if it's the annotated one, or (with no annotation) if its
        /// characteristic note stands out in the audio.
        func offer(_ mode: ScaleMode, _ note: Int, over other: Int) -> Bool {
            known.map { $0 == mode } ?? favours(note, over: other)
        }
        func why(_ mode: ScaleMode, _ heard: String) -> String {
            known == mode ? "People who've worked this song out mark it as \(name) \(mode.name)" : heard
        }

        var out: [ScaleSuggestion] = []
        if key.isMinor {
            let rel = key.relative
            out.append(ScaleSuggestion(
                name: "\(name) minor pentatonic",
                notes: notes(.minorPentatonic, root: t, flats: flats),
                pitchClasses: pcs(.minorPentatonic, root: t),
                tip: "The safe bet. Box 1 with the root at \(fretText(t)). Same notes as \(rel.tonicName) major pentatonic"
            ))
            out.append(ScaleSuggestion(
                name: "\(name) blues",
                // The blue note is a flattened 5th, so it's always spelled as a flat.
                notes: ScaleType.blues.intervals.map { Note.name(t + $0, flats: $0 == 6 ? true : flats) },
                pitchClasses: pcs(.blues, root: t),
                tip: "Minor pentatonic plus the b5 (\(Note.name(t + 6, flats: true))). Use it as a passing note, don't sit on it"
            ))
            if offer(.dorian, 9, over: 8) {
                out.append(ScaleSuggestion(
                    name: "\(name) Dorian",
                    notes: notes(.dorian, root: t, flats: flats),
                pitchClasses: pcs(.dorian, root: t),
                    tip: why(.dorian, "Worth a try: there seems to be a major 6th (\(Note.name(t + 9, flats: flats))) in the song") + ". Natural minor with a raised 6th"
                ))
            }
            // Phrygian and Lydian only come from annotations. Guessed from audio they
            // were wrong about 85% of the time (see docs/MODELS.md).
            if known == .phrygian {
                out.append(ScaleSuggestion(
                    name: "\(name) Phrygian",
                    notes: notes(.phrygian, root: t, flats: true),
                pitchClasses: pcs(.phrygian, root: t),
                    tip: why(.phrygian, "") + ". Natural minor with a b2 (\(Note.name(t + 1, flats: true))): dark, Spanish or metal sounding"
                ))
            }
            if known != .dorian && known != .phrygian {
            out.append(ScaleSuggestion(
                name: "\(name) natural minor",
                notes: notes(.naturalMinor, root: t, flats: flats),
                pitchClasses: pcs(.naturalMinor, root: t),
                tip: "Full seven-note scale. Same notes as \(rel.tonicName) major"
            ))
            }
            if offer(.harmonicMinor, 11, over: 10) {
                out.append(ScaleSuggestion(
                    name: "\(name) harmonic minor",
                    notes: notes(.harmonicMinor, root: t, flats: flats),
                pitchClasses: pcs(.harmonicMinor, root: t),
                    tip: why(.harmonicMinor, "There seems to be a raised 7th (\(Note.name(t + 11, flats: flats))) in there, probably a major V chord") + ". Try this over that chord"
                ))
            }
        } else {
            let rel = key.relative
            out.append(ScaleSuggestion(
                name: "\(name) major pentatonic",
                notes: notes(.majorPentatonic, root: t, flats: flats),
                pitchClasses: pcs(.majorPentatonic, root: t),
                tip: "Same shape as \(rel.tonicName) minor pentatonic at \(fretText(rel.tonic)), just treat \(name) as home"
            ))
            if offer(.mixolydian, 10, over: 11) {
                out.append(ScaleSuggestion(
                    name: "\(name) Mixolydian",
                    notes: notes(.mixolydian, root: t, flats: flats),
                pitchClasses: pcs(.mixolydian, root: t),
                    tip: why(.mixolydian, "Worth a try: there seems to be a flat 7th (\(Note.name(t + 10, flats: flats))) in the song, common in rock and blues") + ". Major scale with a b7"
                ))
                out.append(ScaleSuggestion(
                    name: "\(name) minor pentatonic",
                    notes: notes(.minorPentatonic, root: t, flats: minorFlats(t)),
                pitchClasses: pcs(.minorPentatonic, root: t),
                    tip: "For a bluesier, rockier sound. Root at \(fretText(t)). Mix it with the major pentatonic"
                ))
            }
            if known == .lydian {
                out.append(ScaleSuggestion(
                    name: "\(name) Lydian",
                    notes: notes(.lydian, root: t, flats: false),
                pitchClasses: pcs(.lydian, root: t),
                    tip: why(.lydian, "") + ". Major scale with a #4 (\(Note.name(t + 6, flats: false))): bright, floaty, film-score sounding"
                ))
            }
            if known != .mixolydian && known != .lydian {
            out.append(ScaleSuggestion(
                name: "\(name) major",
                notes: notes(.major, root: t, flats: flats),
                pitchClasses: pcs(.major, root: t),
                tip: "Full seven-note scale. Same notes as \(rel.tonicName) natural minor"
            ))
            }
        }
        // An annotated mode is the best answer, so it goes first.
        if let known, known.isModal, let i = out.firstIndex(where: { $0.name == "\(name) \(known.name)" }) {
            out.insert(out.remove(at: i), at: 0)
        }
        return out
    }

    private static func minorFlats(_ tonic: Int) -> Bool { MusicalKey(tonic: tonic, isMinor: true).prefersFlats }

    /// The diatonic triads for the key, in scale-degree order.
    public static func diatonicChords(for key: MusicalKey) -> [(numeral: String, chord: String)] {
        let flats = key.prefersFlats
        let steps = key.isMinor ? ScaleType.naturalMinor.intervals : ScaleType.major.intervals
        let qualities = key.isMinor
            ? ["m", "dim", "", "m", "m", "", ""]
            : ["", "m", "m", "", "", "m", "dim"]
        let numerals = key.isMinor
            ? ["i", "ii°", "III", "iv", "v", "VI", "VII"]
            : ["I", "ii", "iii", "IV", "V", "vi", "vii°"]
        return (0..<7).map { i in
            (numerals[i], Note.name(key.tonic + steps[i], flats: flats) + qualities[i])
        }
    }
}
