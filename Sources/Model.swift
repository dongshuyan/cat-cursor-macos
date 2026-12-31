import AppKit
import Combine
import ServiceManagement

final class Model: ObservableObject {
    static let defaultLocateDelay = 0.6
    static let locateDelayRange = 0.1...1.0
    static let defaultLocateHoldDuration = 2.0
    static let locateHoldDurationRange = 1.0...10.0
    /// Tests set CATCURSOR_DIR and get their own settings, so they never touch the real ones.
    private let d = ProcessInfo.processInfo.environment["CATCURSOR_DIR"] == nil ? UserDefaults.standard : UserDefaults(suiteName: "local.catcursor.test")!
    private let file = Store.folder.appendingPathComponent("styles.json")
    @Published var custom: [Style] = [] { didSet { scheduleSave() } }
    @Published var selected: String { didSet { d.set(selected, forKey: "selected"); changed() } }
    @Published var enabled: Bool { didSet { d.set(enabled, forKey: "enabled"); onToggle?(enabled) } }
    @Published var size: Double { didSet { d.set(size, forKey: "size") } }
    @Published var opacity: Double { didSet { d.set(opacity, forKey: "opacity") } }
    @Published var locateDelay: Double { didSet { d.set(locateDelay, forKey: "locateDelay") } }
    @Published var locateHoldDuration: Double { didSet { d.set(locateHoldDuration, forKey: "locateHoldDuration") } }
    @Published var hidePointer: Bool { didSet { d.set(hidePointer, forKey: "hidePointer") } }
    @Published var showDot: Bool { didSet { d.set(showDot, forKey: "showDot") } }
    @Published var hideTyping: Bool { didSet { d.set(hideTyping, forKey: "hideTyping") } }
    @Published var naps: Bool { didSet { d.set(naps, forKey: "naps") } }
    @Published var sounds: Bool { didSet { d.set(sounds, forKey: "sounds") } }
    @Published var soundVolume: Double { didSet { d.set(soundVolume, forKey: "soundVolume") } }
    @Published var loginError: String?
    var onToggle: ((Bool) -> Void)?, onStyle: (() -> Void)?
    private var saving: DispatchWorkItem?

    init() {
        d.register(defaults: ["selected": "midnight", "enabled": true, "size": 72, "opacity": 1, "locateDelay": Self.defaultLocateDelay, "locateHoldDuration": Self.defaultLocateHoldDuration, "hidePointer": true, "showDot": true, "hideTyping": true, "naps": true, "sounds": true, "soundVolume": 0.5])
        selected = d.string(forKey: "selected") ?? "midnight"; enabled = d.bool(forKey: "enabled")
        size = d.double(forKey: "size"); opacity = d.double(forKey: "opacity"); locateDelay = d.double(forKey: "locateDelay"); locateHoldDuration = d.double(forKey: "locateHoldDuration")
        hidePointer = d.bool(forKey: "hidePointer"); showDot = d.bool(forKey: "showDot"); hideTyping = d.bool(forKey: "hideTyping"); naps = d.bool(forKey: "naps")
        sounds = d.bool(forKey: "sounds"); soundVolume = d.double(forKey: "soundVolume")
        if let x = try? Data(contentsOf: file) {
            if let l = try? JSONDecoder().decode([Style].self, from: x) { custom = l }
            else { try? FileManager.default.copyItem(at: file, to: Store.folder.appendingPathComponent("styles-unreadable-\(Int(Date().timeIntervalSince1970)).json")) }
        }
    }
    var all: [Style] { Style.builtins + custom }
    var current: Style { custom.first { $0.id == selected } ?? Style.builtins.first { $0.id == selected } ?? Style.builtins[0] }

    func restoreNormalMouse() { enabled = false }
    func selectStyle(_ id: String) { selected = id; enabled = true }

    /// Changing a built-in style makes a copy first, so the originals always stay.
    func edit(_ change: (inout Style) -> Void) {
        var s = current; let old = s; change(&s)
        guard s != old else { return }
        if s.isBuiltin { s.id = UUID().uuidString; if s.name == old.name { s.name = "My \(old.name)" }; custom.append(s); selected = s.id }
        else if let i = custom.firstIndex(where: { $0.id == s.id }) { custom[i] = s; changed() }
    }
    func add(_ s: Style) { custom.append(s); selected = s.id }
    func duplicate() { var s = current; s.id = UUID().uuidString; s.name = "My \(s.name.replacingOccurrences(of: "My ", with: ""))"; add(s) }
    func remove(_ s: Style) { custom.removeAll { $0.id == s.id }; if selected == s.id { selected = "midnight" } }

    func choosePicture() {
        let p = NSOpenPanel(); p.allowedContentTypes = [.png, .jpeg, .gif, .webP, .heic, .tiff]; p.message = "Pick a picture. A PNG with a transparent background looks best."
        guard p.runModal() == .OK, let u = p.url else { return }
        let name = UUID().uuidString + "." + u.pathExtension
        do { try FileManager.default.copyItem(at: u, to: Store.folder.appendingPathComponent(name)); edit { $0.animal = .picture; $0.imageFile = name } }
        catch { NSAlert(error: error).runModal() }
    }

    var atLogin: Bool {
        get { SMAppService.mainApp.status == .enabled }
        set {
            objectWillChange.send(); loginError = nil
            do { if newValue { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() } } catch { loginError = error.localizedDescription }
        }
    }
    func sound(_ a: Act) { if sounds { Sounds.shared.play(a, current.animal, volume: soundVolume) } }
    private func changed() { onStyle?() }
    private func scheduleSave() {
        saving?.cancel(); let w = DispatchWorkItem { [weak self] in self?.save() }; saving = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: w)
    }
    func save() { if let x = try? JSONEncoder().encode(custom) { try? x.write(to: file, options: .atomic) } }
}
