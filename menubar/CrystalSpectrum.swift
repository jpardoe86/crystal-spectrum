// Crystal Spectrum: a menu bar app that switches the tuning on and off, picks the output device,
// and opens the hearing test or fine-tune page for each device.
// Sound path when tuning is on: every app -> system audio tap (apps muted) -> per-ear EQ in this app -> chosen device.
// Needs macOS 14.2 for process taps and the System Audio Recording permission, never the microphone.
import Cocoa
import CoreAudio
import IOBluetooth
import WebKit
import ServiceManagement
import os

// MARK: - Core Audio

struct OutputDevice {
    let id: AudioDeviceID
    let uid: String
    let name: String
    let transport: UInt32
    var isSpeakers: Bool { transport == kAudioDeviceTransportTypeBuiltIn }
}

enum Audio {
    static func address(_ sel: AudioObjectPropertySelector,
                        _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal,
                        _ element: AudioObjectPropertyElement = kAudioObjectPropertyElementMain) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: sel, mScope: scope, mElement: element)
    }

    static func string(_ id: AudioObjectID, _ sel: AudioObjectPropertySelector) -> String? {
        var addr = address(sel)
        var value: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(id, &addr, 0, nil, &size, &value) == noErr, let v = value else { return nil }
        return v.takeRetainedValue() as String
    }

    static func allDeviceIDs() -> [AudioDeviceID] {
        var addr = address(kAudioHardwarePropertyDevices)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size) == noErr else { return [] }
        var ids = [AudioDeviceID](repeating: 0, count: Int(size) / MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size, &ids) == noErr else { return [] }
        return ids
    }

    static func outputChannels(_ id: AudioDeviceID) -> Int {
        var addr = address(kAudioDevicePropertyStreamConfiguration, kAudioObjectPropertyScopeOutput)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(id, &addr, 0, nil, &size) == noErr, size > 0 else { return 0 }
        let raw = UnsafeMutableRawPointer.allocate(byteCount: Int(size), alignment: MemoryLayout<AudioBufferList>.alignment)
        defer { raw.deallocate() }
        guard AudioObjectGetPropertyData(id, &addr, 0, nil, &size, raw) == noErr else { return 0 }
        let list = UnsafeMutableAudioBufferListPointer(raw.assumingMemoryBound(to: AudioBufferList.self))
        return list.reduce(0) { $0 + Int($1.mNumberChannels) }
    }

    static func transport(_ id: AudioDeviceID) -> UInt32 {
        var addr = address(kAudioDevicePropertyTransportType)
        var t: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        AudioObjectGetPropertyData(id, &addr, 0, nil, &size, &t)
        return t
    }

    static func device(_ id: AudioDeviceID) -> OutputDevice? {
        guard let uid = string(id, kAudioDevicePropertyDeviceUID), let name = string(id, kAudioObjectPropertyName) else { return nil }
        return OutputDevice(id: id, uid: uid, name: name, transport: transport(id))
    }

    /// Real output devices the user can listen on: no virtual, aggregate or capture-only devices.
    static func outputs() -> [OutputDevice] {
        allDeviceIDs().compactMap { id -> OutputDevice? in
            guard outputChannels(id) > 0, let d = device(id) else { return nil }
            // Monitor speakers (DisplayPort and HDMI) are left out to keep the list to things you listen on.
            let skip: Set<UInt32> = [kAudioDeviceTransportTypeVirtual, kAudioDeviceTransportTypeAggregate,
                                     kAudioDeviceTransportTypeDisplayPort, kAudioDeviceTransportTypeHDMI]
            if skip.contains(d.transport) { return nil }
            if d.uid.contains("BlackHole") || d.name.contains("SoundID") { return nil }
            return d
        }.sorted { a, b in a.isSpeakers != b.isSpeakers ? !a.isSpeakers : a.name < b.name }
    }

    static func inputStreams(_ id: AudioDeviceID) -> Int {
        var addr = address(kAudioDevicePropertyStreams, kAudioObjectPropertyScopeInput)
        var size: UInt32 = 0
        return AudioObjectGetPropertyDataSize(id, &addr, 0, nil, &size) == noErr ? Int(size) / MemoryLayout<AudioStreamID>.size : 0
    }

    /// Versions up to 1.4.1 played through BlackHole. Used once at launch to carry its volume back.
    static func blackHole() -> OutputDevice? {
        allDeviceIDs().compactMap(device).first { $0.uid.contains("BlackHole") && $0.name.contains("2ch") }
    }

    static func defaultOutput() -> AudioDeviceID {
        var addr = address(kAudioHardwarePropertyDefaultOutputDevice)
        var id: AudioDeviceID = 0
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size, &id)
        return id
    }

    static func setDefaultOutput(_ id: AudioDeviceID) {
        var dev = id
        let size = UInt32(MemoryLayout<AudioDeviceID>.size)
        for sel in [kAudioHardwarePropertyDefaultOutputDevice, kAudioHardwarePropertyDefaultSystemOutputDevice] {
            var addr = address(sel)
            AudioObjectSetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, size, &dev)
        }
    }

    static func sampleRate(_ id: AudioDeviceID) -> Int {
        var addr = address(kAudioDevicePropertyNominalSampleRate)
        var rate: Float64 = 0
        var size = UInt32(MemoryLayout<Float64>.size)
        AudioObjectGetPropertyData(id, &addr, 0, nil, &size, &rate)
        return rate > 0 ? Int(rate) : 48000
    }

    /// Output volume elements: the main one if it is settable, otherwise channels 1 and 2.
    private static func volumeElements(_ id: AudioDeviceID) -> [AudioObjectPropertyElement] {
        var main = address(kAudioDevicePropertyVolumeScalar, kAudioObjectPropertyScopeOutput)
        var settable: DarwinBoolean = false
        if AudioObjectHasProperty(id, &main), AudioObjectIsPropertySettable(id, &main, &settable) == noErr, settable.boolValue {
            return [kAudioObjectPropertyElementMain]
        }
        return [1, 2].filter { ch in
            var a = address(kAudioDevicePropertyVolumeScalar, kAudioObjectPropertyScopeOutput, ch)
            return AudioObjectHasProperty(id, &a)
        }
    }

    static func volume(_ id: AudioDeviceID) -> Float32? {
        guard let el = volumeElements(id).first else { return nil }
        var addr = address(kAudioDevicePropertyVolumeScalar, kAudioObjectPropertyScopeOutput, el)
        var v: Float32 = 0
        var size = UInt32(MemoryLayout<Float32>.size)
        return AudioObjectGetPropertyData(id, &addr, 0, nil, &size, &v) == noErr ? v : nil
    }

    static func setVolume(_ id: AudioDeviceID, _ value: Float32) {
        for el in volumeElements(id) {
            var addr = address(kAudioDevicePropertyVolumeScalar, kAudioObjectPropertyScopeOutput, el)
            var v = value
            AudioObjectSetPropertyData(id, &addr, 0, nil, UInt32(MemoryLayout<Float32>.size), &v)
        }
    }

    static func listen(_ sel: AudioObjectPropertySelector, _ block: @escaping () -> Void) {
        var addr = address(sel)
        AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &addr, DispatchQueue.main) { _, _ in block() }
    }
}

// MARK: - Storage

struct Settings: Codable {
    var enabled = true
    var selectedUID: String?
}

enum Store {
    static let dir: URL = {
        let d = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Crystal Spectrum")
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }()
    static var settingsURL: URL { dir.appendingPathComponent("settings.json") }

    static func key(_ uid: String) -> String {
        String(uid.map { $0.isLetter || $0.isNumber ? $0 : "_" })
    }
    static func profileURL(_ uid: String) -> URL { dir.appendingPathComponent("\(key(uid)).json") }
    static func eqURL(_ uid: String) -> URL { dir.appendingPathComponent("\(key(uid)).yml") }
    /// The flat EQ the page plays for "Off" while comparing, at the tuning's loudness.
    static let compareURL = dir.appendingPathComponent("compare-off.yml")
    static func hasEQ(_ uid: String) -> Bool { FileManager.default.fileExists(atPath: eqURL(uid).path) }

    static func loadSettings() -> Settings {
        guard let d = try? Data(contentsOf: settingsURL), let s = try? JSONDecoder().decode(Settings.self, from: d) else { return Settings() }
        return s
    }
    static func save(_ s: Settings) {
        if let d = try? JSONEncoder().encode(s) { try? d.write(to: settingsURL, options: .atomic) }
    }
    static func profileState(_ uid: String) -> Any? {
        guard let d = try? Data(contentsOf: profileURL(uid)) else { return nil }
        return try? JSONSerialization.jsonObject(with: d)
    }
}

// MARK: - Tuning engine

/// One tuning file, read from the EQ file the page writes: a gain and a list of peaking filters per ear.
struct EQFile {
    enum Kind { case peaking, lowShelf, highShelf }
    struct Band { let freq: Double; let q: Double; let gain: Double; var kind: Kind = .peaking }
    var preamp: [Double] = [0, 0]          // dB, left and right
    var bands: [[Band]] = [[], []]

    /// Reads the small EQ file format the page writes (a CamillaDSP config): Gain, Peaking and shelf filters,
    /// and a pipeline that says which filters run on channel 0 (left) and 1 (right).
    static func load(_ url: URL) -> EQFile? {
        guard let text = try? String(contentsOf: url, encoding: .utf8) else { return nil }
        var filters: [String: (type: String, p: [String: String])] = [:]
        var section = "", name = "", pendingChannel: Int?
        var chain: [Int: [String]] = [:]
        for raw in text.split(separator: "\n", omittingEmptySubsequences: true) {
            let line = String(raw)
            if line.hasPrefix("#") { continue }
            if !line.hasPrefix(" ") && !line.hasPrefix("-") { section = line.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ":", with: ""); continue }
            let t = line.trimmingCharacters(in: .whitespaces)
            if section == "filters" {
                if line.hasPrefix("  ") && !line.hasPrefix("   ") && t.hasSuffix(":") { name = String(t.dropLast()); filters[name] = ("", [:]); continue }
                guard let colon = t.firstIndex(of: ":") else { continue }
                let k = String(t[..<colon]), v = t[t.index(after: colon)...].trimmingCharacters(in: .whitespaces)
                if v.isEmpty { continue }
                if k == "type", filters[name]?.type == "" { filters[name]?.type = v } else { filters[name]?.p[k] = v }
            } else if section == "pipeline" {
                func list(_ s: String) -> [String] {
                    guard let a = s.firstIndex(of: "["), let b = s.firstIndex(of: "]") else { return [] }
                    return s[s.index(after: a)..<b].split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
                }
                if t.contains("channels:") { pendingChannel = list(t).first.flatMap { Int($0) } }
                if t.hasPrefix("names:"), let c = pendingChannel { chain[c] = list(t); pendingChannel = nil }
            }
        }
        var eq = EQFile()
        for c in 0..<2 {
            for n in chain[c] ?? [] {
                guard let f = filters[n] else { continue }
                let p = f.p
                if f.type == "Gain" { eq.preamp[c] += Double(p["gain"] ?? "") ?? 0 }
                else if f.type == "Biquad", let fr = Double(p["freq"] ?? ""), let q = Double(p["q"] ?? ""), let g = Double(p["gain"] ?? "") {
                    let kind: Kind? = ["Peaking": .peaking, "Lowshelf": .lowShelf, "Highshelf": .highShelf][p["type"] ?? ""]
                    if let kind { eq.bands[c].append(Band(freq: fr, q: q, gain: g, kind: kind)) }
                }
            }
        }
        return eq
    }
}

/// Biquad coefficients for both ears at one sample rate, handed to the audio thread as a whole.
final class Coefficients {
    static let maxBands = 32
    let pre: (Float, Float)
    let counts: (Int, Int)
    let c: UnsafeMutablePointer<Float>  // [channel][band][b0 b1 b2 a1 a2]

    /// RBJ peaking filters, the same ones the page draws and CamillaDSP ran.
    init(_ eq: EQFile, rate: Double) {
        c = .allocate(capacity: 2 * Self.maxBands * 5); c.initialize(repeating: 0, count: 2 * Self.maxBands * 5)
        pre = (Float(pow(10, eq.preamp[0] / 20)), Float(pow(10, eq.preamp[1] / 20)))
        var n = [0, 0]
        for ch in 0..<2 {
            for b in eq.bands[ch].prefix(Self.maxBands) where b.freq < rate / 2 {
                let A = pow(10, b.gain / 40), w0 = 2 * Double.pi * b.freq / rate, alpha = sin(w0) / (2 * b.q), cw = cos(w0)
                var bb = [1 + alpha * A, -2 * cw, 1 - alpha * A], aa = [1 + alpha / A, -2 * cw, 1 - alpha / A]
                if b.kind != .peaking { // RBJ shelves; s flips the formulas between low and high
                    let s = b.kind == .lowShelf ? 1.0 : -1.0, r = 2 * sqrt(A) * alpha
                    bb = [A * ((A + 1) - s * (A - 1) * cw + r), s * 2 * A * ((A - 1) - s * (A + 1) * cw), A * ((A + 1) - s * (A - 1) * cw - r)]
                    aa = [(A + 1) + s * (A - 1) * cw + r, -s * 2 * ((A - 1) + s * (A + 1) * cw), (A + 1) + s * (A - 1) * cw - r]
                }
                let k = (ch * Self.maxBands + n[ch]) * 5
                c[k] = Float(bb[0] / aa[0]); c[k + 1] = Float(bb[1] / aa[0]); c[k + 2] = Float(bb[2] / aa[0])
                c[k + 3] = Float(aa[1] / aa[0]); c[k + 4] = Float(aa[2] / aa[0])
                n[ch] += 1
            }
        }
        counts = (n[0], n[1])
    }
    deinit { c.deallocate() }
}

/// Reads the private TCC framework's answer for System Audio Recording. Apple offers no public call to
/// check or ask for it, and without it a tap only delivers silence while the real sound stays muted.
enum SystemAudioPermission {
    enum State { case granted, denied, unknown }
    private typealias Preflight = @convention(c) (CFString, CFDictionary?) -> Int
    private typealias Request = @convention(c) (CFString, CFDictionary?, @escaping @convention(block) (Bool) -> Void) -> Void
    private static let tcc = dlopen("/System/Library/PrivateFrameworks/TCC.framework/Versions/A/TCC", RTLD_NOW)
    private static let service = "kTCCServiceAudioCapture" as CFString

    static var state: State {
        guard let tcc, let sym = dlsym(tcc, "TCCAccessPreflight") else { return .unknown }
        switch unsafeBitCast(sym, to: Preflight.self)(service, nil) { case 0: return .granted; case 1: return .denied; default: return .unknown }
    }
    /// Shows macOS's System Audio Recording prompt once; the answer comes back on the main thread.
    static func request(_ done: @escaping (Bool) -> Void) {
        guard let tcc, let sym = dlsym(tcc, "TCCAccessRequest") else { return done(true) }
        unsafeBitCast(sym, to: Request.self)(service, nil) { ok in DispatchQueue.main.async { done(ok) } }
    }
}

/// Plays the Mac's sound through the tuning. A Core Audio process tap takes what every other app plays
/// (they are muted while the tap runs), and a private aggregate device made of the tap and the chosen
/// output runs the EQ in one callback on the device's own clock. No driver, no microphone.
final class Engine {
    private(set) var runningConfig: URL?
    private(set) var deviceUID: String?
    private var tapID = AudioObjectID(kAudioObjectUnknown)
    private var aggID = AudioObjectID(kAudioObjectUnknown)
    private var procID: AudioDeviceIOProcID?
    private var rate: Double = 48000
    private var eq = EQFile()

    // Shared with the audio thread: the latest coefficients behind a lock the audio thread only tries.
    private let lock: UnsafeMutablePointer<os_unfair_lock> = { let l = UnsafeMutablePointer<os_unfair_lock>.allocate(capacity: 1); l.initialize(to: os_unfair_lock()); return l }()
    private var pending: Coefficients?
    private let state: UnsafeMutablePointer<Float> = { let s = UnsafeMutablePointer<Float>.allocate(capacity: 2 * Coefficients.maxBands * 2); s.initialize(repeating: 0, count: 2 * Coefficients.maxBands * 2); return s }()

    var isRunning: Bool { procID != nil }

    /// Starts (or keeps) the tuning on this device with this file. Returns false if Core Audio refused.
    func start(device: OutputDevice, config: URL) -> Bool {
        if isRunning, deviceUID == device.uid { switchTo(config); return true }
        stop()
        guard let file = EQFile.load(config) else { return false }
        eq = file; runningConfig = config; deviceUID = device.uid

        // Leave this app out of the tap, so its own output is never captured again.
        var exclude: [AudioObjectID] = []
        var addr = Audio.address(kAudioHardwarePropertyTranslatePIDToProcessObject)
        var pid = getpid(), me = AudioObjectID(kAudioObjectUnknown), size = UInt32(MemoryLayout<AudioObjectID>.size)
        if AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, UInt32(MemoryLayout<pid_t>.size), &pid, &size, &me) == noErr, me != kAudioObjectUnknown { exclude = [me] }

        let desc = CATapDescription(stereoGlobalTapButExcludeProcesses: exclude)
        desc.uuid = UUID()
        desc.muteBehavior = .mutedWhenTapped // other apps are silent only while this engine is playing them
        desc.isPrivate = true
        desc.name = "Crystal Spectrum"
        guard AudioHardwareCreateProcessTap(desc, &tapID) == noErr else { return fail() }

        let agg: [String: Any] = [
            kAudioAggregateDeviceNameKey: "Crystal Spectrum",
            kAudioAggregateDeviceUIDKey: "com.jpardoe.crystalspectrum.\(UUID().uuidString)",
            kAudioAggregateDeviceMainSubDeviceKey: device.uid,
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceIsStackedKey: false,
            kAudioAggregateDeviceTapAutoStartKey: true,
            kAudioAggregateDeviceSubDeviceListKey: [[kAudioSubDeviceUIDKey: device.uid]],
            kAudioAggregateDeviceTapListKey: [[kAudioSubTapUIDKey: desc.uuid.uuidString, kAudioSubTapDriftCompensationKey: true]],
        ]
        guard AudioHardwareCreateAggregateDevice(agg as CFDictionary, &aggID) == noErr else { return fail() }
        rate = Double(Audio.sampleRate(aggID))
        install(Coefficients(eq, rate: rate))

        guard AudioDeviceCreateIOProcIDWithBlock(&procID, aggID, nil, { [unowned self] _, input, _, output, _ in
            self.render(input, output)
        }) == noErr, let procID else { return fail() }
        muteDeviceInputs(procID, device)
        guard AudioDeviceStart(aggID, procID) == noErr else { return fail() }

        var rateAddr = Audio.address(kAudioDevicePropertyNominalSampleRate)
        AudioObjectAddPropertyListenerBlock(aggID, &rateAddr, DispatchQueue.main) { [weak self] _, _ in
            guard let self, self.isRunning else { return }
            self.rate = Double(Audio.sampleRate(self.aggID)); self.install(Coefficients(self.eq, rate: self.rate))
        }
        return true
    }

    /// A headset's own microphone is part of the aggregate device. Switching its streams off for this
    /// callback keeps the microphone closed; only the tap's stream, which comes last, stays on.
    private func muteDeviceInputs(_ proc: AudioDeviceIOProcID, _ device: OutputDevice) {
        guard Audio.inputStreams(device.id) > 0 else { return }
        var addr = Audio.address(kAudioDevicePropertyIOProcStreamUsage, kAudioObjectPropertyScopeInput)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(aggID, &addr, 0, nil, &size) == noErr, size > 0 else { return }
        let raw = UnsafeMutableRawPointer.allocate(byteCount: Int(size), alignment: 16)
        defer { raw.deallocate() }
        raw.storeBytes(of: unsafeBitCast(proc, to: UnsafeMutableRawPointer.self), as: UnsafeMutableRawPointer.self)
        guard AudioObjectGetPropertyData(aggID, &addr, 0, nil, &size, raw) == noErr else { return }
        let usage = raw.assumingMemoryBound(to: AudioHardwareIOProcStreamUsage.self)
        let n = Int(usage.pointee.mNumberStreams)
        withUnsafeMutablePointer(to: &usage.pointee.mStreamIsOn) { first in
            let on = UnsafeMutableRawPointer(first).assumingMemoryBound(to: UInt32.self)
            for i in 0..<n { on[i] = i >= n - 1 ? 1 : 0 } // the tap is the last input stream
        }
        AudioObjectSetPropertyData(aggID, &addr, 0, nil, size, raw)
    }

    private func fail() -> Bool { stop(); return false }

    private func install(_ c: Coefficients) {
        os_unfair_lock_lock(lock); pending = c; os_unfair_lock_unlock(lock)
    }

    /// Plays another tuning file on the same device without a gap.
    func switchTo(_ config: URL) {
        guard isRunning, let file = EQFile.load(config) else { return }
        eq = file; runningConfig = config
        install(Coefficients(eq, rate: rate))
    }

    /// Re-reads the current file, after the page saved a change to it.
    func reload() { if let c = runningConfig { switchTo(c) } }

    func stop() {
        if let procID { AudioDeviceStop(aggID, procID); AudioDeviceDestroyIOProcID(aggID, procID) }
        procID = nil
        if aggID != kAudioObjectUnknown { AudioHardwareDestroyAggregateDevice(aggID); aggID = AudioObjectID(kAudioObjectUnknown) }
        if tapID != kAudioObjectUnknown { AudioHardwareDestroyProcessTap(tapID); tapID = AudioObjectID(kAudioObjectUnknown) }
        runningConfig = nil; deviceUID = nil
        state.update(repeating: 0, count: 2 * Coefficients.maxBands * 2)
    }

    // MARK: Audio thread

    private var active: Coefficients?

    private func render(_ input: UnsafePointer<AudioBufferList>, _ output: UnsafeMutablePointer<AudioBufferList>) {
        if os_unfair_lock_trylock(lock) {
            if let p = pending { active = p; pending = nil }
            os_unfair_lock_unlock(lock)
        }
        let outs = UnsafeMutableAudioBufferListPointer(output)
        // The tap's stereo samples: the last input buffers, interleaved in one buffer or one per channel.
        let ins = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: input))
        var lp: UnsafeMutablePointer<Float>?, rp: UnsafeMutablePointer<Float>?, ls = 1, rs = 1, inFrames = 0
        if let last = ins.last, let d = last.mData {
            let ch = max(1, Int(last.mNumberChannels)), p = d.assumingMemoryBound(to: Float.self)
            inFrames = Int(last.mDataByteSize) / (4 * ch)
            if ch >= 2 { lp = p; rp = p + 1; ls = ch; rs = ch }
            else if ins.count >= 2, let d0 = ins[ins.count - 2].mData { lp = d0.assumingMemoryBound(to: Float.self); rp = p }
            else { lp = p; rp = p }
        }
        guard let c = active, let lp, let rp, inFrames > 0 else {
            for b in outs { if let d = b.mData { memset(d, 0, Int(b.mDataByteSize)) } }
            return
        }
        // Run the EQ into the first two output channels; any others stay silent.
        var g = 0
        for b in outs {
            guard let d = b.mData else { continue }
            let ch = max(1, Int(b.mNumberChannels)), out = d.assumingMemoryBound(to: Float.self)
            let frames = min(inFrames, Int(b.mDataByteSize) / (4 * ch))
            memset(d, 0, Int(b.mDataByteSize))
            for k in 0..<ch where g + k < 2 {
                let e = g + k
                let src = e == 0 ? lp : rp, stride = e == 0 ? ls : rs
                let n = e == 0 ? c.counts.0 : c.counts.1, gain = e == 0 ? c.pre.0 : c.pre.1
                let cf = c.c + e * Coefficients.maxBands * 5, z = state + e * Coefficients.maxBands * 2
                for i in 0..<frames {
                    var x = src[i * stride] * gain
                    for j in 0..<n {
                        let k5 = cf + j * 5, z2 = z + j * 2
                        let y = k5[0] * x + z2[0]
                        z2[0] = k5[1] * x - k5[3] * y + z2[1]
                        z2[1] = k5[2] * x - k5[4] * y
                        x = y
                    }
                    out[i * ch + k] = max(-1, min(1, x))
                }
            }
            g += ch
        }
    }
}

// MARK: - Bluetooth

/// A paired Bluetooth headphone or speaker that is off or not connected, so it has no sound output yet.
struct PairedAudioDevice {
    let name: String
    let address: String        // as IOBluetooth writes it: ec-66-d1-bc-2a-19
    /// The output's Core Audio UID once it connects: macOS names a Bluetooth output after its address.
    var outputUID: String { address.uppercased() + ":output" }
}

enum Bluetooth {
    /// Paired audio devices whose sound output is not in the list, so the menu can offer to connect them.
    static func disconnectedAudio(present outputUIDs: Set<String>) -> [PairedAudioDevice] {
        let paired = (IOBluetoothDevice.pairedDevices() as? [IOBluetoothDevice]) ?? []
        return paired.compactMap { d -> PairedAudioDevice? in
            guard d.deviceClassMajor == kBluetoothDeviceClassMajorAudio,
                  let address = d.addressString, let name = d.nameOrAddress else { return nil }
            let device = PairedAudioDevice(name: name, address: address)
            return outputUIDs.contains(device.outputUID) ? nil : device
        }.sorted { $0.name < $1.name }
    }
}

/// Receives IOBluetooth's answer to a connection request, on the main thread.
final class BluetoothConnector: NSObject {
    private let done: (Bool) -> Void
    private var device: IOBluetoothDevice?

    init(done: @escaping (Bool) -> Void) { self.done = done }

    /// Starts connecting. Returns false if the request could not even start.
    func connect(address: String) -> Bool {
        guard let d = IOBluetoothDevice(addressString: address) else { return false }
        device = d
        return d.openConnection(self) == kIOReturnSuccess
    }

    @objc func connectionComplete(_ device: IOBluetoothDevice!, status: IOReturn) {
        done(status == kIOReturnSuccess)
    }
}

// MARK: - Menu rows

/// A menu row with a tick, an icon, a name, a status line and, for a connected device, a settings button.
final class DeviceRow: NSView {
    let name: String
    let isSpeakers: Bool
    let selected: Bool
    let status: String
    let dimmed: Bool
    let onSelect: () -> Void
    let onSettings: (() -> Void)?
    private let settingsTip: String?
    /// The settings icon's click area, at the row's right edge. It is drawn in draw() like the device icon: an NSButton
    /// subview in a menu row was not shown reliably.
    private var gearRect: NSRect { NSRect(x: bounds.maxX - 40, y: 6, width: 30, height: 28) }

    init(name: String, isSpeakers: Bool, selected: Bool, status: String, dimmed: Bool = false, settingsTip: String? = nil,
         onSelect: @escaping () -> Void, onSettings: (() -> Void)?) {
        self.name = name; self.isSpeakers = isSpeakers; self.selected = selected; self.status = status; self.dimmed = dimmed
        self.onSelect = onSelect; self.onSettings = onSettings; self.settingsTip = settingsTip
        super.init(frame: NSRect(x: 0, y: 0, width: 280, height: 40))
        autoresizingMask = [.width] // the menu is as wide as its widest item: stretch to it
        setAccessibilityLabel(name)
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        removeAllToolTips()
        if onSettings != nil, let settingsTip { addToolTip(gearRect, owner: settingsTip as NSString, userData: nil) }
    }

    convenience init(device: OutputDevice, selected: Bool, status: String, onSelect: @escaping () -> Void, onSettings: @escaping () -> Void) {
        self.init(name: device.name, isSpeakers: device.isSpeakers, selected: selected, status: status,
                  settingsTip: Store.hasEQ(device.uid) ? "Fine tune" : "Set up", onSelect: onSelect, onSettings: onSettings)
    }
    required init?(coder: NSCoder) { fatalError() }

    override func mouseUp(with event: NSEvent) {
        let onGear = gearRect.insetBy(dx: -4, dy: -4).contains(convert(event.locationInWindow, from: nil))
        enclosingMenuItem?.menu?.cancelTracking()
        if onGear, let onSettings { onSettings() } else { onSelect() }
    }

    override func draw(_ dirtyRect: NSRect) {
        let lit = enclosingMenuItem?.isHighlighted == true
        if lit {
            NSColor.selectedContentBackgroundColor.setFill()
            NSBezierPath(roundedRect: bounds.insetBy(dx: 5, dy: 1), xRadius: 4, yRadius: 4).fill()
        }
        let ink: NSColor = lit ? .white : dimmed ? .secondaryLabelColor : .labelColor
        let faint: NSColor = lit ? NSColor.white.withAlphaComponent(0.8) : dimmed ? .tertiaryLabelColor : .secondaryLabelColor
        if onSettings != nil, let g = NSImage(systemSymbolName: "slider.horizontal.3", accessibilityDescription: "Settings")?
            .withSymbolConfiguration(.init(pointSize: 14, weight: .regular).applying(.init(paletteColors: [faint]))) {
            let sz = g.size
            g.draw(in: NSRect(x: gearRect.midX - sz.width / 2, y: gearRect.midY - sz.height / 2, width: sz.width, height: sz.height))
        }
        if selected {
            ("✓" as NSString).draw(at: NSPoint(x: 12, y: 12), withAttributes: [.font: NSFont.systemFont(ofSize: 13, weight: .semibold), .foregroundColor: ink])
        }
        let symbol = isSpeakers ? "laptopcomputer" : "headphones"
        if let img = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 14, weight: .regular).applying(.init(paletteColors: [ink]))) {
            img.draw(in: NSRect(x: 30, y: 12, width: 20, height: 16))
        }
        (name as NSString).draw(at: NSPoint(x: 58, y: 20), withAttributes: [.font: NSFont.menuFont(ofSize: 13), .foregroundColor: ink])
        (status as NSString).draw(at: NSPoint(x: 58, y: 5), withAttributes: [.font: NSFont.systemFont(ofSize: 11), .foregroundColor: faint])
    }
}

/// The top row: the app name and an on/off switch.
final class SwitchRow: NSView {
    init(on: Bool, target: AnyObject, action: Selector) {
        super.init(frame: NSRect(x: 0, y: 0, width: 280, height: 34))
        let label = NSTextField(labelWithString: "Crystal Spectrum")
        label.font = .systemFont(ofSize: 13, weight: .semibold)
        label.frame = NSRect(x: 14, y: 8, width: 180, height: 18)
        addSubview(label)
        let sw = NSSwitch()
        sw.state = on ? .on : .off
        sw.controlSize = .small
        sw.target = target; sw.action = action
        sw.sizeToFit()
        sw.frame.origin = NSPoint(x: 280 - 14 - sw.frame.width, y: (34 - sw.frame.height) / 2)
        sw.autoresizingMask = [.minXMargin] // stays at the right edge when the menu is wider
        autoresizingMask = [.width]
        addSubview(sw)
    }
    required init?(coder: NSCoder) { fatalError() }
}

// MARK: - App

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate, WKScriptMessageHandler, NSWindowDelegate, WKUIDelegate {
    private var statusItem: NSStatusItem!
    private var settings = Store.loadSettings()
    private let engine = Engine()
    private var window: NSWindow?
    private var web: WKWebView?
    private var windowUID: String?
    private var compareOff = false         // the page is comparing with Off: play the flat file, same loudness
    private var testing = false            // a hearing test is playing: route straight to the device, EQ off
    private var expectedDefault: AudioDeviceID = 0
    private var lastError: String?
    private var askedPermission = false
    private var bluetoothConnector: BluetoothConnector?
    private var connectingAddress: String?  // a paired Bluetooth device the user clicked, while it connects
    private var connectAttempt = 0          // bumped on cancel, so a late answer from an old attempt is ignored

    func applicationDidFinishLaunching(_ note: Notification) {
        let firstRun = !FileManager.default.fileExists(atPath: Store.settingsURL.path)
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        let menu = NSMenu(); menu.delegate = self
        statusItem.menu = menu

        // Upgrading from the BlackHole versions: the output still points at BlackHole, with the user's volume on it.
        if let bh = Audio.blackHole(), Audio.defaultOutput() == bh.id, let d = currentDevice() {
            if let v = Audio.volume(bh.id) { Audio.setVolume(d.id, v) }
            setDefault(d.id)
        }
        Audio.listen(kAudioHardwarePropertyDevices) { [weak self] in
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { self?.apply() }
        }
        Audio.listen(kAudioHardwarePropertyDefaultOutputDevice) { [weak self] in self?.defaultChanged() }
        apply()
        // `open -a "Crystal Spectrum" --args --settings` opens the current device's window straight away.
        if CommandLine.arguments.contains("--settings"), let d = currentDevice() { openSettings(d) }
        else if firstRun { welcome() }
        if CommandLine.arguments.contains("--show-menu") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { self.statusItem.button?.performClick(nil) }
        }
    }

    func applicationWillTerminate(_ note: Notification) {
        engine.stop()
        if let d = currentDevice() { Audio.setDefaultOutput(d.id) }
    }

    // MARK: Routing

    /// The chosen device if it is connected, otherwise the built-in speakers.
    private func currentDevice() -> OutputDevice? {
        let outs = Audio.outputs()
        if let uid = settings.selectedUID, let d = outs.first(where: { $0.uid == uid }) { return d }
        return outs.first(where: { $0.isSpeakers }) ?? outs.first
    }

    /// Puts the sound path in the state the settings describe.
    private func apply() {
        guard let dev = currentDevice() else { updateIcon(); return }
        if testing, windowUID == dev.uid { routeDirect(dev); return }
        guard settings.enabled, Store.hasEQ(dev.uid) else { routeDirect(dev); return }
        switch SystemAudioPermission.state {
        case .denied:
            lastError = "Allow System Audio Recording to hear the tuning."
            routeDirect(dev); return
        case .unknown where !askedPermission:
            // macOS asks once. The tuning starts as soon as the answer comes back.
            askedPermission = true
            SystemAudioPermission.request { [weak self] _ in self?.apply() }
            routeDirect(dev); return
        default: break
        }
        setDefault(dev.id)
        let config = compareOff && windowUID == dev.uid ? Store.compareURL : Store.eqURL(dev.uid)
        if engine.start(device: dev, config: config) { lastError = nil }
        else { lastError = "The tuning could not start."; routeDirect(dev) }
        updateIcon()
    }

    private func routeDirect(_ dev: OutputDevice?) {
        engine.stop()
        guard let dev else { return }
        setDefault(dev.id)
        updateIcon()
    }

    private func setDefault(_ id: AudioDeviceID) {
        expectedDefault = id
        if Audio.defaultOutput() != id { Audio.setDefaultOutput(id) }
    }

    /// The user picked an output in Control Center or System Settings: follow it.
    private func defaultChanged() {
        let now = Audio.defaultOutput()
        guard now != expectedDefault, let d = Audio.outputs().first(where: { $0.id == now }) else { return }
        settings.selectedUID = d.uid; Store.save(settings)
        apply()
        followWindow(d)
    }

    /// The app icon's crystal spectrum ring in one colour: pointed shards of uneven length around an empty centre.
    /// A template image, so macOS tints it to match a light or dark menu bar.
    static let menuBarIcon: NSImage = {
        let size: CGFloat = 18
        // Shard lengths, 0 to 1, uneven like a real music spectrum.
        let levels: [CGFloat] = [1.0, 0.35, 0.7, 0.15, 0.55, 0.9, 0.25, 0.6, 0.1, 0.8, 0.4, 0.2]
        let image = NSImage(size: NSSize(width: size, height: size), flipped: false) { _ in
            let c = CGPoint(x: size / 2, y: size / 2)
            let inner: CGFloat = 3.6, shortest: CGFloat = 5.4, longest: CGFloat = 9.0
            NSColor.black.setFill()
            for (i, level) in levels.enumerated() {
                let a = CGFloat.pi / 2 - 2 * .pi * CGFloat(i) / CGFloat(levels.count)
                let tip = shortest + (longest - shortest) * level
                let shoulder = tip - 1.6
                let dir = CGPoint(x: cos(a), y: sin(a)), side = CGPoint(x: -sin(a), y: cos(a))
                func p(_ r: CGFloat, _ w: CGFloat) -> CGPoint {
                    CGPoint(x: c.x + dir.x * r + side.x * w, y: c.y + dir.y * r + side.y * w)
                }
                let shard = NSBezierPath()
                shard.move(to: p(inner, -0.8)); shard.line(to: p(shoulder, -1.0)); shard.line(to: p(tip, 0))
                shard.line(to: p(shoulder, 1.0)); shard.line(to: p(inner, 0.8)); shard.close()
                shard.fill()
            }
            // The solid crystal ring the shards grow from.
            let ring = NSBezierPath(ovalIn: NSRect(x: c.x - 3.9, y: c.y - 3.9, width: 7.8, height: 7.8))
            ring.lineWidth = 1.4
            NSColor.black.setStroke()
            ring.stroke()
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = "Crystal Spectrum"
        return image
    }()

    private func updateIcon() {
        guard let button = statusItem?.button else { return }
        let active = settings.enabled && engine.isRunning
        button.image = Self.menuBarIcon
        button.appearsDisabled = !active
        button.toolTip = active ? "Crystal Spectrum is on" : "Crystal Spectrum is off"
    }

    // MARK: Menu

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let top = NSMenuItem(); top.view = SwitchRow(on: settings.enabled, target: self, action: #selector(toggleTuning(_:)))
        menu.addItem(top)
        if let err = lastError {
            let e = NSMenuItem(title: err, action: nil, keyEquivalent: ""); e.isEnabled = false
            menu.addItem(e)
        }
        if settings.enabled, SystemAudioPermission.state == .denied {
            let allow = NSMenuItem(title: "Open System Audio Recording settings…", action: #selector(openAudioPrivacy), keyEquivalent: "")
            allow.target = self
            menu.addItem(allow)
        }
        menu.addItem(.separator())
        let header = NSMenuItem(title: "Output", action: nil, keyEquivalent: ""); header.isEnabled = false
        menu.addItem(header)
        let current = currentDevice()
        let outputs = Audio.outputs()
        for d in outputs {
            let tuned = Store.hasEQ(d.uid)
            let status: String
            if !tuned { status = "Not set up yet" }
            else if d.uid == current?.uid && settings.enabled && engine.isRunning { status = "Tuned · playing now" }
            else { status = "Tuned" }
            let item = NSMenuItem()
            item.view = DeviceRow(device: d, selected: d.uid == current?.uid, status: status,
                                  onSelect: { [weak self] in self?.select(d) },
                                  onSettings: { [weak self] in self?.openSettings(d) })
            menu.addItem(item)
        }
        // Paired headphones that are off or not connected: a click connects them and makes them the output.
        for b in Bluetooth.disconnectedAudio(present: Set(outputs.map(\.uid))) {
            let connecting = connectingAddress == b.address
            let item = NSMenuItem()
            item.view = DeviceRow(name: b.name, isSpeakers: false, selected: false,
                                  status: connecting ? "Connecting…" : "Not connected · click to connect", dimmed: true,
                                  onSelect: { [weak self] in self?.connectBluetooth(b) }, onSettings: nil)
            menu.addItem(item)
        }
        menu.addItem(.separator())
        let login = NSMenuItem(title: "Open at login", action: #selector(toggleLogin), keyEquivalent: "")
        login.target = self
        login.state = SMAppService.mainApp.status == .enabled ? .on : .off
        menu.addItem(login)
        let quit = NSMenuItem(title: "Quit Crystal Spectrum", action: #selector(quit), keyEquivalent: "q")
        quit.target = self
        menu.addItem(quit)
    }

    @objc private func toggleTuning(_ sender: NSSwitch) { setEnabled(sender.state == .on) }

    private func setEnabled(_ on: Bool) {
        settings.enabled = on; Store.save(settings)
        compareOff = false
        lastError = nil
        apply()
        pushStateToPage()
        // Turning on a device that has never been tuned: start its setup.
        if on, let d = currentDevice(), !Store.hasEQ(d.uid), windowUID != d.uid { openSettings(d) }
    }

    private func select(_ d: OutputDevice) {
        if let pending = connectingAddress, PairedAudioDevice(name: "", address: pending).outputUID != d.uid { cancelBluetoothConnect() }
        let wasRunning = engine.isRunning
        settings.selectedUID = d.uid; Store.save(settings)
        lastError = nil
        if wasRunning { engine.stop() }
        apply()
        if settings.enabled, !Store.hasEQ(d.uid) { openSettings(d) } else { followWindow(d) }
    }

    /// An open settings window always shows the device that is playing: switching the output swaps it in place.
    private func followWindow(_ d: OutputDevice) {
        if window != nil, windowUID != d.uid { openSettings(d) }
    }

    /// Connects a paired Bluetooth device, then makes its output the chosen one as soon as macOS adds it.
    /// Clicking another device meanwhile cancels this one.
    private func connectBluetooth(_ b: PairedAudioDevice) {
        if connectingAddress == b.address { return }
        cancelBluetoothConnect()
        connectingAddress = b.address
        lastError = nil
        let attempt = connectAttempt
        let connector = BluetoothConnector { [weak self] ok in
            guard let self, attempt == self.connectAttempt else { return }
            self.bluetoothConnector = nil
            if ok { self.waitForOutput(b, attempt: attempt, triesLeft: 30) }
            else { self.connectingAddress = nil; self.lastError = "\(b.name) did not connect. Is it switched on?" }
        }
        bluetoothConnector = connector
        if !connector.connect(address: b.address) {
            bluetoothConnector = nil; connectingAddress = nil
            lastError = "\(b.name) did not connect. Is Bluetooth on?"
        }
    }

    /// Drops a pending connection and closes its link, so macOS does not switch the sound to it a moment later.
    private func cancelBluetoothConnect() {
        guard let address = connectingAddress else { return }
        connectAttempt += 1
        connectingAddress = nil
        bluetoothConnector = nil
        IOBluetoothDevice(addressString: address)?.closeConnection()
    }

    /// The link comes up before the sound output does: check every half second for up to 15 seconds.
    private func waitForOutput(_ b: PairedAudioDevice, attempt: Int, triesLeft: Int) {
        guard attempt == connectAttempt else { return }
        if let d = Audio.outputs().first(where: { $0.uid == b.outputUID }) {
            connectingAddress = nil
            select(d)
        } else if triesLeft > 0 {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
                self?.waitForOutput(b, attempt: attempt, triesLeft: triesLeft - 1)
            }
        } else {
            connectingAddress = nil
            lastError = "\(b.name) connected but its sound output did not appear."
        }
    }

    @objc private func toggleLogin() {
        do {
            if SMAppService.mainApp.status == .enabled { try SMAppService.mainApp.unregister() }
            else { try SMAppService.mainApp.register() }
        } catch {
            lastError = "Open at login failed: \(error.localizedDescription)"
        }
    }

    @objc private func quit() { NSApp.terminate(nil) }

    /// After a no, macOS keeps the System Audio Recording switch in Privacy & Security.
    @objc private func openAudioPrivacy() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AudioCapture")!)
    }

    /// First launch on a new Mac: explain the menu bar icon, offer the sound driver, then open the setup.
    private func welcome() {
        NSApp.activate(ignoringOtherApps: true)
        let a = NSAlert()
        a.messageText = "Welcome to Crystal Spectrum"
        a.informativeText = "Crystal Spectrum lives in the menu bar, under the ear icon. It tunes your Mac's sound to your hearing. Start with a short hearing test.\n\nWhen the tuning first starts, macOS asks to let Crystal Spectrum record system audio. That is how it passes your sound through the tuning. Nothing is recorded or sent anywhere."
        a.addButton(withTitle: "Start")
        a.runModal()
        Store.save(settings)
        if let d = currentDevice() { openSettings(d) }
    }

    // MARK: Setup and fine-tune window

    private func openSettings(_ d: OutputDevice) {
        if settings.selectedUID != d.uid { select(d) }
        let oldFrame = window?.frame // a swap to another device keeps the window where it was
        window?.close()
        windowUID = d.uid
        let state = Store.profileState(d.uid)
        var profile: [String: Any] = ["device": d.name, "rate": Audio.sampleRate(d.id),
                                      "kind": d.isSpeakers ? "speakers" : "headphones", "enabled": settings.enabled]
        if let state { profile["state"] = state }
        let json = String(data: try! JSONSerialization.data(withJSONObject: profile), encoding: .utf8)!

        let config = WKWebViewConfiguration()
        config.mediaTypesRequiringUserActionForPlayback = []
        // Lets the page read its own bundled files (the pre-rendered test song) with XMLHttpRequest.
        config.preferences.setValue(true, forKey: "allowFileAccessFromFileURLs")
        config.userContentController.add(self, name: "tuner")
        config.userContentController.addUserScript(WKUserScript(source: "window.__crystalSpectrum = \(json);", injectionTime: .atDocumentStart, forMainFrameOnly: true))
        let web = WKWebView(frame: NSRect(x: 0, y: 0, width: 820, height: 780), configuration: config)
        web.uiDelegate = self // lets the page use the microphone for the speaker auto-tune
        let page = Bundle.main.url(forResource: "index", withExtension: "html")!
        web.loadFileURL(page, allowingReadAccessTo: page.deletingLastPathComponent())
        self.web = web

        web.setValue(false, forKey: "drawsBackground") // no white flash before the dark page paints
        let w = NSWindow(contentRect: web.frame, styleMask: [.titled, .closable, .resizable, .miniaturizable, .fullSizeContentView], backing: .buffered, defer: false)
        w.title = "Crystal Spectrum · \(d.name)"
        // The page runs under a see-through title bar, in the same deep navy as the app icon.
        w.titlebarAppearsTransparent = true
        w.titleVisibility = .hidden
        w.appearance = NSAppearance(named: .darkAqua)
        w.backgroundColor = NSColor(srgbRed: 0.04, green: 0.055, blue: 0.17, alpha: 1)
        w.contentView = web
        w.isReleasedWhenClosed = false
        w.delegate = self
        if let oldFrame { w.setFrame(oldFrame, display: false) } else { w.center() }
        window = w
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        w.makeKeyAndOrderFront(nil)
    }

    /// The page asks for the microphone only for the speaker auto-tune, which the user starts by pressing a button.
    func webView(_ webView: WKWebView, requestMediaCapturePermissionFor origin: WKSecurityOrigin, initiatedByFrame frame: WKFrameInfo,
                 type: WKMediaCaptureType, decisionHandler: @escaping (WKPermissionDecision) -> Void) {
        decisionHandler(type == .microphone ? .grant : .deny)
    }

    func windowWillClose(_ note: Notification) {
        web?.configuration.userContentController.removeScriptMessageHandler(forName: "tuner")
        web = nil; window = nil; windowUID = nil
        if testing { testing = false; apply() }
        if compareOff { compareOff = false; apply() } // never leave the tuning on Off once the window is gone
        NSApp.setActivationPolicy(.accessory)
    }

    func userContentController(_ ucc: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let body = message.body as? [String: Any], let type = body["type"] as? String, let uid = windowUID else { return }
        switch type {
        case "save":
            if let state = body["state"], let data = try? JSONSerialization.data(withJSONObject: state) {
                try? data.write(to: Store.profileURL(uid), options: .atomic)
            }
            if let yaml = body["yaml"] as? String {
                let hadEQ = Store.hasEQ(uid)
                try? yaml.write(to: Store.eqURL(uid), atomically: true, encoding: .utf8)
                if engine.runningConfig == Store.eqURL(uid) { engine.reload() }
                else if compareOff { /* the tuning is picked up when the page leaves Off */ }
                else if !hadEQ, !testing { apply() }
            }
        case "mode":
            let wasTesting = testing
            testing = (body["mode"] as? String) == "test"
            if testing, let d = currentDevice() {
                // The page re-sends "test" after an idle gap: put the output back on the device if it moved.
                if !wasTesting || Audio.defaultOutput() != d.id { routeDirect(d) }
                if !wasTesting { Audio.setVolume(d.id, 0.5) } // a fixed level for the test
            } else if !testing, wasTesting {
                apply()
            }
        case "eq":
            setEnabled((body["on"] as? Bool) ?? true)
        case "compare":
            // Off while comparing: same running engine, flat EQ at the tuning's loudness. No gap, no volume jump.
            let off = (body["off"] as? Bool) ?? false
            if off, let yaml = body["yaml"] as? String { try? yaml.write(to: Store.compareURL, atomically: true, encoding: .utf8) }
            compareOff = off
            if engine.isRunning { engine.switchTo(off ? Store.compareURL : Store.eqURL(uid)) }
        case "micSettings":
            // macOS asks for the microphone only once; after a no, the switch lives in System Settings.
            NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone")!)
        default: break
        }
        updateIcon()
    }

    private func pushStateToPage() {
        web?.evaluateJavaScript("window.crystalSpectrumState && window.crystalSpectrumState({enabled: \(settings.enabled)})")
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
