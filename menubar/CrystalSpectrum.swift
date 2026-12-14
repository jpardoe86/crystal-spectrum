// Crystal Spectrum: a menu bar app that switches per-ear tuning on and off, picks the output device,
// and opens the hearing test or fine-tune page for each device.
// Sound path when tuning is on: Mac -> BlackHole 2ch -> CamillaDSP (per-device EQ) -> chosen device.
import Cocoa
import CoreAudio
import WebKit
import ServiceManagement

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

// MARK: - CamillaDSP

final class Engine {
    private var process: Process?
    private(set) var runningConfig: URL?
    private let binary = Bundle.main.url(forResource: "camilladsp", withExtension: nil)!
    private let port = 18_234
    var onUnexpectedExit: (() -> Void)?

    var isRunning: Bool { process?.isRunning == true }

    /// Stops engines left behind by an earlier copy of the app (after a crash or a forced quit). One would keep
    /// the control port, so this copy's switches would go to a stranger playing an old file.
    func stopStrays() {
        let find = Process(), out = Pipe()
        find.executableURL = URL(fileURLWithPath: "/usr/bin/pgrep")
        find.arguments = ["-f", binary.path]
        find.standardOutput = out
        guard (try? find.run()) != nil else { return }
        find.waitUntilExit()
        let text = String(data: out.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        for pid in text.split(separator: "\n").compactMap({ Int32($0) }) where pid != process?.processIdentifier { kill(pid, SIGTERM) }
        if !text.isEmpty { usleep(300_000) }
    }

    func start(config: URL) -> Bool {
        if isRunning, runningConfig == config { return true }
        stop()
        let p = Process()
        p.executableURL = binary
        p.arguments = ["-p", "\(port)", "-o", Store.dir.appendingPathComponent("camilladsp.log").path, config.path]
        p.terminationHandler = { [weak self] proc in
            DispatchQueue.main.async {
                guard let self, self.process === proc else { return }
                self.process = nil; self.runningConfig = nil
                self.onUnexpectedExit?()
            }
        }
        do { try p.run() } catch { return false }
        process = p; runningConfig = config
        return true
    }

    func stop() {
        guard let p = process else { return }
        process = nil; runningConfig = nil
        p.terminate()
        p.waitUntilExit()
    }

    /// Swaps to another config file without stopping the sound, as long as the devices stay the same.
    /// Swaps go one at a time over the engine's control port and the latest request always wins, so fast
    /// toggling can never leave the engine on an older choice than the page shows.
    private var wanted: URL?
    private var swapping = false
    func switchTo(_ config: URL) {
        guard isRunning else { return }
        runningConfig = config
        wanted = config
        pumpSwitch()
    }
    private func pumpSwitch() {
        guard !swapping, let target = wanted, isRunning else { return }
        wanted = nil; swapping = true
        let path = String(data: try! JSONSerialization.data(withJSONObject: [target.path]), encoding: .utf8)!.dropFirst().dropLast()
        let task = URLSession.shared.webSocketTask(with: URL(string: "ws://127.0.0.1:\(port)")!)
        task.resume()
        let finish: (Bool) -> Void = { [weak self] ok in
            task.cancel(with: .normalClosure, reason: nil)
            DispatchQueue.main.async {
                guard let self else { return }
                self.swapping = false
                if !ok { self.stop(); _ = self.start(config: self.wanted ?? target); self.wanted = nil; return }
                self.pumpSwitch()
            }
        }
        task.send(.string("{\"SetConfigFilePath\": \(path)}")) { err in
            guard err == nil else { return finish(false) }
            task.receive { r in
                guard case .success = r else { return finish(false) }
                task.send(.string("\"Reload\"")) { err in
                    guard err == nil else { return finish(false) }
                    task.receive { r in if case .success = r { finish(true) } else { finish(false) } }
                }
            }
        }
    }

    /// Re-reads the config file without a gap in the sound; restarts if the engine does not answer.
    func reload() {
        guard isRunning, let cfg = runningConfig else { return }
        let task = URLSession.shared.webSocketTask(with: URL(string: "ws://127.0.0.1:\(port)")!)
        task.resume()
        task.send(.string("\"Reload\"")) { [weak self] err in
            task.cancel(with: .normalClosure, reason: nil)
            if err != nil { DispatchQueue.main.async { self?.stop(); _ = self?.start(config: cfg) } }
        }
    }
}

// MARK: - Menu rows

/// A menu row with a tick, an icon, a name, a status line and a gear button.
final class DeviceRow: NSView {
    let device: OutputDevice
    let selected: Bool
    let status: String
    let onSelect: () -> Void
    let onSettings: () -> Void
    private let gear = NSButton()

    init(device: OutputDevice, selected: Bool, status: String, onSelect: @escaping () -> Void, onSettings: @escaping () -> Void) {
        self.device = device; self.selected = selected; self.status = status
        self.onSelect = onSelect; self.onSettings = onSettings
        super.init(frame: NSRect(x: 0, y: 0, width: 280, height: 40))
        gear.image = NSImage(systemSymbolName: "slider.horizontal.3", accessibilityDescription: "Set up \(device.name)")
        gear.bezelStyle = .regularSquare
        gear.isBordered = false
        gear.imagePosition = .imageOnly
        gear.toolTip = Store.hasEQ(device.uid) ? "Fine tune" : "Set up"
        gear.target = self; gear.action = #selector(settingsClicked)
        gear.frame = NSRect(x: 280 - 38, y: 8, width: 24, height: 24)
        addSubview(gear)
    }
    required init?(coder: NSCoder) { fatalError() }

    @objc private func settingsClicked() {
        enclosingMenuItem?.menu?.cancelTracking()
        onSettings()
    }

    override func mouseUp(with event: NSEvent) {
        enclosingMenuItem?.menu?.cancelTracking()
        onSelect()
    }

    override func draw(_ dirtyRect: NSRect) {
        let lit = enclosingMenuItem?.isHighlighted == true
        if lit {
            NSColor.selectedContentBackgroundColor.setFill()
            NSBezierPath(roundedRect: bounds.insetBy(dx: 5, dy: 1), xRadius: 4, yRadius: 4).fill()
        }
        let ink: NSColor = lit ? .white : .labelColor
        let faint: NSColor = lit ? NSColor.white.withAlphaComponent(0.8) : .secondaryLabelColor
        gear.contentTintColor = lit ? .white : .secondaryLabelColor
        if selected {
            ("✓" as NSString).draw(at: NSPoint(x: 12, y: 12), withAttributes: [.font: NSFont.systemFont(ofSize: 13, weight: .semibold), .foregroundColor: ink])
        }
        let symbol = device.isSpeakers ? "laptopcomputer" : "headphones"
        if let img = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 14, weight: .regular).applying(.init(paletteColors: [ink]))) {
            img.draw(in: NSRect(x: 30, y: 12, width: 20, height: 16))
        }
        (device.name as NSString).draw(at: NSPoint(x: 58, y: 20), withAttributes: [.font: NSFont.menuFont(ofSize: 13), .foregroundColor: ink])
        (status as NSString).draw(at: NSPoint(x: 58, y: 5), withAttributes: [.font: NSFont.systemFont(ofSize: 11), .foregroundColor: faint])
    }
}

/// The top row: the app name and an on/off switch.
final class SwitchRow: NSView {
    init(on: Bool, target: AnyObject, action: Selector) {
        super.init(frame: NSRect(x: 0, y: 0, width: 280, height: 34))
        let label = NSTextField(labelWithString: "Ear tuning")
        label.font = .systemFont(ofSize: 13, weight: .semibold)
        label.frame = NSRect(x: 14, y: 8, width: 180, height: 18)
        addSubview(label)
        let sw = NSSwitch()
        sw.state = on ? .on : .off
        sw.controlSize = .small
        sw.target = target; sw.action = action
        sw.sizeToFit()
        sw.frame.origin = NSPoint(x: 280 - 14 - sw.frame.width, y: (34 - sw.frame.height) / 2)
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
    private var failures = 0

    func applicationDidFinishLaunching(_ note: Notification) {
        let firstRun = !FileManager.default.fileExists(atPath: Store.settingsURL.path)
        engine.stopStrays()
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        let menu = NSMenu(); menu.delegate = self
        statusItem.menu = menu

        engine.onUnexpectedExit = { [weak self] in
            guard let self else { return }
            self.failures += 1
            self.lastError = "The tuning stopped. Sound is going straight to the device."
            if self.failures < 3 { DispatchQueue.main.asyncAfter(deadline: .now() + 1) { self.apply() } }
            else { self.routeDirect(self.currentDevice()) }
        }
        Audio.listen(kAudioHardwarePropertyDevices) { [weak self] in
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { self?.failures = 0; self?.apply() }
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
        if let d = currentDevice() { handOverVolume(to: d); Audio.setDefaultOutput(d.id) }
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
        if settings.enabled, Store.hasEQ(dev.uid), let bh = Audio.blackHole() {
            let wasRunning = engine.isRunning
            if !wasRunning { Audio.setVolume(bh.id, Audio.volume(dev.id) ?? 0.5) } // keep the loudness the user had
            Audio.setVolume(dev.id, 1.0) // the device sits behind the EQ, so its own volume stays full
            let config = compareOff && windowUID == dev.uid ? Store.compareURL : Store.eqURL(dev.uid)
            // Between the tuning and its Off file the devices are the same, so swap without a gap.
            if engine.isRunning, let r = engine.runningConfig, r != config, [r, config].allSatisfy({ $0 == Store.compareURL || $0 == Store.eqURL(dev.uid) }) {
                engine.switchTo(config); setDefault(bh.id)
            }
            else if engine.start(config: config) {
                setDefault(bh.id)
                if !wasRunning { lastError = nil }
            } else {
                lastError = "The tuning could not start."
                routeDirect(dev)
            }
        } else {
            if settings.enabled, Audio.blackHole() == nil { lastError = "The sound driver is not installed yet." }
            routeDirect(dev)
        }
        updateIcon()
    }

    private func routeDirect(_ dev: OutputDevice?) {
        let wasRunning = engine.isRunning
        engine.stop()
        guard let dev else { return }
        if wasRunning { handOverVolume(to: dev) }
        setDefault(dev.id)
        updateIcon()
    }

    /// When the EQ goes away, give the device the volume the user had on BlackHole.
    private func handOverVolume(to dev: OutputDevice) {
        if let bh = Audio.blackHole(), Audio.defaultOutput() == bh.id, let v = Audio.volume(bh.id) { Audio.setVolume(dev.id, v) }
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
        button.toolTip = active ? "Ear tuning on" : "Ear tuning off"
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
        if Audio.blackHole() == nil {
            let inst = NSMenuItem(title: "Install the sound driver…", action: #selector(installDriver), keyEquivalent: "")
            inst.target = self
            menu.addItem(inst)
        }
        menu.addItem(.separator())
        let header = NSMenuItem(title: "Output", action: nil, keyEquivalent: ""); header.isEnabled = false
        menu.addItem(header)
        let current = currentDevice()
        for d in Audio.outputs() {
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
        failures = 0; lastError = nil
        apply()
        pushStateToPage()
        // Turning on a device that has never been tuned: start its setup.
        if on, let d = currentDevice(), !Store.hasEQ(d.uid), windowUID != d.uid { openSettings(d) }
    }

    private func select(_ d: OutputDevice) {
        let wasRunning = engine.isRunning
        settings.selectedUID = d.uid; Store.save(settings)
        failures = 0; lastError = nil
        if wasRunning { engine.stop() }
        apply()
        if settings.enabled, !Store.hasEQ(d.uid) { openSettings(d) }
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

    /// Opens the BlackHole 2ch installer that ships inside the app. macOS asks for the password and
    /// installs it; the device listener then starts the tuning on its own.
    @objc private func installDriver() {
        guard let pkg = Bundle.main.url(forResource: "BlackHole2ch", withExtension: "pkg") else { return }
        NSWorkspace.shared.open(pkg)
    }

    /// First launch on a new Mac: explain the menu bar icon, offer the sound driver, then open the setup.
    private func welcome() {
        NSApp.activate(ignoringOtherApps: true)
        let a = NSAlert()
        a.messageText = "Welcome to Crystal Spectrum"
        if Audio.blackHole() == nil {
            a.informativeText = "Crystal Spectrum lives in the menu bar, under the ear icon. It tunes your Mac's sound to your hearing.\n\nIt needs a free sound driver called BlackHole to pass your sound through the tuning. Install it now? macOS asks for your password. You can start the hearing test while it installs."
            a.addButton(withTitle: "Install the driver")
            a.addButton(withTitle: "Later")
            if a.runModal() == .alertFirstButtonReturn { installDriver() }
        } else {
            a.informativeText = "Crystal Spectrum lives in the menu bar, under the ear icon. It tunes your Mac's sound to your hearing. Start with a short hearing test."
            a.addButton(withTitle: "Start")
            a.runModal()
        }
        Store.save(settings)
        if let d = currentDevice() { openSettings(d) }
    }

    // MARK: Setup and fine-tune window

    private func openSettings(_ d: OutputDevice) {
        if settings.selectedUID != d.uid { select(d) }
        window?.close()
        windowUID = d.uid
        let state = Store.profileState(d.uid)
        var profile: [String: Any] = ["device": d.name, "rate": Audio.sampleRate(d.id),
                                      "kind": d.isSpeakers ? "speakers" : "headphones", "enabled": settings.enabled]
        if let state { profile["state"] = state }
        let json = String(data: try! JSONSerialization.data(withJSONObject: profile), encoding: .utf8)!

        let config = WKWebViewConfiguration()
        config.mediaTypesRequiringUserActionForPlayback = []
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
        w.center()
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
