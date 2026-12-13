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
}

public enum Theory {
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
    public static func suggestions(for key: MusicalKey, chroma: [Float]? = nil) -> [ScaleSuggestion] {
        let t = key.tonic
        let flats = key.prefersFlats
        let name = key.tonicName
        func energy(_ interval: Int) -> Float { chroma?[(t + interval) % 12] ?? 0 }
        /// True when one note clearly shows up and clearly beats its neighbour, so
        /// we don't read modal colour into noise.
        func favours(_ a: Int, over b: Int) -> Bool { energy(a) > 0.2 && energy(a) > energy(b) * 1.5 }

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
                notes: notes(.blues, root: t, flats: flats),
                pitchClasses: pcs(.blues, root: t),
                tip: "Minor pentatonic plus the b5 (\(Note.name(t + 6, flats: flats))). Use it as a passing note, don't sit on it"
            ))
            if favours(9, over: 8) {
                out.append(ScaleSuggestion(
                    name: "\(name) Dorian",
                    notes: notes(.dorian, root: t, flats: flats),
                pitchClasses: pcs(.dorian, root: t),
                    tip: "The song leans on a major 6th (\(Note.name(t + 9, flats: flats))), so Dorian should fit better than natural minor"
                ))
            }
            out.append(ScaleSuggestion(
                name: "\(name) natural minor",
                notes: notes(.naturalMinor, root: t, flats: flats),
                pitchClasses: pcs(.naturalMinor, root: t),
                tip: "Full seven-note scale. Same notes as \(rel.tonicName) major"
            ))
            if favours(11, over: 10) {
                out.append(ScaleSuggestion(
                    name: "\(name) harmonic minor",
                    notes: notes(.harmonicMinor, root: t, flats: flats),
                pitchClasses: pcs(.harmonicMinor, root: t),
                    tip: "There's a raised 7th (\(Note.name(t + 11, flats: flats))) in there, probably a major V chord. Try this over it"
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
            if favours(10, over: 11) {
                out.append(ScaleSuggestion(
                    name: "\(name) Mixolydian",
                    notes: notes(.mixolydian, root: t, flats: flats),
                pitchClasses: pcs(.mixolydian, root: t),
                    tip: "The song uses a flat 7th (\(Note.name(t + 10, flats: flats))), very common in rock. Major scale with a b7"
                ))
                out.append(ScaleSuggestion(
                    name: "\(name) minor pentatonic",
                    notes: notes(.minorPentatonic, root: t, flats: minorFlats(t)),
                pitchClasses: pcs(.minorPentatonic, root: t),
                    tip: "For a bluesier, rockier sound. Root at \(fretText(t)). Mix it with the major pentatonic"
                ))
            }
            out.append(ScaleSuggestion(
                name: "\(name) major",
                notes: notes(.major, root: t, flats: flats),
                pitchClasses: pcs(.major, root: t),
                tip: "Full seven-note scale. Same notes as \(rel.tonicName) natural minor"
            ))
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
