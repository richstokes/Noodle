import XCTest
@testable import NoodleCore

/// The shapes are typed in by hand, so check every chord they produce.
final class ChordTests: XCTestCase {
    private func forEveryVoicing(_ check: (Chord, ChordVoicing, String) -> Void) {
        for quality in ChordQuality.allCases {
            for root in 0..<12 {
                let chord = Chord(root: root, quality: quality)
                for v in chord.voicings { check(chord, v, "\(chord.name) \(v.tab)") }
            }
        }
    }

    func testEveryChordHasAFewPositions() {
        for quality in ChordQuality.allCases {
            for root in 0..<12 {
                let chord = Chord(root: root, quality: quality)
                XCTAssertGreaterThanOrEqual(chord.voicings.count, 2, chord.name)
                XCTAssertEqual(Set(chord.voicings.map(\.frets)).count, chord.voicings.count, "\(chord.name) repeats a shape")
            }
        }
    }

    func testNotesAreRight() {
        forEveryVoicing { chord, v, name in
            XCTAssertEqual(v.frets.count, 6, name)
            let played = (0..<6).compactMap(v.pitchClass)
            XCTAssertEqual(played.first, chord.root, "\(name): root isn't in the bass")
            let missing = Set(chord.pitchClasses).subtracting(played)
            let extra = Set(played).subtracting(chord.pitchClasses)
            XCTAssertEqual(extra, [], "\(name): wrong notes")
            // Only a perfect 5th can be left out.
            XCTAssertTrue(missing.isSubset(of: [(chord.root + 7) % 12]), "\(name): missing \(missing)")
        }
    }

    func testFingersArePlayable() {
        forEveryVoicing { _, v, name in
            XCTAssertEqual(v.fingers.count, 6, name)
            var fretOf: [Int: Int] = [:]
            for (fret, finger) in zip(v.frets, v.fingers) {
                XCTAssertEqual((fret ?? 0) > 0, finger > 0, "\(name): fingers don't match frets")
                guard let fret, finger > 0 else { continue }
                XCTAssertEqual(fretOf[finger] ?? fret, fret, "\(name): finger \(finger) is on two frets")
                fretOf[finger] = fret
            }
            let order = fretOf.sorted { $0.key < $1.key }.map(\.value)
            XCTAssertEqual(order, order.sorted(), "\(name): fingers are crossed")
            // Five frets is the limit, for the add9 stretch (x35753).
            XCTAssertLessThanOrEqual((order.last ?? 0) - (order.first ?? 0), 4, "\(name): too much of a stretch")
            for barre in v.barres {
                for string in barre.strings {
                    XCTAssertGreaterThanOrEqual(v.frets[string] ?? 99, barre.fret, "\(name): barre covers a lower note")
                }
            }
        }
    }

    func testPianoVoicings() {
        for quality in ChordQuality.allCases {
            for root in 0..<12 {
                let chord = Chord(root: root, quality: quality)
                XCTAssertEqual(chord.pianoVoicings.count, chord.pitchClasses.count)
                for v in chord.pianoVoicings {
                    let name = "\(chord.name) \(v.name)"
                    XCTAssertEqual(Set(v.notes.map { $0 % 12 }), Set(chord.pitchClasses), name)
                    XCTAssertEqual(v.notes[0], chord.pitchClasses[v.inversion], name)
                    XCTAssertLessThan(v.notes.last! - v.notes[0], 12, name)
                    XCTAssertEqual(v.fingers.count, v.notes.count, name)
                    XCTAssertEqual(v.fingers, Array(Set(v.fingers)).sorted(), "\(name): fingers are crossed")
                    // The diagram draws 11 white keys from the C or F below.
                    XCTAssertLessThanOrEqual(v.notes.last!, v.notes[0] < 5 ? 17 : 23, name)
                }
            }
        }
        XCTAssertEqual(Chord(root: 0, quality: .major).pianoVoicings.map(\.fingers), [[1, 3, 5], [1, 2, 5], [1, 3, 5]])
    }

    func testSpelling() {
        XCTAssertEqual(Chord(root: 0, quality: .minor).notes, ["C", "Eb", "G"])
        XCTAssertEqual(Chord(root: 9, quality: .dominant7).notes, ["A", "C#", "E", "G"])
        XCTAssertEqual(Chord(root: 1, quality: .minor).name, "C#m")
        XCTAssertEqual(Chord(root: 1, quality: .major).notes, ["Db", "F", "Ab"])
        XCTAssertEqual(Chord(root: 0, quality: .diminished7).notes, ["C", "Eb", "Gb", "A"])
    }

    func testDiatonicChords() {
        XCTAssertEqual(Theory.diatonicChords(for: MusicalKey(tonic: 4, isMinor: true)).map(\.chord.name),
                       ["Em", "F#dim", "G", "Am", "Bm", "C", "D"])
    }

    func testFamiliarChordsComeFirst() {
        XCTAssertEqual(Chord(root: 0, quality: .major).voicings.first?.tab, "x32010")
        XCTAssertEqual(Chord(root: 11, quality: .minor).voicings.first?.tab, "x24432")
        XCTAssertEqual(Chord(root: 5, quality: .major).voicings.first?.tab, "133211")
    }
}
