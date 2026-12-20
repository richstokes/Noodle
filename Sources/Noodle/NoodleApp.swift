import NoodleCore
import SwiftUI

@main
struct NoodleApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var model = AppModel()
    @AppStorage(KeepOnTop.key) private var keepOnTop = false

    var body: some Scene {
        Window("Noodle", id: "main") {
            ContentView()
                .environmentObject(model)
                .keepsOnTop()
        }
        .defaultSize(width: 680, height: 820)
        .windowResizability(.contentMinSize)
        .commands {
            CommandGroup(replacing: .appInfo) {
                Button("About Noodle") { AppDelegate.showAbout() }
            }
            CommandGroup(after: .windowSize) {
                Toggle("Keep on Top", isOn: $keepOnTop)
                    .keyboardShortcut("t", modifiers: [.command, .option])
            }
        }

        // SwiftUI lists this in the Window menu by itself.
        Window("Chordbook", id: Chordbook.windowID) { ChordbookView().keepsOnTop() }
            .windowResizability(.contentSize)
            .keyboardShortcut("b", modifiers: .command)

        Settings { SettingsView() }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.activate(ignoringOtherApps: true)
    }

    /// The standard About panel, with a link to the repo under the version.
    static func showAbout() {
        let repo = "https://github.com/richstokes/Noodle"
        let centred = NSMutableParagraphStyle()
        centred.alignment = .center
        let credits = NSAttributedString(string: "github.com/richstokes/Noodle", attributes: [
            .link: URL(string: repo)!,
            .font: NSFont.systemFont(ofSize: NSFont.smallSystemFontSize),
            .paragraphStyle: centred,
        ])
        NSApp.orderFrontStandardAboutPanel(options: [.credits: credits])
        NSApp.activate(ignoringOtherApps: true)
    }
}

/// Floats Noodle's windows above other apps, so it stays in view while you
/// play along with something else in front. One setting, remembered.
enum KeepOnTop {
    static let key = "keepOnTop"
}

/// Applies the setting to whichever window the view ends up in.
private struct KeepOnTopModifier: ViewModifier {
    @AppStorage(KeepOnTop.key) private var keepOnTop = false

    func body(content: Content) -> some View {
        content.background(WindowLevel(floating: keepOnTop))
    }

    private struct WindowLevel: NSViewRepresentable {
        let floating: Bool

        func makeNSView(context: Context) -> NSView { NSView() }
        func updateNSView(_ view: NSView, context: Context) {
            // The view isn't in its window yet the first time round.
            DispatchQueue.main.async { view.window?.level = floating ? .floating : .normal }
        }
    }
}

extension View {
    func keepsOnTop() -> some View { modifier(KeepOnTopModifier()) }
}

struct ContentView: View {
    @EnvironmentObject var model: AppModel
    @AppStorage(KeepOnTop.key) private var keepOnTop = false

    var body: some View {
        // The content scrolls when the window is short.
        GeometryReader { geo in
            ScrollView(.vertical) {
                content
                    .padding(16)
                    .frame(maxWidth: 1400, alignment: .leading)
                    .frame(maxWidth: .infinity, minHeight: geo.size.height, alignment: .top)
            }
        }
        .frame(minWidth: 480, minHeight: 420)
        // The song lives in the title bar, with the actions beside it.
        .navigationTitle(model.track?.title ?? "Noodle")
        .navigationSubtitle(model.track?.artist ?? "")
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                if model.paused {
                    Label("Paused", systemImage: "pause.fill")
                        .labelStyle(.titleAndIcon)
                        .foregroundStyle(.secondary)
                } else if model.listening {
                    Label("Listening to \(model.source.rawValue)", systemImage: "waveform")
                        .labelStyle(.titleAndIcon)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .help("Hearing the song as \(model.source.rawValue) plays it. The result firms up as more of the song goes by.")
                }
                Toggle(isOn: $keepOnTop) { Label("Keep on Top", systemImage: keepOnTop ? "pin.fill" : "pin") }
                    .help(keepOnTop ? "Stop keeping Noodle above other windows" : "Keep Noodle above other windows")
                SettingsLink { Label("Settings", systemImage: "gearshape") }
                    .help("Choose scales to always show")
                Button { model.refresh() } label: { Label("Refresh", systemImage: "arrow.clockwise") }
                    .help("Check what's playing")
                Button { model.reanalyze() } label: { Label("Re-analyse", systemImage: "waveform.badge.magnifyingglass") }
                    .help("Forget what's been heard of this song and analyse it again")
                    .disabled(model.track == nil)
            }
        }
    }

    @ViewBuilder
    private var content: some View {
        VStack(alignment: .leading, spacing: 14) {
            switch model.phase {
            case .idle(let message):
                Text(message).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            case .loading:
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Getting a first guess from preview clips…").foregroundStyle(.secondary)
                }
            case .failed(let message):
                ListeningView(reason: message)
            case .ready(let report):
                ReportView(report: report)
            }
            if let problem = model.captureProblem {
                Label(problem, systemImage: "speaker.slash")
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

}

/// What scales and chords are drawn on. One setting for the whole app.
enum Instrument: String {
    case guitar, piano
    static let key = "instrument"
}

struct InstrumentPicker: View {
    @AppStorage(Instrument.key) private var instrument = Instrument.guitar

    var body: some View {
        Picker("Instrument", selection: $instrument) {
            Text("Guitar").tag(Instrument.guitar)
            Text("Piano").tag(Instrument.piano)
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .controlSize(.small)
        .fixedSize()
    }
}

/// Shown while there's no result yet because the preview clips came to nothing
/// and the key has to come from the song as it plays.
struct ListeningView: View {
    @EnvironmentObject var model: AppModel
    /// Why there was no first guess, e.g. "Couldn't find a preview clip for this song".
    let reason: String

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if model.paused {
                Label("Press play in \(model.source.rawValue) and Noodle will work out the key", systemImage: "pause.fill")
                    .font(.headline)
            } else {
                // The tap fills up on its own queue, so ask it how far along it is.
                TimelineView(.periodic(from: .now, by: 0.5)) { _ in
                    let progress = model.liveProgress()
                    VStack(alignment: .leading, spacing: 10) {
                        Label("Listening to \(model.source.rawValue) to work out the key and tempo", systemImage: "waveform")
                            .font(.headline)
                            .symbolEffect(.variableColor.iterative, options: .repeating)
                        if progress.fraction > 0 {
                            ProgressView(value: progress.fraction)
                            Text("About \(progress.secondsLeft) second\(progress.secondsLeft == 1 ? "" : "s") to go")
                                .font(.callout)
                                .monospacedDigit()
                        } else {
                            ProgressView().progressViewStyle(.linear)
                            Text("Waiting to hear the song. It takes about 20 seconds once it does")
                                .font(.callout)
                        }
                    }
                }
            }
            Text("\(reason), so there's no quick first guess. Noodle is using the song itself as it plays.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .card()
    }
}

/// The scales the user always wants to see, stored as a comma-separated list.
enum PinnedScales {
    static let key = "pinnedScales"
    static func decode(_ s: String) -> [ScaleKind] {
        let chosen = Set(s.split(separator: ",").compactMap { ScaleKind(rawValue: String($0)) })
        return ScaleKind.allCases.filter(chosen.contains)        // keep a steady order
    }
    static func encode(_ kinds: Set<ScaleKind>) -> String {
        ScaleKind.allCases.filter(kinds.contains).map(\.rawValue).joined(separator: ",")
    }
}

struct SettingsView: View {
    @AppStorage(PinnedScales.key) private var stored = ""

    var body: some View {
        Form {
            Section {
                ForEach(ScaleKind.allCases.filter(\.isMinor)) { toggle($0) }
            } header: {
                Text("Always show in minor keys")
            }
            Section {
                ForEach(ScaleKind.allCases.filter { !$0.isMinor }) { toggle($0) }
            } header: {
                Text("Always show in major keys")
            } footer: {
                Text("Pinned scales are always listed under \"Scales to try\", after the ones the song suggests. Click one to show it on the fretboard. This only changes what you see. It doesn't affect how the key is worked out.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .formStyle(.grouped)
        .frame(width: 380)
        .fixedSize(horizontal: false, vertical: true)
    }

    private func toggle(_ kind: ScaleKind) -> some View {
        Toggle(kind.label.prefix(1).uppercased() + kind.label.dropFirst(), isOn: Binding(
            get: { PinnedScales.decode(stored).contains(kind) },
            set: { on in
                var set = Set(PinnedScales.decode(stored))
                if on { set.insert(kind) } else { set.remove(kind) }
                stored = PinnedScales.encode(set)
            }))
    }
}

/// A subtle rounded panel that groups one section of the window.
private struct Card: ViewModifier {
    func body(content: Content) -> some View {
        content
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 10))
    }
}

extension View {
    fileprivate func card() -> some View { modifier(Card()) }
}

struct ReportView: View {
    @EnvironmentObject var model: AppModel
    let report: SongReport

    private var analysis: AudioAnalysis { report.analysis }
    private var key: MusicalKey { model.activeKey ?? analysis.key }
    @State private var selectedScaleID: String?
    /// Numeral of the chord whose fingering is popped up.
    @State private var openChord: String?
    /// Guitar neck or piano keyboard; remembered between launches.
    @AppStorage(Instrument.key) private var instrument = Instrument.guitar
    /// Show one position of the scale only; remembered between launches.
    @AppStorage("onePosition") private var onePosition = false
    @AppStorage("showDetails") private var showDetails = false
    @AppStorage(PinnedScales.key) private var pinnedScales = ""

    private var suggestions: [ScaleSuggestion] { 
        // The annotated mode only applies while the annotated key is the one showing.
        let detected = Theory.suggestions(for: key, chroma: analysis.chroma, known: model.known.flatMap { $0.key == key ? $0.mode : nil })
        return Theory.applying(pinned: PinnedScales.decode(pinnedScales), to: detected, key: key)
    }
    private var selectedScale: ScaleSuggestion? {
        suggestions.first { $0.id == selectedScaleID } ?? suggestions.first
    }

    var body: some View {
        // Always stacked, so extra window width goes to the fretboard.
        VStack(alignment: .leading, spacing: 12) { summary; fretboard; scales.card(); chords.card(); details }
    }

    private var summary: some View {
        VStack(alignment: .leading, spacing: 12) {
            keyAndTempo
            if analysis.keyConfidence < 0.5 && model.known == nil { alternatives }
            if abs(analysis.tuningCents) > 30 {
                Label(String(format: "Recording is ~%.0f cents %@ concert pitch. You may need to retune to play along.",
                             abs(analysis.tuningCents), analysis.tuningCents > 0 ? "sharp of" : "flat of"),
                      systemImage: "tuningfork")
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .card()
    }

    @ViewBuilder private var fretboard: some View {
            if let scale = selectedScale {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text(scale.name.uppercased()).font(.caption2).foregroundStyle(.secondary)
                        Spacer()
                        Toggle("One position", isOn: $onePosition)
                            .toggleStyle(.checkbox)
                            .controlSize(.small)
                            .help("Show just the classic first position of the scale, not every note on the neck.")
                        InstrumentPicker()
                    }
                    if instrument == .piano {
                        PianoView(pitchClasses: scale.pitchClasses, flats: key.prefersFlats, oneOctave: onePosition)
                    } else {
                        FretboardView(pitchClasses: scale.pitchClasses, flats: key.prefersFlats, onePosition: onePosition)
                    }
                }
                .card()
            }
    }

    /// Where the answer came from and the raw note picture, tucked away by default.
    private var details: some View {
        DisclosureGroup(isExpanded: $showDetails) {
            VStack(alignment: .leading, spacing: 10) {
                ChromaView(chroma: analysis.chroma, key: key)
                Text(basis)
                    .fixedSize(horizontal: false, vertical: true)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                if matchDiffers(report) {
                    Text("Analysed: \(report.matchedArtist) - \(report.matchedTitle)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.top, 8)
        } label: {
            Text("DETAILS").font(.caption2).foregroundStyle(.secondary)
        }
        .card()
    }

    /// What the result is based on, e.g. "Based on 2 preview clips + 1:40 of the song · 84% confident".
    private var basis: String {
        var parts: [String] = []
        if analysis.clipCount > 0 {
            parts.append("\(analysis.clipCount) preview clip\(analysis.clipCount == 1 ? "" : "s")")
        }
        if analysis.liveSeconds > 0 {
            let s = Int(analysis.liveSeconds)
            parts.append(String(format: "%d:%02d of the song as it played", s / 60, s % 60))
        }
        return "Based on " + parts.joined(separator: " + ")
            + String(format: " · %.0f%% confident in %@", analysis.keyConfidence * 100, analysis.key.name)
            + knownNote
    }

    /// Says so when the key shown came from the annotated-songs table, not the audio.
    private var knownNote: String {
        guard let known = model.known else { return "" }
        var note = "\nKey is from Hooktheory, where people have worked this song out by hand"
        if known.key != analysis.key { note += " (the audio alone suggested \(analysis.key.name))" }
        if known.agreeing < known.sections { note += ". Some sections change key" }
        return note
    }

    /// Pick any key by hand. The choice is saved for this song.
    private var keyMenu: some View {
        Menu {
            if model.correction.key != nil {
                Button("Use detected (\((model.detectedKey ?? analysis.key).name))") { model.setKey(nil) }
                Divider()
            }
            ForEach([false, true], id: \.self) { minor in
                Menu(minor ? "Minor" : "Major") {
                    ForEach(0..<12, id: \.self) { tonic in
                        let k = MusicalKey(tonic: tonic, isMinor: minor)
                        Button(k.name) { model.setKey(k) }
                    }
                }
            }
        } label: {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(key.name).font(.system(size: 28, weight: .semibold))
                Image(systemName: "chevron.up.chevron.down").font(.caption).foregroundStyle(.secondary)
            }
            .contentShape(Rectangle())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Wrong key? Click to pick another. Remembered for this song.")
    }

    private var keyAndTempo: some View {
        HStack(alignment: .top, spacing: 36) {
            VStack(alignment: .leading, spacing: 2) {
                Text("KEY · \(keySource)").font(.caption2).foregroundStyle(.secondary)
                keyMenu
                Button("Relative: \(key.relative.name) (same notes)") { model.setKey(key.relative) }
                    .buttonStyle(.borderless)
                    .font(.caption)
                    .help("Switch to \(key.relative.name). Remembered for this song.")
            }
            VStack(alignment: .leading, spacing: 2) {
                Text("TEMPO").font(.caption2).foregroundStyle(.secondary)
                let bpm = analysis.bpm * model.tempoScale
                // The other plausible reading; clicking it swaps and remembers the choice.
                let otherScale = model.tempoScale != 1 ? 1.0 : (analysis.bpm >= 120 ? 0.5 : 2.0)
                let other = analysis.bpm * otherScale
                Text("\(Int(bpm.rounded())) BPM").font(.system(size: 28, weight: .semibold))
                Button("or \(Int(other.rounded())) \(other < bpm ? "half-time" : "double-time") · use this") {
                    model.setTempoScale(otherScale)
                }
                .buttonStyle(.borderless)
                .font(.caption)
            }
        }
    }

    /// Short note on where the key shown came from.
    private var keySource: String {
        if model.correction.key != nil { return "YOUR PICK" }
        if model.known != nil { return "WORKED OUT BY HAND" }
        return String(format: "%.0f%% SURE", analysis.keyConfidence * 100)
    }

    /// The runners-up, when the audio alone isn't convincing.
    private var alternatives: some View {
        HStack(spacing: 6) {
            Text("Not sure. Could be").font(.caption).foregroundStyle(.secondary)
            ForEach(analysis.candidates.prefix(4), id: \.key) { c in
                if c.key == key {
                    Button(c.key.shortName) { model.setKey(c.key) }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                } else {
                    Button(c.key.shortName) { model.setKey(c.key) }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                }
            }
        }
    }

    private var scales: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("SCALES TO TRY").font(.caption2).foregroundStyle(.secondary)
            Text("Click a scale to show it on the fretboard").font(.caption2).foregroundStyle(.tertiary)
            ForEach(suggestions) { s in
                let selected = s.id == selectedScale?.id
                VStack(alignment: .leading, spacing: 2) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(s.name).font(.callout.weight(.semibold))
                        Spacer()
                        Text(s.notes.joined(separator: " "))
                            .font(.system(.caption, design: .monospaced))
                            .foregroundStyle(.secondary)
                    }
                    Text(s.tip)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.vertical, 5)
                .padding(.horizontal, 8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(selected ? Color.accentColor.opacity(0.15) : Color.clear, in: RoundedRectangle(cornerRadius: 6))
                .contentShape(Rectangle())
                .onTapGesture { selectedScaleID = s.id }
            }
        }
    }

    private var chords: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("CHORDS IN THIS KEY").font(.caption2).foregroundStyle(.secondary)
            Text("Click a chord to see how to play it").font(.caption2).foregroundStyle(.tertiary)
            HStack(spacing: 4) {
                ForEach(Theory.diatonicChords(for: key), id: \.numeral) { c in
                    Button { openChord = c.numeral } label: {
                        VStack(spacing: 1) {
                            Text(c.chord.name).font(.callout.weight(.medium))
                            Text(c.numeral).font(.caption2).foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 4)
                        .background(openChord == c.numeral ? AnyShapeStyle(Color.accentColor.opacity(0.25)) : AnyShapeStyle(.quaternary.opacity(0.5)),
                                    in: RoundedRectangle(cornerRadius: 5))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .popover(isPresented: Binding(
                        get: { openChord == c.numeral },
                        set: { if !$0, openChord == c.numeral { openChord = nil } }), arrowEdge: .top) {
                        ChordPopover(chord: c.chord)
                    }
                }
            }
        }
        .onChange(of: key) { openChord = nil }
    }

    private func matchDiffers(_ r: SongReport) -> Bool {
        let norm: (String) -> String = { $0.lowercased().filter { $0.isLetter || $0.isNumber } }
        return norm(r.matchedTitle) != norm(r.track.title) || norm(r.matchedArtist) != norm(Self.firstArtist(r.track.artist))
    }

    private static func firstArtist(_ s: String) -> String {
        s.components(separatedBy: ", ").first ?? s
    }
}

/// How much each note shows up in the song, with the key's scale notes highlighted.
struct ChromaView: View {
    let chroma: [Float]
    let key: MusicalKey

    var body: some View {
        let scale = Set((key.isMinor ? [0, 2, 3, 5, 7, 8, 10] : [0, 2, 4, 5, 7, 9, 11]).map { ($0 + key.tonic) % 12 })
        VStack(alignment: .leading, spacing: 4) {
            Text("NOTES IN THE SONG").font(.caption2).foregroundStyle(.secondary)
            HStack(alignment: .bottom, spacing: 3) {
                ForEach(0..<12, id: \.self) { i in
                    let pc = (key.tonic + i) % 12
                    VStack(spacing: 2) {
                        RoundedRectangle(cornerRadius: 2)
                            .fill(pc == key.tonic ? Color.accentColor : scale.contains(pc) ? Color.accentColor.opacity(0.5) : Color.secondary.opacity(0.3))
                            .frame(height: max(2, CGFloat(chroma[pc]) * 40))
                        Text(Note.name(pc, flats: key.prefersFlats))
                            .font(.system(size: 9))
                            .foregroundStyle(scale.contains(pc) ? .primary : .secondary)
                    }
                    .frame(maxWidth: .infinity)
                }
            }
            .frame(height: 54, alignment: .bottom)
        }
    }
}

/// Two octaves of piano keyboard with the scale's notes marked. Roots are solid.
struct PianoView: View {
    let pitchClasses: [Int]
    let flats: Bool
    /// Mark one octave only, root to root.
    var oneOctave = false

    @State private var width: CGFloat = 620
    private let whiteKeys = 15                          // two octaves, finishing on a C

    private var marks: [Int: PianoKeyboard.Mark] {
        let root = pitchClasses.first
        var marks: [Int: PianoKeyboard.Mark] = [:]
        for semitone in 0...24 where pitchClasses.contains(semitone % 12) {
            if oneOctave, let root, !(root...(root + 12)).contains(semitone) { continue }
            marks[semitone] = .init(label: Note.name(semitone, flats: flats), isRoot: semitone % 12 == root)
        }
        return marks
    }

    var body: some View {
        PianoKeyboard(marks: marks, whiteKeys: whiteKeys)
            .frame(height: min(240, max(120, width / 4.5)))
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
    }
}

/// Draws a stretch of keyboard with some keys marked.
struct PianoKeyboard: View {
    struct Mark {
        var label: String
        var isRoot: Bool
    }
    /// Keyed by semitones above the first C.
    let marks: [Int: Mark]
    /// The first key drawn, in semitones above the first C. Has to be a white key.
    var start = 0
    let whiteKeys: Int

    static func isBlack(_ semitone: Int) -> Bool { [1, 3, 6, 8, 10].contains(semitone % 12) }

    /// Centre of a key, counted in white key widths from the left edge.
    static func centre(of semitone: Int, start: Int) -> CGFloat {
        let whitesBefore = CGFloat((start..<semitone).filter { !isBlack($0) }.count)
        return isBlack(semitone) ? whitesBefore : whitesBefore + 0.5
    }

    var body: some View {
        Canvas { ctx, size in
            let keyWidth = (size.width - 2) / CGFloat(whiteKeys)
            let blackWidth = keyWidth * 0.6
            let blackHeight = size.height * 0.6
            let radius = min(keyWidth * 0.36, blackWidth * 0.5 - 1, 16)

            func x(_ semitone: Int) -> CGFloat { 1 + Self.centre(of: semitone, start: start) * keyWidth }
            func mark(_ semitone: Int, y: CGFloat, onBlack: Bool) {
                guard let mark = marks[semitone] else { return }
                let rect = CGRect(x: x(semitone) - radius, y: y - radius, width: radius * 2, height: radius * 2)
                ctx.fill(Path(ellipseIn: rect), with: .color(mark.isRoot ? .accentColor : onBlack ? Color(white: 0.15) : .white))
                ctx.stroke(Path(ellipseIn: rect), with: .color(.accentColor), lineWidth: 1.5)
                ctx.draw(Text(mark.label)
                    .font(.system(size: radius * (mark.label.count == 1 ? 1.1 : 0.9), weight: .semibold))
                    .foregroundColor(mark.isRoot || onBlack ? .white : .black),
                    at: CGPoint(x: x(semitone), y: y))
            }

            var whites: [Int] = []
            var semitone = start
            while whites.count < whiteKeys {
                if !Self.isBlack(semitone) { whites.append(semitone) }
                semitone += 1
            }
            for key in whites {
                let rect = CGRect(x: x(key) - keyWidth / 2, y: 1, width: keyWidth, height: size.height - 2)
                let path = Path(roundedRect: rect, cornerRadius: 3)
                ctx.fill(path, with: .color(Color(white: 0.93)))
                ctx.stroke(path, with: .color(Color(white: 0.45)), lineWidth: 1)
                mark(key, y: size.height - radius - 8, onBlack: false)
            }
            for key in start..<(whites.last ?? start) where Self.isBlack(key) {
                let rect = CGRect(x: x(key) - blackWidth / 2, y: 1, width: blackWidth, height: blackHeight)
                ctx.fill(Path(roundedRect: rect, cornerRadius: 2), with: .color(Color(white: 0.1)))
                mark(key, y: blackHeight - radius - 5, onBlack: true)
            }
        }
    }
}

/// Standard-tuned neck with the scale's notes marked. Roots are solid.
struct FretboardView: View {
    let pitchClasses: [Int]
    let flats: Bool
    /// Show only the classic first position: the box with the root on the low E string.
    var onePosition = false

    @State private var width: CGFloat = 620
    private let fretCount = 24
    /// How many frets fit across the view before scrolling.
    private let visibleFrets = 15

    private var height: CGFloat { min(360, max(150, width / 3.5)) }
    /// Same sums as the drawing code, so exactly `visibleFrets` fit in the view
    /// and the rest of the neck is a sideways scroll away.
    private var neckWidth: CGFloat {
        let nutX = (height - 22) / 5.84 * 0.42 * 2 + 8
        return nutX + 6 + (width - nutX - 6) * CGFloat(fretCount) / CGFloat(visibleFrets)
    }

    /// Frets covered by the first position. Minor-type scales start on the root
    /// (index finger); seven-note ones reach a fret below it. Major-type scales
    /// put the root under the middle finger, so the box starts a fret lower.
    private var positionFrets: ClosedRange<Int>? {
        guard onePosition, let root = pitchClasses.first else { return nil }
        let minorType = pitchClasses.contains((root + 3) % 12) && !pitchClasses.contains((root + 4) % 12)
        var fret = (root - 4 + 12) % 12                  // root on the low E string
        let below = minorType ? (pitchClasses.count > 6 ? 1 : 0) : 1
        if fret - below < 0 { fret += 12 }
        return (fret - below)...(fret + (minorType ? 3 : 2))
    }
    // Open strings top to bottom as in tab: e B G D A E.
    private let openStrings = [4, 11, 7, 2, 9, 4]
    private let inlays = [3, 5, 7, 9, 12, 15, 17, 19, 21, 24]

    var body: some View {
        ScrollView(.horizontal) { neck.frame(width: neckWidth, height: height) }
            // Fade the right edge so it's clear the neck carries on.
            .mask(LinearGradient(stops: [.init(color: .black, location: 0), .init(color: .black, location: 0.955), .init(color: .clear, location: 1)],
                                 startPoint: .leading, endPoint: .trailing))
            // As tall as the neck, plus the scroll bar when macOS always shows one.
            // A fixed height here would squeeze the neck up into the controls above.
            .fixedSize(horizontal: false, vertical: true)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
    }

    private var neck: some View {
        Canvas { ctx, size in
            // Margins are sized from the note dots so the top string, the bottom
            // string and the open-string dots left of the nut all fit at any size.
            let stringGap = (size.height - 22) / 5.84
            let dot = stringGap * 0.42
            let top = dot + 2
            let nutX = dot * 2 + 8
            let fretWidth = (size.width - nutX - 6) / CGFloat(fretCount)
            func y(_ string: Int) -> CGFloat { top + CGFloat(string) * stringGap }
            func fretX(_ fret: Int) -> CGFloat { nutX + CGFloat(fret) * fretWidth }

            // The board: a darker slab a little taller than the strings span.
            let edge = dot * 0.75
            let board = CGRect(x: nutX, y: y(0) - edge, width: fretX(fretCount) - nutX, height: y(5) - y(0) + edge * 2)
            ctx.fill(Path(roundedRect: board, cornerRadius: 3), with: .color(.black.opacity(0.28)))

            // Inlays (soft, so they don't read as notes) and fret numbers
            for fret in inlays {
                let cx = fretX(fret) - fretWidth / 2
                let ys = fret % 12 == 0 ? [y(1) + stringGap / 2, y(3) + stringGap / 2] : [y(2) + stringGap / 2]
                let r = stringGap * 0.2
                for cy in ys {
                    ctx.fill(Path(ellipseIn: CGRect(x: cx - r, y: cy - r, width: r * 2, height: r * 2)), with: .color(.white.opacity(0.07)))
                }
                ctx.draw(Text("\(fret)").font(.system(size: 9, weight: fret % 12 == 0 ? .bold : .regular)).foregroundColor(.secondary),
                         at: CGPoint(x: cx, y: size.height - 6))
            }

            // Frets, then a solid nut
            for fret in 1...fretCount {
                var line = Path()
                line.move(to: CGPoint(x: fretX(fret), y: board.minY))
                line.addLine(to: CGPoint(x: fretX(fret), y: board.maxY))
                ctx.stroke(line, with: .color(.secondary.opacity(0.35)), lineWidth: 1)
            }
            ctx.fill(Path(roundedRect: CGRect(x: nutX - 2.5, y: board.minY, width: 5, height: board.height), cornerRadius: 1.5),
                     with: .color(.primary.opacity(0.75)))

            // Strings, thicker towards the low E
            for string in 0..<6 {
                var line = Path()
                line.move(to: CGPoint(x: nutX, y: y(string)))
                line.addLine(to: CGPoint(x: fretX(fretCount), y: y(string)))
                ctx.stroke(line, with: .color(.secondary.opacity(0.6)), lineWidth: 0.8 + CGFloat(string) * 0.3)
            }

            // Scale notes
            let root = pitchClasses.first
            let radius = min(dot, fretWidth * 0.42)
            for string in 0..<6 {
                for fret in 0...fretCount {
                    let pc = (openStrings[string] + fret) % 12
                    guard pitchClasses.contains(pc) else { continue }
                    if let frets = positionFrets, !frets.contains(fret) { continue }
                    let cx = fret == 0 ? nutX - radius - 5 : fretX(fret) - fretWidth / 2
                    let rect = CGRect(x: cx - radius, y: y(string) - radius, width: radius * 2, height: radius * 2)
                    let isRoot = pc == root
                    ctx.fill(Path(ellipseIn: rect), with: .color(isRoot ? .accentColor : Color(nsColor: .windowBackgroundColor)))
                    ctx.stroke(Path(ellipseIn: rect), with: .color(.accentColor), lineWidth: 1.5)
                    ctx.draw(Text(Note.name(pc, flats: flats))
                        .font(.system(size: radius * 0.95, weight: .semibold))
                        .foregroundColor(isRoot ? .white : .primary),
                        at: CGPoint(x: cx, y: y(string)))
                }
            }
        }
    }
}
