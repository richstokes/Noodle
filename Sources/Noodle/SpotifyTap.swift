import AudioToolbox
import CoreAudio
import Foundation

/// Captures the audio Spotify is playing, and only Spotify's, with a Core Audio
/// process tap (macOS 14.4+). Nothing is recorded to disk: audio is collected
/// into fixed-length mono chunks in memory and handed to `onChunk` for analysis.
///
/// macOS asks the user for permission the first time. Without it the tap still
/// "works" but delivers silence, which is reported as `silent` chunks.
final class SpotifyTap {
    struct Chunk {
        var samples: [Float]
        var sampleRate: Double
        /// Nothing audible in the whole chunk (paused, muted, or no permission).
        var silent: Bool
    }

    /// Called on a background queue each time a chunk fills up.
    var onChunk: ((Chunk) -> Void)?
    let chunkSeconds = 20.0

    private var tapID = AudioObjectID(kAudioObjectUnknown)
    private var aggregateID = AudioObjectID(kAudioObjectUnknown)
    private var procID: AudioDeviceIOProcID?
    private let queue = DispatchQueue(label: "noodle.spotify-tap")

    // Touched only on `queue`.
    private var buffer: [Float] = []
    private var sampleRate = 44100.0
    private var channels = 2
    private var interleaved = true
    private var capturing = false
    private var lastAudio = Date.distantPast
    /// When the chunk being filled started, if it has been filling without a break.
    private var chunkStart: Date?

    var isRunning: Bool { procID != nil }

    /// Whether to keep the incoming audio (true while the current song is playing).
    func setCapturing(_ on: Bool) {
        queue.async { self.capturing = on }
    }

    /// Drops whatever has been collected, e.g. when the track changes.
    func reset() {
        queue.async { self.buffer.removeAll(keepingCapacity: true) }
    }

    /// How much of the next chunk has been collected so far.
    func secondsCollected() -> TimeInterval {
        queue.sync { Double(buffer.count) / sampleRate }
    }

    /// Seconds since the tap last delivered any audio buffers at all.
    func secondsSinceAudio() -> TimeInterval {
        queue.sync { Date().timeIntervalSince(lastAudio) }
    }

    // MARK: - Start / stop

    /// `bundlePrefixes` picks the app to listen to: its processes are the ones
    /// whose bundle ID starts with one of them (the app and any helpers).
    @discardableResult
    func start(bundlePrefixes: [String] = ["com.spotify.client"]) -> Bool {
        guard !isRunning else { return true }
        let processes = Self.processObjects(bundlePrefixes: bundlePrefixes)
        guard !processes.isEmpty, let outputUID = Self.defaultOutputDeviceUID() else { return false }

        let description = CATapDescription(stereoMixdownOfProcesses: processes)
        description.uuid = UUID()
        description.name = "Noodle"
        description.isPrivate = true
        description.muteBehavior = .unmuted

        var newTap = AudioObjectID(kAudioObjectUnknown)
        guard AudioHardwareCreateProcessTap(description, &newTap) == noErr else { return false }
        tapID = newTap

        // The tap's stream format tells us the sample rate and channel layout.
        var format = AudioStreamBasicDescription()
        var size = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
        var address = AudioObjectPropertyAddress(mSelector: kAudioTapPropertyFormat,
                                                 mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        guard AudioObjectGetPropertyData(tapID, &address, 0, nil, &size, &format) == noErr,
              format.mFormatFlags & kAudioFormatFlagIsFloat != 0, format.mBitsPerChannel == 32
        else { stop(); return false }
        let rate = format.mSampleRate
        let channelCount = Int(format.mChannelsPerFrame)
        let isInterleaved = format.mFormatFlags & kAudioFormatFlagIsNonInterleaved == 0
        queue.sync {
            sampleRate = rate
            channels = max(1, channelCount)
            interleaved = isInterleaved
            buffer.removeAll(keepingCapacity: true)
        }

        // A private aggregate device that carries the tap, so we can attach an IO proc.
        let aggregate: [String: Any] = [
            kAudioAggregateDeviceNameKey: "Noodle Tap",
            kAudioAggregateDeviceUIDKey: UUID().uuidString,
            kAudioAggregateDeviceMainSubDeviceKey: outputUID,
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceIsStackedKey: false,
            kAudioAggregateDeviceTapAutoStartKey: true,
            kAudioAggregateDeviceSubDeviceListKey: [[kAudioSubDeviceUIDKey: outputUID]],
            kAudioAggregateDeviceTapListKey: [[
                kAudioSubTapDriftCompensationKey: true,
                kAudioSubTapUIDKey: description.uuid.uuidString,
            ]],
        ]
        var newAggregate = AudioObjectID(kAudioObjectUnknown)
        guard AudioHardwareCreateAggregateDevice(aggregate as CFDictionary, &newAggregate) == noErr else { stop(); return false }
        aggregateID = newAggregate

        var newProc: AudioDeviceIOProcID?
        let status = AudioDeviceCreateIOProcIDWithBlock(&newProc, aggregateID, queue) { [weak self] _, input, _, _, _ in
            self?.receive(input)
        }
        // Audio arrives at the aggregate device's rate, which follows the output
        // device and can differ from the rate the tap's own format reports
        // (44.1 kHz speakers with a 48 kHz tap, say). Reading it at the wrong rate
        // shifts every pitch by a semitone or more, so ask the device.
        var deviceRate = 0.0
        var rateSize = UInt32(MemoryLayout<Double>.size)
        var rateAddress = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyNominalSampleRate,
                                                     mScope: kAudioObjectPropertyScopeGlobal,
                                                     mElement: kAudioObjectPropertyElementMain)
        if AudioObjectGetPropertyData(aggregateID, &rateAddress, 0, nil, &rateSize, &deviceRate) == noErr, deviceRate > 0 {
            NSLog("Noodle tap: tap format %.0f Hz, device %.0f Hz", rate, deviceRate)
            queue.sync { sampleRate = deviceRate }
        }

        guard status == noErr, let newProc, AudioDeviceStart(aggregateID, newProc) == noErr else { stop(); return false }
        procID = newProc
        return true
    }

    func stop() {
        if let procID {
            AudioDeviceStop(aggregateID, procID)
            AudioDeviceDestroyIOProcID(aggregateID, procID)
        }
        procID = nil
        if aggregateID != kAudioObjectUnknown { AudioHardwareDestroyAggregateDevice(aggregateID) }
        aggregateID = AudioObjectID(kAudioObjectUnknown)
        if tapID != kAudioObjectUnknown { AudioHardwareDestroyProcessTap(tapID) }
        tapID = AudioObjectID(kAudioObjectUnknown)
    }

    // MARK: - Audio in (on `queue`)

    private func receive(_ list: UnsafePointer<AudioBufferList>) {
        lastAudio = Date()
        // A gap in capturing means the chunk can't be timed any more.
        guard capturing else { chunkStart = nil; return }
        if buffer.isEmpty { chunkStart = Date() }
        // The aggregate device hands over the output device's own inputs first (the
        // mic and instrument inputs of a USB interface, say) and the tap after
        // them, so the tap is always the tail of the list. Reading from the front
        // gave silence, or the guitar plugged into the interface, on such devices.
        let all = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: list))
        let buffers = Array(all.suffix(interleaved ? 1 : channels))
        guard let first = buffers.first, let firstData = first.mData else { return }

        if buffers.count == 1 {
            // One buffer of interleaved frames: average the channels.
            let total = Int(first.mDataByteSize) / MemoryLayout<Float>.size
            let ch = max(1, Int(first.mNumberChannels))
            let p = firstData.assumingMemoryBound(to: Float.self)
            let frames = total / ch
            buffer.reserveCapacity(buffer.count + frames)
            for f in 0..<frames {
                var sum: Float = 0
                for c in 0..<ch { sum += p[f * ch + c] }
                buffer.append(sum / Float(ch))
            }
        } else {
            // One buffer per channel.
            let frames = buffers.map { Int($0.mDataByteSize) / MemoryLayout<Float>.size }.min() ?? 0
            let pointers = buffers.compactMap { $0.mData?.assumingMemoryBound(to: Float.self) }
            buffer.reserveCapacity(buffer.count + frames)
            for f in 0..<frames {
                var sum: Float = 0
                for p in pointers { sum += p[f] }
                buffer.append(sum / Float(pointers.count))
            }
        }

        let target = Int(chunkSeconds * sampleRate)
        if buffer.count >= target {
            // Belt and braces: time how fast frames really arrived. If that is
            // clearly a different standard rate from the one assumed, trust the
            // clock, fix the rate and drop this chunk.
            if let start = chunkStart {
                let measured = Double(buffer.count) / Date().timeIntervalSince(start)
                if let actual = [44100.0, 48000, 88200, 96000].first(where: { abs(measured / $0 - 1) < 0.02 }), actual != sampleRate {
                    NSLog("Noodle tap: frames arrive at %.0f Hz, not %.0f; correcting", measured, sampleRate)
                    sampleRate = actual
                    buffer.removeAll(keepingCapacity: true)
                    return
                }
            }
            chunkStart = Date()
            let samples = Array(buffer.prefix(target))
            buffer.removeFirst(target)
            var peak: Float = 0
            for s in samples { peak = max(peak, abs(s)) }
            onChunk?(Chunk(samples: samples, sampleRate: sampleRate, silent: peak < 1e-4))
        }
    }

    // MARK: - Core Audio lookups

    /// Audio process objects that belong to Spotify (the app and its helpers).
    private static func processObjects(bundlePrefixes: [String]) -> [AudioObjectID] {
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyProcessObjectList,
                                                 mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        var size: UInt32 = 0
        let system = AudioObjectID(kAudioObjectSystemObject)
        guard AudioObjectGetPropertyDataSize(system, &address, 0, nil, &size) == noErr, size > 0 else { return [] }
        var ids = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(system, &address, 0, nil, &size, &ids) == noErr else { return [] }

        return ids.filter { id in
            var bundleAddress = AudioObjectPropertyAddress(mSelector: kAudioProcessPropertyBundleID,
                                                           mScope: kAudioObjectPropertyScopeGlobal,
                                                           mElement: kAudioObjectPropertyElementMain)
            var bundle: CFString = "" as CFString
            var bundleSize = UInt32(MemoryLayout<CFString>.size)
            let status = withUnsafeMutablePointer(to: &bundle) {
                AudioObjectGetPropertyData(id, &bundleAddress, 0, nil, &bundleSize, $0)
            }
            return status == noErr && bundlePrefixes.contains { (bundle as String).hasPrefix($0) }
        }
    }

    private static func defaultOutputDeviceUID() -> String? {
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultOutputDevice,
                                                 mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        var device = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &device) == noErr else { return nil }

        address.mSelector = kAudioDevicePropertyDeviceUID
        var uid: CFString = "" as CFString
        size = UInt32(MemoryLayout<CFString>.size)
        let status = withUnsafeMutablePointer(to: &uid) {
            AudioObjectGetPropertyData(device, &address, 0, nil, &size, $0)
        }
        return status == noErr ? uid as String : nil
    }
}
