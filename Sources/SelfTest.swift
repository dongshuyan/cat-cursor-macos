import AppKit
import simd

/// Tests that use a scripted mouse, so the real pointer is never moved.
enum SelfTest {
    /// Runs the follower without any window and checks each reaction.
    static func logic() -> Bool {
        var ok = true
        func check(_ n: String, _ b: Bool, _ note: String = "") { print(b ? "PASS" : "FAIL", n, note); ok = ok && b }
        check("default locate delay is 0.6 seconds", Model.defaultLocateDelay == 0.6)
        func run(_ secs: Double, _ f: Follower, _ g: (Double, Int) -> MouseSample) -> Set<Act> { var s = Set<Act>(); for i in 0..<Int(secs * 60) { f.step(1 / 60, g(Double(i) / 60, i)); s.insert(f.anim.act) }; return s }
        func peakLocate(_ secs: Double, _ f: Follower, _ g: (Double, Int) -> MouseSample) -> CGFloat {
            var peak: CGFloat = 1
            for i in 0..<Int(secs * 60) { f.step(1 / 60, g(Double(i) / 60, i)); peak = max(peak, f.locateScale) }
            return peak
        }
        func traceLocate(_ secs: Double, _ f: Follower, _ g: (Double, Int) -> MouseSample) -> [CGFloat] {
            (0..<Int(secs * 60)).map { i in f.step(1 / 60, g(Double(i) / 60, i)); return f.locateScale }
        }
        func at(_ x: CGFloat, _ y: CGFloat) -> MouseSample { var m = MouseSample(); m.p = CGPoint(x: x, y: y); return m }
        func fresh() -> Follower { let f = Follower(); f.size = 0.72; f.jump(to: CGPoint(x: 500, y: 500)); _ = run(1.5, f) { _, _ in at(500, 500) }; return f }

        var f = fresh(); check("settles to idle", f.anim.act == .idle, f.anim.act.rawValue)
        let paw = projectGround(cos(f.anim.heading) * 33, sin(f.anim.heading) * 33)
        check("paws rest on the pointer", hypot(f.pos.x + CGFloat(paw.x) * 0.72 - 500, f.pos.y + CGFloat(paw.y) * 0.72 - 501) < 2)
        for (n, x, y) in [("right", 900.0, 500.0), ("left", 100, 500), ("up", 500, 900), ("down", 500, 100)] {
            f = fresh(); let s = run(0.6, f) { _, _ in at(x, y) }
            check("runs \(n)", s.contains(.run)); check("catches up \(n)", hypot(f.pos.x - x, f.pos.y - y) < 45, "gap \(Int(f.gap))")
        }
        for (n, a) in [("right", Float(0)), ("left", .pi), ("up", .pi / 2), ("down", -.pi / 2)] { for v in [60.0, 150, 400] {
            f = fresh(); _ = run(1, f) { t, _ in at(500 + CGFloat(cos(a)) * v * t, 500 + CGFloat(sin(a)) * v * t) }
            check("faces \(n) when going \(n) at \(Int(v))", abs(wrapAngle(f.anim.heading - a)) < 0.3, "\(f.anim.heading)")
        } }
        f = fresh(); var worst: Float = 0; _ = run(20, f) { t, i in   // frantic use: the springs must never fly apart
            var m = at(500 + 380 * CGFloat(sin(t * 3.1) * cos(t * 1.7)), 500 + 300 * CGFloat(sin(t * 2.3))); m.leftClicks = i % 47 == 0 ? 1 : 0; m.scroll = i % 200 < 30 ? 6 : 0
            let p = f.anim.pose; worst = max(worst, simd_length(p.head), simd_length(p.hip), simd_length(p.chest), simd_length(p.fl)); if worst.isNaN { worst = 999 }; return m }
        check("body holds together", worst < 95, "\(worst)")
        f = fresh(); for _ in 0..<40 { var m = at(900, 500); m.leftClicks = 1; f.step(0.5, m) }
        check("survives a slow computer", simd_length(f.anim.pose.head) < 95)
        f = fresh(); check("slow move walks", run(1, f) { t, _ in at(500 + 90 * t, 500) }.contains(.walk))
        f = fresh(); check("left click", run(0.1, f) { _, i in var m = at(500, 500); m.leftClicks = i == 2 ? 1 : 0; return m }.contains(.leftPaw))
        f = fresh(); check("right click", run(0.1, f) { _, i in var m = at(500, 500); m.rightClicks = i == 2 ? 1 : 0; return m }.contains(.rightPaw))
        f = fresh(); check("middle click", run(0.1, f) { _, i in var m = at(500, 500); m.otherClicks = i == 2 ? 1 : 0; return m }.contains(.bothPaws))
        f = fresh(); check("drag", run(0.5, f) { t, i in var m = at(500 + 100 * t, 500); m.left = true; m.leftClicks = i == 0 ? 1 : 0; return m }.contains(.drag))
        _ = run(1, f) { _, _ in at(550, 500) }; check("drag ends", f.anim.act == .idle, f.anim.act.rawValue)
        f = fresh(); check("scroll rolls", run(0.4, f) { _, _ in var m = at(500, 500); m.scroll = 4; return m }.contains(.roll))
        _ = run(1, f) { _, _ in at(500, 500) }; check("roll ends", f.anim.act == .idle, f.anim.act.rawValue)
        f = fresh(); check("volume talks", run(0.1, f) { _, i in var m = at(500, 500); m.volume = i == 1 ? 0.5 : nil; return m }.contains(.meow))
        f = fresh(); check("busy waits", run(0.2, f) { _, _ in var m = at(500, 500); m.busy = true; return m }.contains(.loading))
        f = fresh(); var s = run(1.6, f) { t, _ in at(500 + 35 * CGFloat(sin(t * 2 * .pi * 3)), 500) }; check("gentle shake purrs", s.contains(.purr) && !s.contains(.fall))
        f = fresh(); s = run(1.6, f) { t, _ in at(500 + 150 * CGFloat(sin(t * 2 * .pi * 4)), 500) }; check("hard shake falls", s.contains(.fall) && !s.contains(.purr))
        f = fresh(); let gentleLocate = peakLocate(1.6, f) { t, _ in at(500 + 35 * CGFloat(sin(t * 2 * .pi * 3)), 500) }; check("gentle shake magnifies", gentleLocate > 1.05 && gentleLocate <= 2.05, "peak \(gentleLocate)")
        f = fresh(); let hardLocate = peakLocate(1.6, f) { t, _ in at(500 + 150 * CGFloat(sin(t * 2 * .pi * 4)), 500) }; check("hard shake magnifies", hardLocate > 1.05 && hardLocate <= 2.05, "peak \(hardLocate)")
        f = fresh(); _ = peakLocate(1.2, f) { t, _ in at(500 + 150 * t, 500) }; check("straight movement does not magnify", f.locateScale < 1.05, "scale \(f.locateScale)")
        f = fresh(); _ = peakLocate(1.6, f) { t, _ in at(500 + 150 * CGFloat(sin(t * 2 * .pi * 4)), 500) }; _ = run(1.5, f) { _, _ in at(500, 500) }; check("magnification settles", f.locateScale < 1.02, "scale \(f.locateScale)")
        f = fresh(); let circleLocate = traceLocate(3, f) { t, _ in at(500 + 120 * CGFloat(cos(t * 4 * .pi)), 500 + 120 * CGFloat(sin(t * 4 * .pi))) }; check("circular shake holds magnification", (circleLocate.suffix(60).min() ?? 0) > 1.85, "min \(circleLocate.suffix(60).min() ?? 0)")
        f = fresh(); let slowCircleLocate = traceLocate(3, f) { t, _ in at(500 + 120 * CGFloat(cos(t * 3 * .pi)), 500 + 120 * CGFloat(sin(t * 3 * .pi))) }; check("slow circular shake holds magnification", (slowCircleLocate.suffix(60).min() ?? 0) > 1.7, "min \(slowCircleLocate.suffix(60).min() ?? 0)")
        f = fresh(); let mediumLocate = traceLocate(3, f) { t, _ in at(500 + 150 * CGFloat(sin(t * 2 * .pi * 2.5)), 500) }; check("medium back and forth holds magnification", (mediumLocate.suffix(60).min() ?? 0) > 1.85, "min \(mediumLocate.suffix(60).min() ?? 0)")
        f = fresh(); let verticalLocate = traceLocate(3, f) { t, _ in at(500, 500 + 150 * CGFloat(sin(t * 2 * .pi * 4))) }; check("vertical shake holds magnification", (verticalLocate.suffix(60).min() ?? 0) > 1.85, "min \(verticalLocate.suffix(60).min() ?? 0)")
        f = fresh(); let irregularLocate = traceLocate(3, f) { t, _ in at(500 + 120 * CGFloat(sin(t * 2 * .pi * 3.3)) + 40 * CGFloat(sin(t * 2 * .pi * 8.1 + 0.7)), 500 + 90 * CGFloat(sin(t * 2 * .pi * 5.9 + 2.1))) }; check("irregular shake holds magnification", (irregularLocate.suffix(60).min() ?? 0) > 1.85, "min \(irregularLocate.suffix(60).min() ?? 0)")
        f = fresh(); let fastSweep = traceLocate(1.2, f) { t, _ in at(500 + 1000 * t, 500) }; check("fast straight movement magnifies", (fastSweep.max() ?? 1) > 1.5, "peak \(fastSweep.max() ?? 1)")
        f = fresh(); let vigorousLocate = traceLocate(3, f) { t, _ in at(500 + 250 * CGFloat(sin(t * 2 * .pi * 4)), 500) }; check("vigorous shake survives high speed", (vigorousLocate.suffix(60).min() ?? 0) > 1.85, "min \(vigorousLocate.suffix(60).min() ?? 0)")
        f = fresh(); f.locateDelay = 0.3
        let earlyFast = traceLocate(0.24, f) { t, _ in at(500 + 900 * t, 500) }
        check("fast motion waits for locate delay", (earlyFast.max() ?? 1) < 1.05, "peak \(earlyFast.max() ?? 1)")
        let afterDelay = traceLocate(0.20, f) { t, _ in at(500 + 900 * (0.24 + t), 500) }
        check("locate delay then magnifies", (afterDelay.max() ?? 1) > 1.05, "peak \(afterDelay.max() ?? 1)")
        f = fresh(); f.locateDelay = 0.8
        _ = traceLocate(0.35, f) { t, _ in at(500 + 900 * t, 500) }
        check("custom locate delay is respected", f.locateScale < 1.05, "scale \(f.locateScale)")
        f = fresh(); var sampledFastPeak: CGFloat = 1
        for i in 0..<24 {
            f.step(0.035, at(i.isMultiple(of: 2) ? 760 : 1040, 500))
            sampledFastPeak = max(sampledFastPeak, f.locateScale)
        }
        check("fast sampled shake magnifies", sampledFastPeak > 1.5, "peak \(sampledFastPeak)")
        f = fresh(); var activeFast: [CGFloat] = []
        for i in 0..<24 {
            f.step(0.035, at(i.isMultiple(of: 2) ? 760 : 1040, 500))
            activeFast.append(f.locateScale)
        }
        f.step(0.035, at(500, 500))
        f.step(0.035, at(1100, 500))
        check("active locate survives a large sample", f.locateScale > (activeFast.suffix(6).min() ?? 1) * 0.7, "scale \(f.locateScale)")
        f = fresh(); var eventBacked: [CGFloat] = []
        for i in 0..<120 {
            var m = at(500, 500); m.motionDistance = 80; m.motionEvents = 4
            if i % 30 >= 18 && i % 30 < 21 { m.motionDistance = 0; m.motionEvents = 0 }
            f.step(1 / 60, m); eventBacked.append(f.locateScale)
        }
        check("event path keeps magnification through missed frames", (eventBacked.suffix(60).min() ?? 0) > 1.7, "min \(eventBacked.suffix(60).min() ?? 0)")
        f = fresh(); let flick = traceLocate(0.8, f) { t, _ in at(t < 0.3 ? 500 + 1000 * t : t < 0.6 ? 800 - 1000 * (t - 0.3) : 500, 500) }; check("quick flick magnifies", (flick.max() ?? 1) > 1.5, "peak \(flick.max() ?? 1)")
        f = fresh(); let inMotionJump = traceLocate(1.2, f) { t, _ in
            if t < 0.6 { return at(500 + 900 * t, 500) }
            return at(1040 + 900 * (t - 0.6), 500)
        }; check("in-motion straight jump magnifies", (inMotionJump.max() ?? 1) > 1.5, "peak \(inMotionJump.max() ?? 1)")
        let curvedRadius = CGFloat(1000 * 0.15 / Double.pi)
        f = fresh(); f.locateDelay = 0.3; let curvedFlick = traceLocate(0.8, f) { t, _ in
            if t < 0.3 { return at(500 + 1000 * t, 500) }
            if t < 0.45 {
                let a = Double.pi * (t - 0.3) / 0.15
                return at(800 + curvedRadius * CGFloat(sin(a)), 500 + curvedRadius * CGFloat(1 - cos(a)))
            }
            return at(800, 500 + 2 * curvedRadius)
        }; check("single curved reversal magnifies", (curvedFlick.max() ?? 1) > 1.5, "peak \(curvedFlick.max() ?? 1)")
        f = fresh(); let dragLocate = peakLocate(1.6, f) { t, _ in var m = at(500 + 150 * CGFloat(sin(t * 2 * .pi * 4)), 500); m.left = true; return m }; check("held drag does not magnify", dragLocate < 1.05, "peak \(dragLocate)")
        f = fresh(); let menuLocate = peakLocate(1.6, f) { t, _ in var m = at(500 + 150 * CGFloat(sin(t * 2 * .pi * 4)), 500); m.small = true; return m }; check("menu does not magnify", menuLocate < 1.05, "peak \(menuLocate)")
        f = fresh(); for x in [900.0, 500, 900] {
            _ = run(0.22, f) { _, _ in at(x, 500) }
            _ = run(0.22, f) { _, _ in at(x, 500) }
        }
        check("paused pointer jumps do not magnify", f.locateScale < 1.05, "scale \(f.locateScale)")
        let pointer = CGPoint(x: 500, y: 500), pawOffset = CGPoint(x: 24, y: -1), baseScale: CGFloat = 0.72, locate: CGFloat = 1.8
        let rigOrigin = CGPoint(x: CGFloat(originU.x), y: CGFloat(originU.y)), windowOrigin = catOverlayOrigin(position: CGPoint(x: pointer.x - pawOffset.x, y: pointer.y - pawOffset.y), pointer: pointer, pawOffset: pawOffset, rigOrigin: rigOrigin, baseScale: baseScale, locateScale: locate)
        let anchor = CGPoint(x: rigOrigin.x * baseScale + pawOffset.x, y: rigOrigin.y * baseScale + pawOffset.y)
        let renderedPaw = CGPoint(x: windowOrigin.x + anchor.x * locate, y: windowOrigin.y + anchor.y * locate)
        check("magnified paws stay anchored", hypot(renderedPaw.x - pointer.x, renderedPaw.y - pointer.y) < 0.01)
        let lagged = CGPoint(x: 470, y: 480), baseOrigin = catOverlayOrigin(position: lagged, pointer: pointer, pawOffset: pawOffset, rigOrigin: rigOrigin, baseScale: baseScale, locateScale: 1)
        check("normal chase keeps its smooth position", hypot(baseOrigin.x - (lagged.x - rigOrigin.x * baseScale), baseOrigin.y - (lagged.y - rigOrigin.y * baseScale)) < 0.01)
        let laggedMagnifiedOrigin = catOverlayOrigin(position: lagged, pointer: pointer, pawOffset: pawOffset, rigOrigin: rigOrigin, baseScale: baseScale, locateScale: locate)
        let scaledPointer = CGPoint(x: laggedMagnifiedOrigin.x + (pointer.x - baseOrigin.x) * locate,
                                    y: laggedMagnifiedOrigin.y + (pointer.y - baseOrigin.y) * locate)
        check("magnification centers on the pointer", hypot(scaledPointer.x - pointer.x, scaledPointer.y - pointer.y) < 0.01)
        f = fresh(); s = run(60, f) { _, _ in at(500, 500) }; check("sits, then sleeps", s.contains(.sit) && f.anim.act == .sleep)
        check("wakes", run(0.3, f) { _, _ in at(530, 500) }.contains(.wake))
        f = fresh(); f.allowSleep = false; check("no nap when off", !run(60, f) { _, _ in at(500, 500) }.contains(.sleep))
        func cues(_ secs: Double, _ g: (Double, Int) -> MouseSample) -> [Act] { let f = fresh(); var l: [Act] = []; for i in 0..<Int(secs * 60) { f.step(1 / 60, g(Double(i) / 60, i)); if let c = f.cue { l.append(c) } }; return l }
        check("one sound per click", cues(1) { _, i in var m = at(500, 500); m.leftClicks = i == 2 ? 1 : 0; return m } == [.leftPaw])
        check("one sound per scroll", cues(1) { _, _ in var m = at(500, 500); m.scroll = 4; return m } == [.roll])
        check("one sound per volume change", cues(1) { _, i in var m = at(500, 500); m.volume = i == 1 ? 0.5 : nil; return m } == [.meow])
        check("hard shake sounds once", cues(1.6) { t, _ in at(500 + 150 * CGFloat(sin(t * 2 * .pi * 4)), 500) } == [.fall])
        check("moving and resting are silent", cues(60) { t, _ in at(500 + min(400, 300 * t), 500) }.isEmpty)
        let broken = Sounds.shared.broken(); check("every sound file plays", broken.isEmpty, broken.joined(separator: " "))
        for _ in 0..<200 { let r = Style.random(); if (try? JSONDecoder().decode(Style.self, from: JSONEncoder().encode(r))) != r { check("style round trip", false) } }
        f = fresh(); _ = run(0.6, f) { _, _ in at(900, 500) }; _ = run(1.5, f) { _, _ in at(900, 500) }
        check("turns back to face you", abs(wrapAngle(f.anim.heading + 0.8)) < 0.1, "\(f.anim.heading)")
        if ProcessInfo.processInfo.environment["CATCURSOR_DIR"] != nil {
            let q = Model(), was = (q.sounds, q.soundVolume, q.locateDelay); q.sounds = false; q.soundVolume = 0.3; q.locateDelay = 0.55
            check("sound settings are remembered", { let r = Model(); return !r.sounds && r.soundVolume == 0.3 }()); q.sounds = was.0; q.soundVolume = was.1
            check("locate delay is remembered", Model().locateDelay == 0.55)
            q.locateDelay = Model.defaultLocateDelay
            check("locate delay restores its default", Model().locateDelay == Model.defaultLocateDelay)
            let a = Model(); a.selected = "marmalade"; a.edit { $0.fur = "3366FF" }; a.edit { $0.name = "Blue" }
            check("editing a built-in makes one copy", a.custom.count == 1 && a.current.name == "Blue" && Style.builtins[1].fur == "F08C2E")
            a.save(); let b = Model(); check("custom style survives a restart", b.custom == a.custom && b.current == a.current)
            b.remove(b.current); check("delete falls back to Midnight", b.custom.isEmpty && b.current.id == "midnight")
        }
        return ok
    }

    /// Plays every reaction on screen with a scripted pointer, saving pictures of the overlay window only.
    static func run(_ o: Overlay, _ m: Model) {
        let s = NSScreen.main!.frame, c = CGPoint(x: s.midX, y: s.midY)
        o.script = { t in
            var x = MouseSample(); x.p = c
            switch t {
            case ..<1.5: x.p = CGPoint(x: c.x + 300 * cos(t * 3), y: c.y + 160 * sin(t * 3))
            case ..<3: x.leftClicks = 0; if abs(t - 2.2) < 0.009 { x.leftClicks = 1 }
            case ..<4: x.scroll = 5
            case ..<5.5: if abs(t - 4.4) < 0.009 { x.volume = 0.8 }
            case ..<7: x.p = CGPoint(x: c.x + 160 * sin(t * 25), y: c.y)
            case ..<10: break
            default: return nil
            }
            return x
        }
        o.start()
        guard let i = CommandLine.arguments.firstIndex(of: "--selftest"), CommandLine.arguments.count > i + 1 else { return }
        let dir = CommandLine.arguments[i + 1]; var n = 0
        Timer.scheduledTimer(withTimeInterval: 0.31, repeats: true) { _ in n += 1; snap(o.windowNumber, "\(dir)/f\(n).png") }
    }

    /// Picture of one of this app's own windows (needs no Screen Recording permission).
    static func snap(_ id: Int, _ path: String) {
        typealias Fn = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?
        guard let f = dlsym(dlopen(nil, RTLD_NOW), "CGWindowListCreateImage") else { return }
        if let i = unsafeBitCast(f, to: Fn.self)(.null, CGWindowListOption.optionIncludingWindow.rawValue, UInt32(id), CGWindowImageOption.boundsIgnoreFraming.rawValue)?.takeRetainedValue() { Still.png(i, path) }
    }
}
