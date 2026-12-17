import NoodleCore
import SwiftUI

/// What the Chordbook window is showing; remembered between launches.
enum Chordbook {
    static let windowID = "chordbook"
    static let rootKey = "chordbookRoot"
    static let qualityKey = "chordbookQuality"
    static let positionKey = "chordbookPosition"

    /// Sets the chord the window shows, whether or not it's open yet.
    static func select(_ chord: Chord, position: Int) {
        let defaults = UserDefaults.standard
        defaults.set(chord.root, forKey: rootKey)
        defaults.set(chord.quality.rawValue, forKey: qualityKey)
        defaults.set(position, forKey: positionKey)
    }
}

/// Look up any chord, whatever song is playing. Opened from the Window menu.
struct ChordbookView: View {
    @AppStorage(Chordbook.rootKey) private var root = 0
    @AppStorage(Chordbook.qualityKey) private var quality = ChordQuality.major
    @AppStorage(Chordbook.positionKey) private var position = 0
    @AppStorage(Instrument.key) private var instrument = Instrument.guitar

    private var chord: Chord { Chord(root: root, quality: quality) }

    var body: some View {
        HStack(alignment: .top, spacing: 20) {
            VStack(alignment: .leading, spacing: 16) {
                InstrumentPicker()
                VStack(alignment: .leading, spacing: 6) {
                    Text("ROOT").font(.caption2).foregroundStyle(.secondary)
                    grid(columns: 4) {
                        ForEach(0..<12, id: \.self) { pc in
                            choice(rootLabel(pc), help: nil, selected: pc == root) { root = pc; position = 0 }
                        }
                    }
                }
                VStack(alignment: .leading, spacing: 6) {
                    Text("TYPE").font(.caption2).foregroundStyle(.secondary)
                    grid(columns: 3) {
                        ForEach(ChordQuality.allCases) { q in
                            choice(q.suffix.isEmpty ? "major" : q == .minor ? "minor" : q.suffix,
                                   help: q.label, selected: q == quality) { quality = q; position = 0 }
                        }
                    }
                }
            }
            .frame(width: 250)

            VStack(spacing: 16) {
                ChordPositions(chord: chord, position: $position, diagramHeight: instrument == .piano ? 170 : 250)
                if instrument == .piano { pianoThumbnails } else { guitarThumbnails }
            }
            // A keyboard needs more width than a chord box.
            .frame(width: instrument == .piano ? 470 : 370)
        }
        .padding(20)
        .fixedSize()
        .onChange(of: instrument) { position = 0 }
    }

    /// Every position at a glance. Click one to see it full size.
    private var guitarThumbnails: some View {
        let voicings = chord.voicings
        return grid(columns: 4) {
            ForEach(voicings.indices, id: \.self) { i in
                thumbnail(i, label: "Position \(i + 1)") {
                    ChordDiagram(voicing: voicings[i], chord: chord, compact: true).frame(height: 74)
                }
            }
        }
        // Two rows' worth, so the window doesn't change size from chord to chord.
        .frame(height: 174, alignment: .top)
    }

    private var pianoThumbnails: some View {
        let voicings = chord.pianoVoicings
        return grid(columns: 3) {
            ForEach(voicings.indices, id: \.self) { i in
                thumbnail(i, label: voicings[i].name) {
                    PianoChordDiagram(voicing: voicings[i], chord: chord, compact: true).frame(height: 52)
                }
            }
        }
        .frame(height: 130, alignment: .top)
    }

    private func thumbnail<Content: View>(_ i: Int, label: String, @ViewBuilder content: () -> Content) -> some View {
        Button { position = i } label: {
            content()
                .padding(5)
                .frame(maxWidth: .infinity)
                .background(i == position ? Color.accentColor.opacity(0.2) : Color.primary.opacity(0.05),
                            in: RoundedRectangle(cornerRadius: 6))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    private func grid<Content: View>(columns: Int, @ViewBuilder content: () -> Content) -> some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: columns), spacing: 6, content: content)
    }

    private func choice(_ label: String, help: String?, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(label)
                .font(.callout.weight(.medium))
                .foregroundStyle(selected ? Color.white : Color.primary)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 6)
                .background(selected ? Color.accentColor : Color.primary.opacity(0.07), in: RoundedRectangle(cornerRadius: 6))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(help ?? "")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func rootLabel(_ pc: Int) -> String {
        let sharp = Note.name(pc, flats: false), flat = Note.name(pc, flats: true)
        return sharp == flat ? sharp : "\(sharp)/\(flat)"
    }
}

/// The pop-up for a chord clicked in the song's key.
struct ChordPopover: View {
    let chord: Chord
    @State private var position = 0
    @AppStorage(Instrument.key) private var instrument = Instrument.guitar
    @Environment(\.openWindow) private var openWindow
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 14) {
            ChordPositions(chord: chord, position: $position, diagramHeight: instrument == .piano ? 150 : 210)
            Button("Open in Chordbook") {
                Chordbook.select(chord, position: position)
                dismiss()
                openWindow(id: Chordbook.windowID)
            }
            .controlSize(.small)
        }
        .padding(16)
        .frame(width: instrument == .piano ? 440 : 340)
    }
}

/// A chord's name, notes and one fingering, with arrows to step through the rest.
/// Drawn for whichever instrument is chosen: positions on guitar, inversions on piano.
struct ChordPositions: View {
    let chord: Chord
    @Binding var position: Int
    let diagramHeight: CGFloat
    @AppStorage(Instrument.key) private var instrument = Instrument.guitar

    var body: some View {
        let guitar = chord.voicings, piano = chord.pianoVoicings
        let count = instrument == .piano ? piano.count : guitar.count
        let index = min(max(position, 0), count - 1)
        VStack(spacing: 10) {
            VStack(spacing: 2) {
                Text(chord.name).font(.system(size: 28, weight: .semibold))
                Text("\(chord.longName) · \(chord.notes.joined(separator: " "))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            HStack(spacing: 8) {
                step("chevron.left", "Previous position", .leftArrow, to: (index + count - 1) % count)
                Group {
                    if instrument == .piano {
                        PianoChordDiagram(voicing: piano[index], chord: chord)
                    } else {
                        ChordDiagram(voicing: guitar[index], chord: chord)
                    }
                }
                .frame(height: diagramHeight)
                .frame(maxWidth: .infinity)
                step("chevron.right", "Next position", .rightArrow, to: (index + 1) % count)
            }
            VStack(spacing: 2) {
                if instrument == .piano {
                    Text("\(piano[index].name) · \(index + 1) of \(count)").font(.callout)
                    Text("Right-hand fingers, thumb is 1").font(.caption).foregroundStyle(.secondary)
                } else {
                    let voicing = guitar[index]
                    Text("\(voicing.isOpen ? "Open chord" : "Fret \(voicing.position)") · \(index + 1) of \(count)")
                        .font(.callout)
                    Text(voicing.tab)
                        .font(.system(.caption, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                        .help("Frets from the low E string to the high E. x means don't play it.")
                }
            }
        }
    }

    private func step(_ icon: String, _ label: String, _ key: KeyEquivalent, to target: Int) -> some View {
        Button { position = target } label: {
            Image(systemName: icon)
                .font(.title3.weight(.semibold))
                .frame(width: 30, height: 60)
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .keyboardShortcut(key, modifiers: [])
        .help("\(label) (arrow keys work too)")
        .accessibilityLabel(label)
    }
}

/// A chord on the keyboard: finger numbers on the keys, note names underneath.
struct PianoChordDiagram: View {
    let voicing: PianoVoicing
    let chord: Chord
    /// Thumbnail: just the marked keys.
    var compact = false

    private let whiteKeys = 11
    /// Start on the C or F below the chord. Eleven white keys from there always fit it.
    private var start: Int { (voicing.notes.first ?? 0) < 5 ? 0 : 5 }

    private var marks: [Int: PianoKeyboard.Mark] {
        Dictionary(uniqueKeysWithValues: zip(voicing.notes, voicing.fingers).map { note, finger in
            (note, .init(label: compact ? "" : "\(finger)", isRoot: note % 12 == chord.root))
        })
    }

    var body: some View {
        VStack(spacing: 4) {
            PianoKeyboard(marks: marks, start: start, whiteKeys: whiteKeys)
            if !compact {
                Canvas { ctx, size in
                    for note in voicing.notes {
                        let isRoot = note % 12 == chord.root
                        let x = 1 + PianoKeyboard.centre(of: note, start: start) * (size.width - 2) / CGFloat(whiteKeys)
                        ctx.draw(Text(chord.noteName(note % 12)).font(.system(size: 11, weight: isRoot ? .bold : .regular))
                            .foregroundColor(isRoot ? .accentColor : .secondary), at: CGPoint(x: x, y: size.height / 2))
                    }
                }
                .frame(height: 16)
            }
        }
        .accessibilityElement()
        .accessibilityLabel("\(chord.longName), \(voicing.name), \(voicing.notes.map { chord.noteName($0 % 12) }.joined(separator: " "))")
    }
}

/// A standard chord box: low E on the left, nut at the top, finger numbers in
/// the dots. Roots are solid, as on the fretboard.
struct ChordDiagram: View {
    let voicing: ChordVoicing
    let chord: Chord
    /// Thumbnail: no finger numbers or note names.
    var compact = false

    var body: some View {
        Canvas { ctx, size in
            let highest = voicing.frets.compactMap { $0 }.max() ?? 0
            // Anything that fits by the nut is drawn from the nut.
            let first = highest <= 4 ? 1 : voicing.position
            let rows = max(4, highest - first + 1)

            let header: CGFloat = compact ? 11 : 24
            let footer: CGFloat = compact ? 3 : 24
            let labelWidth: CGFloat = compact ? 17 : 48    // the "5fr" on the left
            let rowHeight = (size.height - header - footer) / CGFloat(rows)
            let gap = min((size.width - labelWidth * 2) / 5, rowHeight * 0.95)
            let left = (size.width - gap * 5) / 2
            let radius = min(gap, rowHeight) * 0.4
            func x(_ string: Int) -> CGFloat { left + CGFloat(string) * gap }
            func y(_ fret: Int) -> CGFloat { header + (CGFloat(fret - first) + 0.5) * rowHeight }
            func circle(_ centre: CGPoint, _ r: CGFloat) -> Path {
                Path(ellipseIn: CGRect(x: centre.x - r, y: centre.y - r, width: r * 2, height: r * 2))
            }

            // Frets and strings
            for row in 0...rows {
                let lineY = header + CGFloat(row) * rowHeight
                var line = Path()
                line.move(to: CGPoint(x: x(0), y: lineY))
                line.addLine(to: CGPoint(x: x(5), y: lineY))
                ctx.stroke(line, with: .color(.secondary.opacity(0.5)), lineWidth: 1)
            }
            for string in 0..<6 {
                var line = Path()
                line.move(to: CGPoint(x: x(string), y: header))
                line.addLine(to: CGPoint(x: x(string), y: header + CGFloat(rows) * rowHeight))
                ctx.stroke(line, with: .color(.secondary.opacity(0.7)), lineWidth: compact ? 1 : 2 - CGFloat(string) * 0.2)
            }
            if first == 1 {
                let nut = CGRect(x: x(0) - 1, y: header - (compact ? 2 : 4), width: gap * 5 + 2, height: compact ? 3 : 5)
                ctx.fill(Path(roundedRect: nut, cornerRadius: 1), with: .color(.primary.opacity(0.75)))
            } else {
                ctx.draw(Text(compact ? "\(first)" : "\(first)fr").font(.system(size: compact ? 9 : 12)).foregroundColor(.secondary),
                         at: CGPoint(x: x(0) - radius - (compact ? 2 : 5), y: y(first)), anchor: .trailing)
            }

            // Barres go behind the dots
            for barre in voicing.barres {
                let rect = CGRect(x: x(barre.strings.lowerBound), y: y(barre.fret) - radius * 0.55,
                                  width: gap * CGFloat(barre.strings.count - 1), height: radius * 1.1)
                ctx.fill(Path(rect), with: .color(.accentColor.opacity(0.45)))
            }

            for string in 0..<6 {
                let above = CGPoint(x: x(string), y: header - (compact ? 6.5 : 14))
                guard let fret = voicing.frets[string], let pc = voicing.pitchClass(string: string) else {
                    ctx.draw(Text("×").font(.system(size: compact ? 9 : 16)).foregroundColor(.secondary), at: above)
                    continue
                }
                let isRoot = pc == chord.root
                if fret == 0 {
                    let ring = circle(above, compact ? 2 : 5)
                    if isRoot { ctx.fill(ring, with: .color(.accentColor)) }
                    ctx.stroke(ring, with: .color(isRoot ? .accentColor : .secondary), lineWidth: compact ? 1 : 1.5)
                } else {
                    let centre = CGPoint(x: x(string), y: y(fret))
                    let dot = circle(centre, radius)
                    ctx.fill(dot, with: .color(isRoot ? .accentColor : Color(nsColor: .windowBackgroundColor)))
                    ctx.stroke(dot, with: .color(.accentColor), lineWidth: compact ? 1 : 1.5)
                    if !compact {
                        ctx.draw(Text("\(voicing.fingers[string])")
                            .font(.system(size: radius * 1.05, weight: .semibold))
                            .foregroundColor(isRoot ? .white : .primary), at: centre)
                    }
                }
                if !compact {
                    ctx.draw(Text(chord.noteName(pc)).font(.system(size: 11, weight: isRoot ? .bold : .regular))
                        .foregroundColor(isRoot ? .accentColor : .secondary),
                        at: CGPoint(x: x(string), y: size.height - 8))
                }
            }
        }
        .accessibilityElement()
        .accessibilityLabel("\(chord.longName), frets \(voicing.frets.map { $0.map(String.init) ?? "muted" }.joined(separator: " "))")
    }
}
