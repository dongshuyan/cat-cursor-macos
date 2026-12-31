import AppKit
import simd

/// Tests that use a scripted mouse, so the real pointer is never moved.
enum SelfTest {
    private struct AlphaMask {
        let width: Int
        let height: Int
        let bits: [Bool]

        var area: Int { bits.reduce(0) { $0 + ($1 ? 1 : 0) } }

        func iou(with other: AlphaMask) -> Double {
            guard width == other.width, height == other.height else { return 0 }
            var intersection = 0, union = 0
            for i in bits.indices {
                if bits[i] && other.bits[i] { intersection += 1 }
                if bits[i] || other.bits[i] { union += 1 }
            }
            return union == 0 ? 1 : Double(intersection) / Double(union)
        }

        func componentCount(minPixels: Int = 4) -> Int {
            var seen = [Bool](repeating: false, count: bits.count), count = 0
            let neighbors = [-1, 0, 1].flatMap { dy in [-1, 0, 1].map { dx in (dx, dy) } }.filter { $0 != (0, 0) }
            for start in bits.indices where bits[start] && !seen[start] {
                var queue = [start], head = 0, size = 0; seen[start] = true
                while head < queue.count {
                    let index = queue[head]; head += 1; size += 1
                    let x = index % width, y = index / width
                    for (dx, dy) in neighbors {
                        let nx = x + dx, ny = y + dy
                        guard nx >= 0, nx < width, ny >= 0, ny < height else { continue }
                        let next = ny * width + nx
                        if bits[next] && !seen[next] { seen[next] = true; queue.append(next) }
                    }
                }
                if size >= minPixels { count += 1 }
            }
            return count
        }

        func circularity() -> Double {
            let a = area
            guard a > 0 else { return 0 }
            var perimeter = 0
            for index in bits.indices where bits[index] {
                let x = index % width, y = index / width
                for (dx, dy) in [(1, 0), (-1, 0), (0, 1), (0, -1)] {
                    let nx = x + dx, ny = y + dy
                    if nx < 0 || nx >= width || ny < 0 || ny >= height || !bits[ny * width + nx] { perimeter += 1 }
                }
            }
            return perimeter == 0 ? 0 : 4 * Double.pi * Double(a) / Double(perimeter * perimeter)
        }
    }

    private static func alphaMask(_ image: CGImage, threshold: UInt8 = 96) -> AlphaMask? {
        guard let raw = image.dataProvider?.data as Data? else { return nil }
        let bytes = [UInt8](raw), bpp = image.bitsPerPixel / 8
        guard bpp >= 4, bytes.count >= image.bytesPerRow * image.height else { return nil }
        var bits = [Bool](repeating: false, count: image.width * image.height)
        for y in 0..<image.height {
            for x in 0..<image.width {
                let i = y * image.bytesPerRow + x * bpp
                bits[y * image.width + x] = bytes[i + 3] >= threshold
            }
        }
        return AlphaMask(width: image.width, height: image.height, bits: bits)
    }

    private static func premultipliedTransparentCorners(_ image: CGImage) -> Bool {
        guard let raw = image.dataProvider?.data as Data? else { return false }
        let bytes = [UInt8](raw), bpp = max(1, image.bitsPerPixel / 8)
        guard bpp >= 4, bytes.count >= image.bytesPerRow * image.height else { return false }
        for (x, y) in [(0, 0), (image.width - 1, 0), (0, image.height - 1), (image.width - 1, image.height - 1)] {
            let i = y * image.bytesPerRow + x * bpp
            if bytes[i] != 0 || bytes[i + 1] != 0 || bytes[i + 2] != 0 || bytes[i + 3] != 0 { return false }
        }
        return true
    }

    private static func meanOpaqueChannel(_ image: CGImage) -> Double? {
        guard let raw = image.dataProvider?.data as Data? else { return nil }
        let bytes = [UInt8](raw), bpp = max(1, image.bitsPerPixel / 8)
        guard bpp >= 4, bytes.count >= image.bytesPerRow * image.height else { return nil }
        var total = 0.0, weight = 0.0
        for y in 0..<image.height {
            for x in 0..<image.width {
                let i = y * image.bytesPerRow + x * bpp
                let a = Double(bytes[i + 3]) / 255
                if a > 0.1 { total += Double(bytes[i]) + Double(bytes[i + 1]) + Double(bytes[i + 2]); weight += 3 }
            }
        }
        return weight > 0 ? total / weight : nil
    }

    /// Runs the follower without any window and checks each reaction.
    static func logic() -> Bool {
        var ok = true
        func check(_ n: String, _ b: Bool, _ note: String = "") { print(b ? "PASS" : "FAIL", n, note); ok = ok && b }
        check("default locate delay is 0.6 seconds", Model.defaultLocateDelay == 0.6)
        check("default locate hold is 2 seconds", Model.defaultLocateHoldDuration == 2 && Model.locateHoldDurationRange.lowerBound == 1 && Model.locateHoldDurationRange.upperBound == 10)
        func run(_ secs: Double, _ f: Follower, _ g: (Double, Int) -> MouseSample) -> Set<Act> { var s = Set<Act>(); for i in 0..<Int(secs * 60) { f.step(1 / 60, g(Double(i) / 60, i)); s.insert(f.anim.act) }; return s }
        func peakLocate(_ secs: Double, _ f: Follower, _ g: (Double, Int) -> MouseSample) -> CGFloat {
            var peak: CGFloat = 1
            for i in 0..<Int(secs * 60) { f.step(1 / 60, g(Double(i) / 60, i)); peak = max(peak, f.locateScale) }
            return peak
        }
        func traceLocate(_ secs: Double, _ f: Follower, _ g: (Double, Int) -> MouseSample) -> [CGFloat] {
            (0..<Int(secs * 60)).map { i in f.step(1 / 60, g(Double(i) / 60, i)); return f.locateScale }
        }
        func traceEvolution(_ secs: Double, _ f: Follower, _ g: (Double, Int) -> MouseSample) -> [CGFloat] {
            (0..<Int(secs * 60)).map { i in f.step(1 / 60, g(Double(i) / 60, i)); return f.evolutionProgress }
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
        f = fresh(); s = run(3.0, f) { t, _ in at(500 + 60 * CGFloat(cos(t * 2 * .pi)), 500 + 60 * CGFloat(sin(t * 2 * .pi))) }; check("slow circular shake purrs", s.contains(.purr) && !s.contains(.fall))
        f = fresh(); s = run(3.0, f) { t, _ in at(500 + 60 * CGFloat(cos(t * 2 * .pi * 3)), 500 + 60 * CGFloat(sin(t * 2 * .pi * 3))) }; check("fast circular shake falls", s.contains(.fall) && !s.contains(.purr))
        f = fresh(); let gentleLocate = peakLocate(1.6, f) { t, _ in at(500 + 35 * CGFloat(sin(t * 2 * .pi * 3)), 500) }; check("gentle shake magnifies", gentleLocate > 1.05 && gentleLocate <= 2.05, "peak \(gentleLocate)")
        f = fresh(); let hardLocate = peakLocate(1.6, f) { t, _ in at(500 + 150 * CGFloat(sin(t * 2 * .pi * 4)), 500) }; check("hard shake magnifies", hardLocate > 1.05 && hardLocate <= 2.05, "peak \(hardLocate)")
        f = fresh(); _ = peakLocate(1.2, f) { t, _ in at(500 + 150 * t, 500) }; check("straight movement does not magnify", f.locateScale < 1.05, "scale \(f.locateScale)")
        f = fresh()
        let shakeEndX = 500 + 150 * CGFloat(sin((95.0 / 60.0) * 2 * .pi * 4))
        _ = peakLocate(1.6, f) { t, _ in at(500 + 150 * CGFloat(sin(t * 2 * .pi * 4)), 500) }
        let firstHold = traceLocate(1.6, f) { _, _ in at(shakeEndX, 500) }
        check("magnification holds at its enlarged size after fast motion stops", (firstHold.min() ?? 0) > 1.85 && f.locateHoldRemaining > 0, "min \(firstHold.min() ?? 0), remaining \(f.locateHoldRemaining), activity \(f.locateHoldActivity)")
        let settledAfterHold = traceLocate(1.8, f) { _, _ in at(shakeEndX, 500) }
        check("magnification settles after the default hold", (settledAfterHold.last ?? 2) < 1.05 && f.locateHoldRemaining == 0, "scale \(settledAfterHold.last ?? 0), remaining \(f.locateHoldRemaining)")
        f = fresh(); f.locateHoldDuration = 1
        _ = peakLocate(1.6, f) { t, _ in at(500 + 150 * CGFloat(sin(t * 2 * .pi * 4)), 500) }
        let shortHold = traceLocate(0.8, f) { _, _ in at(shakeEndX, 500) }
        check("one second hold setting is respected", (shortHold.min() ?? 0) > 1.85 && f.locateHoldRemaining > 0, "min \(shortHold.min() ?? 0), remaining \(f.locateHoldRemaining)")
        _ = traceLocate(0.9, f) { _, _ in at(shakeEndX, 500) }
        check("one second hold timer eventually expires", f.locateHoldRemaining == 0, "remaining \(f.locateHoldRemaining)")
        _ = traceLocate(0.8, f) { _, _ in at(shakeEndX, 500) }
        check("one second hold starts recovery", f.locateScale < 1.05, "scale \(f.locateScale)")
        f = fresh(); f.locateHoldDuration = 10
        _ = peakLocate(1.6, f) { t, _ in at(500 + 150 * CGFloat(sin(t * 2 * .pi * 4)), 500) }
        _ = traceLocate(3.0, f) { _, _ in at(shakeEndX, 500) }
        check("ten second hold setting remains active", f.locateHoldRemaining > 6.0 && f.locateScale > 1.5, "scale \(f.locateScale), remaining \(f.locateHoldRemaining)")
        f = fresh()
        _ = peakLocate(1.6, f) { t, _ in at(500 + 150 * CGFloat(sin(t * 2 * .pi * 4)), 500) }
        _ = traceLocate(0.8, f) { _, _ in at(shakeEndX, 500) }
        let resumedEndX = shakeEndX + 550
        _ = traceLocate(0.20, f) { t, _ in at(shakeEndX + 3000 * CGFloat(t), 500) }
        _ = traceLocate(1.6, f) { _, _ in at(resumedEndX, 500) }
        check("new fast motion restarts the hold window", f.locateHoldRemaining > 0, "remaining \(f.locateHoldRemaining)")
        f = fresh()
        _ = peakLocate(1.6, f) { t, _ in at(500 + 150 * CGFloat(sin(t * 2 * .pi * 4)), 500) }
        _ = traceLocate(0.5, f) { _, _ in at(shakeEndX, 500) }
        var click = at(shakeEndX, 500); click.leftClicks = 1; f.step(1 / 60, click)
        check("click cancels the hold immediately", f.locateHoldRemaining == 0, "remaining \(f.locateHoldRemaining)")
        _ = run(0.6, f) { _, _ in at(shakeEndX, 500) }
        check("click cancellation starts recovery", f.locateScale < 1.2, "scale \(f.locateScale)")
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
        f = fresh()
        let defaultBeforeGate = traceLocate(0.55, f) { t, _ in at(500 + 900 * t, 500) }
        check("default 0.6 second gate holds at 0.55", (defaultBeforeGate.max() ?? 1) < 1.05, "peak \(defaultBeforeGate.max() ?? 0)")
        let defaultAfterGate = traceLocate(0.10, f) { t, _ in at(995 + 900 * t, 500) }
        check("default 0.6 second gate opens after 0.65", (defaultAfterGate.max() ?? 1) > 1.05, "peak \(defaultAfterGate.max() ?? 0)")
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
        let blackTigerStyle = Style.builtins[0]
        let tigerStyle = Style.builtins[1]   // keep the existing orange target as the action baseline
        check("Midnight selects the black tiger palette", blackTigerStyle.tigerPalette == .black)
        check("Tuxedo selects the black tiger palette", Style.builtins[2].tigerPalette == .black)
        check("Santa Paws selects the black tiger palette", Style.builtins[10].tigerPalette == .black)
        check("Marmalade selects the orange tiger palette", tigerStyle.tigerPalette == .orange)
        let tigerPose = Pose(), liveTigerAnchor = V2(97, 58)
        let tiger0 = buildRig(tigerPose, style: tigerStyle, heading: -2.3, eyes: .open, spinner: -1, time: 0, evolution: 0, tigerAnchor: liveTigerAnchor, tigerHeading: -2.3)
        let tiger1 = buildRig(tigerPose, style: tigerStyle, heading: -2.3, eyes: .open, spinner: -1, time: 0, evolution: 1, tigerAnchor: liveTigerAnchor, tigerHeading: -2.3)
        check("tiger target progress reaches one", abs(tiger0.u.form.x) < 0.001 && abs(tiger1.u.form.x - 1) < 0.001)
        check("tiger target keeps its paw anchor", hypot(tiger0.u.tiger.x - liveTigerAnchor.x, tiger0.u.tiger.y - liveTigerAnchor.y) < 0.001 && hypot(tiger1.u.tiger.x - liveTigerAnchor.x, tiger1.u.tiger.y - liveTigerAnchor.y) < 0.001)
        let mirroredTiger = buildRig(tigerPose, style: tigerStyle, heading: -0.8, eyes: .open, spinner: -1, time: 0, evolution: 1, tigerAnchor: liveTigerAnchor, tigerHeading: -0.8)
        check("mirrored tiger keeps its paw anchor", hypot(mirroredTiger.u.tiger.x - liveTigerAnchor.x, mirroredTiger.u.tiger.y - liveTigerAnchor.y) < 0.001)
        check("tiger mirror follows heading", tiger1.u.tiger2.w < 0.01 && mirroredTiger.u.tiger2.w > 0.99)
        let verticalTiger = buildRig(tigerPose, style: tigerStyle, heading: .pi / 2, eyes: .open, spinner: -1, time: 0, evolution: 1, tigerAnchor: liveTigerAnchor, tigerHeading: .pi / 2)
        check("tiger mirror follows the current heading", abs(verticalTiger.u.tiger2.w - 0.5) < 0.001)
        f = fresh(); _ = run(0.9, f) { t, _ in at(500 + 700 * t, 500) }
        let rightMirror = f.tigerMirrorBlend
        _ = run(0.4, f) { t, _ in at(1130, 500 + 700 * t) }
        check("live tiger mirror holds through vertical", rightMirror > 0.8 && abs(f.tigerMirrorBlend - rightMirror) < 0.15, "before \(rightMirror), after \(f.tigerMirrorBlend)")
        _ = run(0.9, f) { t, _ in at(1130 - 700 * t, 780) }
        check("live tiger mirror eases to the other side", f.tigerMirrorBlend < rightMirror && f.tigerMirrorBlend > 0, "blend \(f.tigerMirrorBlend)")
        let actionTiger = buildRig(tigerPose, style: tigerStyle, heading: .pi / 2, eyes: .open, spinner: -1, time: 0, evolution: 1, tigerAnchor: liveTigerAnchor, tigerHeading: .pi / 2, tigerRotation: 0.18)
        check("tiger target ignores procedural action rotation", abs(actionTiger.u.tiger2.x) < 0.001 && abs(actionTiger.u.tiger2.y - 1) < 0.001 && abs(actionTiger.u.tiger2.z - 1) < 0.001)
        var catWithOldPicture = tigerStyle; catWithOldPicture.imageFile = "old-picture.png"
        let switchedBackCat = buildRig(tigerPose, style: catWithOldPicture, heading: -2.3, eyes: .open, spinner: -1, time: 0, evolution: 1)
        check("cat skin evolves after leaving picture mode", abs(switchedBackCat.u.form.x - 1) < 0.001)
        let foxStyle = Style.builtins[6]
        let foxRig = buildRig(tigerPose, style: foxStyle, heading: -2.3, eyes: .open, spinner: -1, time: 0, evolution: 1)
        check("non-cat skins stay on the cat rig", foxRig.u.form.x == 0)
        check("bundled tiger texture loads", Renderer.shared.tigerAssetAvailable)
        check("bundled black tiger texture loads", Renderer.shared.tigerBlackAssetAvailable)
        check("bundled tiger SDF loads", Renderer.shared.tigerSDFAssetAvailable)
        check("bundled tiger action atlas loads", Renderer.shared.tigerActionAssetAvailable)
        check("bundled black tiger action atlas loads", Renderer.shared.tigerBlackActionAssetAvailable)
        check("orange tiger palette has complete assets", Renderer.shared.tigerAssetsAvailable(for: .orange))
        check("black tiger palette has complete assets", Renderer.shared.tigerAssetsAvailable(for: .black))
        if let orange = Still.image(tigerStyle, evolution: 1, includeEffects: false), let black = Still.image(blackTigerStyle, evolution: 1, includeEffects: false),
           let orangeMean = meanOpaqueChannel(orange), let blackMean = meanOpaqueChannel(black) {
            check("white tiger artwork is visibly brighter than orange", blackMean > orangeMean * 1.20 && blackMean > 150, "white \(blackMean), orange \(orangeMean)")
        } else {
            check("white tiger artwork is visibly brighter than orange", false, "preview unavailable")
        }
        let tigerCatalog = TigerAnimationCatalog.shared
        check("tiger action manifest loads", tigerCatalog.loadedManifest && tigerCatalog.frameCount(for: .walk) == 8 && tigerCatalog.frameCount(for: .run) == 8 && tigerCatalog.frameCount(for: .drag) == 6 && tigerCatalog.frameCount(for: .purr) == 8 && tigerCatalog.frameCount(for: .fall) == 12)
        let expectedCells: [Act: [(Int, Int)]] = [
            .walk: [(0, 5), (1, 5), (2, 5), (0, 4), (1, 4), (2, 4), (0, 3), (1, 3)],
            .run: [(2, 3), (3, 3), (0, 2), (1, 2), (2, 2), (3, 2), (0, 1), (1, 1)],
            .drag: [(2, 1), (3, 1), (0, 0), (1, 0), (2, 0), (3, 0)],
            .purr: [(0, 7), (1, 7), (2, 7), (3, 7), (0, 6), (1, 6), (2, 6), (3, 6)],
            .fall: [(0, 10), (1, 10), (2, 10), (3, 10), (0, 9), (1, 9), (2, 9), (3, 9), (0, 8), (1, 8), (2, 8), (3, 8)]
        ]
        let manifestCellsOK = expectedCells.allSatisfy { act, cells in
            cells.enumerated().allSatisfy { i, cell in
                guard let frame = tigerCatalog.frame(for: act, phase: (Float(i) + 0.01) / Float(cells.count)) else { return false }
                let col = Int((frame.uvRect.x * 4).rounded())
                let row = Int((frame.uvRect.y * 11).rounded())
                return (col, row) == cell
            }
        }
        check("tiger action manifest maps the packed atlas", manifestCellsOK)
        let walkFrame0 = tigerCatalog.frame(for: .walk, phase: 0)
        let walkFrame1 = tigerCatalog.frame(for: .walk, phase: 0.24)
        let runFrame = tigerCatalog.frame(for: .run, phase: 0.24)
        let dragFrame = tigerCatalog.frame(for: .drag, phase: 0.24)
        check("tiger action frame selection follows phase", walkFrame0?.index != walkFrame1?.index && runFrame != nil && dragFrame != nil)
        let purrFrame0 = tigerCatalog.frame(for: .purr, phase: 0, time: 0)
        let purrFrame1 = tigerCatalog.frame(for: .purr, phase: 0, time: 0.75)
        let fallFrame0 = tigerCatalog.frame(for: .fall, phase: 0, time: 0)
        let fallFrame1 = tigerCatalog.frame(for: .fall, phase: 0, time: 1.0)
        let fallFrameLast = tigerCatalog.frame(for: .fall, phase: 0, time: 2.6)
        check("tiger purr frame selection follows time", purrFrame0?.index == 0 && purrFrame1?.index == 3)
        check("tiger fall frame selection follows time", fallFrame0?.index == 0 && fallFrame1?.index == 5 && fallFrameLast?.index == 11)
        let anchorsOK = (0..<8).allSatisfy { i in
            guard let frame = tigerCatalog.frame(for: .walk, phase: Float(i) / 8) else { return false }
            return frame.anchor.x >= 0.75 && frame.anchor.x <= 0.95 && abs(frame.anchor.y - 0.013) < 0.001
        }
        check("tiger action anchors target the leading paw", anchorsOK)
        let actionRig0 = buildRig(tigerPose, style: tigerStyle, heading: -2.3, eyes: .open, spinner: -1, time: 0, evolution: 1, tigerAnchor: liveTigerAnchor, tigerHeading: -2.3, tigerFrame: walkFrame0)
        let actionRig1 = buildRig(tigerPose, style: tigerStyle, heading: -2.3, eyes: .open, spinner: -1, time: 0, evolution: 1, tigerAnchor: liveTigerAnchor, tigerHeading: -2.3, tigerFrame: walkFrame1)
        check("tiger action UV is present", actionRig0.u.tigerAction2.z > 0.5 && actionRig0.u.tigerAction.z > 0 && actionRig1.u.tigerAction.x != actionRig0.u.tigerAction.x)
        let catAnimator0 = Animator(); catAnimator0.play(.walk); catAnimator0.seek(0.04)
        let catAnimator1 = Animator(); catAnimator1.play(.walk); catAnimator1.seek(0.54)
        let catRig0 = buildRig(catAnimator0.pose, style: tigerStyle, heading: -2.3, eyes: catAnimator0.eyes, spinner: -1, time: catAnimator0.time, evolution: 0)
        let catRig1 = buildRig(catAnimator1.pose, style: tigerStyle, heading: -2.3, eyes: catAnimator1.eyes, spinner: -1, time: catAnimator1.time, evolution: 0)
        check("ordinary cat keeps procedural motion", simd_distance(catRig0.prims[1].a, catRig1.prims[1].a) > 0.01)
        let morphCat0 = Still.image(tigerStyle, act: .walk, t: 0.04, evolution: 0.5).flatMap { alphaMask($0) }
        let morphCat1 = Still.image(tigerStyle, act: .walk, t: 0.54, evolution: 0.5).flatMap { alphaMask($0) }
        check("morph silhouette stays stable while pose advances", morphCat0 != nil && morphCat1 != nil && morphCat0!.iou(with: morphCat1!) > 0.995)
        let foxWalk0 = Still.image(foxStyle, act: .walk, t: 0.04, evolution: 1).flatMap { alphaMask($0) }
        let foxWalk1 = Still.image(foxStyle, act: .walk, t: 0.54, evolution: 1).flatMap { alphaMask($0) }
        check("non-cat skins keep procedural motion", foxWalk0 != nil && foxWalk1 != nil && foxWalk0!.iou(with: foxWalk1!) < 0.995)
        for (label, act, times) in [("walk", Act.walk, [Float(0), 0.24]), ("run", .run, [Float(0), 0.24]), ("drag", .drag, [Float(0), 0.24]), ("purr", .purr, [Float(0), 0.75]), ("fall", .fall, [Float(0), 0.8])] {
            let first = Still.image(tigerStyle, act: act, t: times[0], evolution: 1, includeEffects: false).flatMap { alphaMask($0) }
            let second = Still.image(tigerStyle, act: act, t: times[1], evolution: 1, includeEffects: false).flatMap { alphaMask($0) }
            check("tiger \(label) frames animate", first != nil && second != nil && first!.iou(with: second!) < 0.995)
        }
        for (label, act, times) in [("walk", Act.walk, [Float(0), 0.24]), ("run", .run, [Float(0), 0.24]), ("drag", .drag, [Float(0), 0.24]), ("purr", .purr, [Float(0), 0.75]), ("fall", .fall, [Float(0), 0.8])] {
            let first = Still.image(blackTigerStyle, act: act, t: times[0], evolution: 1, includeEffects: false).flatMap { alphaMask($0) }
            let second = Still.image(blackTigerStyle, act: act, t: times[1], evolution: 1, includeEffects: false).flatMap { alphaMask($0) }
            check("black tiger \(label) frames animate", first != nil && second != nil && first!.iou(with: second!) < 0.995)
        }
        var actionFramesIntact = true
        var brokenActionFrames: [String] = []
        for (label, act, count, gait) in [("walk", Act.walk, 8, Float(1.6)), ("run", .run, 8, Float(2.6)), ("drag", .drag, 6, Float(1.3))] {
            for i in 0..<count {
                let phase = (Float(i) + 0.01) / (Float(count) * gait)
                for heading in [Float(-2.3), Float(-0.8)] {
                    guard let mask = Still.image(tigerStyle, act: act, t: phase, heading: heading, evolution: 1, includeEffects: false).flatMap({ alphaMask($0) }) else {
                        actionFramesIntact = false; brokenActionFrames.append("\(label)-\(i)-missing"); continue
                    }
                    if mask.componentCount(minPixels: 1000) != 1 {
                        actionFramesIntact = false; brokenActionFrames.append("\(label)-\(i)-components=\(mask.componentCount())")
                    }
                }
            }
        }
        let idleTiger0 = Still.image(tigerStyle, act: .idle, t: 0, evolution: 1, includeEffects: false).flatMap { alphaMask($0) }
        let idleTiger1 = Still.image(tigerStyle, act: .idle, t: 0.5, evolution: 1, includeEffects: false).flatMap { alphaMask($0) }
        check("unsupported tiger states reuse animated walk frames", idleTiger0 != nil && idleTiger1 != nil && idleTiger0!.iou(with: idleTiger1!) < 0.995)
        for (label, act, count, duration) in [("purr", Act.purr, 8, Float(2.0)), ("fall", .fall, 12, Float(2.6))] {
            for i in 0..<count {
                let time = (Float(i) + 0.01) * duration / Float(count)
                for heading in [Float(-2.3), Float(-0.8)] {
                    guard let mask = Still.image(tigerStyle, act: act, t: time, heading: heading, evolution: 1, includeEffects: false).flatMap({ alphaMask($0) }) else {
                        actionFramesIntact = false; brokenActionFrames.append("\(label)-\(i)-missing"); continue
                    }
                    if mask.componentCount(minPixels: 1000) != 1 {
                        actionFramesIntact = false; brokenActionFrames.append("\(label)-\(i)-components=\(mask.componentCount())")
                    }
                }
            }
        }
        check("tiger action frames keep one intact silhouette", actionFramesIntact, brokenActionFrames.prefix(4).joined(separator: "; "))
        let handoffStages: [Float] = [0.93, 0.94, 0.97, 0.99, 1]
        let handoffMasks = handoffStages.compactMap { Still.image(tigerStyle, act: .walk, t: 0.01, heading: -2.3, scale: 1.0, evolution: $0).flatMap { alphaMask($0) } }
        let handoffIoU = zip(handoffMasks, handoffMasks.dropFirst()).map { $0.iou(with: $1) }.min() ?? 0
        check("tiger action handoff stays continuous", handoffMasks.count == handoffStages.count && handoffIoU >= 0.60, "min IoU \(handoffIoU)")
        f = fresh(); _ = run(0.75, f) { t, _ in at(500 + 150 * CGFloat(sin(t * 2 * .pi * 4)), 500) }
        let lockedHeading = f.evolutionHeading
        _ = run(0.1, f) { t, _ in at(500 + 150 * CGFloat(cos(t * 2 * .pi * 5)), 500 + 150 * CGFloat(sin(t * 2 * .pi * 5))) }
        check("tiger morph locks its mirror direction", lockedHeading != nil && f.evolutionHeading != nil && abs(wrapAngle(f.evolutionHeading! - lockedHeading!)) < 0.001, "before \(String(describing: lockedHeading)) after \(String(describing: f.evolutionHeading))")
        _ = run(4.0, f) { _, _ in at(500, 500) }
        check("tiger completion releases its heading lock", f.evolutionHeading == nil, "heading \(String(describing: f.evolutionHeading))")
        check("tiger morph recovers with locate", f.evolutionProgress < 0.05, "progress \(f.evolutionProgress)")
        // A sudden direction change after the tiger is visible must hand the
        // mirror and paw anchor back smoothly instead of flipping on one frame.
        f = fresh(); var previousPaw = f.pawOffset; var maxCompletionPawStep: CGFloat = 0; var sawCompletion = false
        for i in 0..<240 {
            let t = Double(i) / 60
            let p = i < 120 ? at(500 + 700 * CGFloat(t), 500) : at(1900 - 700 * CGFloat(t - 2), 500)
            f.step(1 / 60, p)
            if f.evolutionProgress > 0.98 { sawCompletion = true; maxCompletionPawStep = max(maxCompletionPawStep, hypot(f.pawOffset.x - previousPaw.x, f.pawOffset.y - previousPaw.y)) }
            previousPaw = f.pawOffset
        }
        check("tiger completion hands off its paw smoothly", sawCompletion && maxCompletionPawStep < 8, "saw completion \(sawCompletion), max step \(maxCompletionPawStep)")
        // Releasing a purr while the morph is returning must preserve the
        // procedural spin continuously through the final cat frames.
        f = fresh(); _ = run(1.6, f) { t, _ in at(500 + 35 * CGFloat(sin(t * 2 * .pi * 3)), 500) }
        var previousVisualHeading = f.evolutionHeading ?? f.anim.heading + f.anim.spin
        var maxPurrRecoveryHeadingStep: Float = 0; var sawPurrRecovery = false
        for _ in 0..<180 {
            f.step(1 / 60, at(500, 500))
            let visualHeading = f.evolutionHeading ?? f.anim.heading + f.anim.spin
            if f.anim.act == .purr || f.anim.act == .fall {
                sawPurrRecovery = true
                let step = abs(wrapAngle(visualHeading - previousVisualHeading))
                maxPurrRecoveryHeadingStep = max(maxPurrRecoveryHeadingStep, step)
            }
            previousVisualHeading = visualHeading
        }
        check("purr recovery keeps heading smooth", sawPurrRecovery && maxPurrRecoveryHeadingStep < 0.4, "saw purr \(sawPurrRecovery), max step \(maxPurrRecoveryHeadingStep)")
        // Stop early enough that the fall's real spin frames overlap the
        // locate recovery, rather than testing only its settled final pose.
        f = fresh(); _ = run(1.0, f) { t, _ in at(500 + 150 * CGFloat(sin(t * 2 * .pi * 4)), 500) }
        previousVisualHeading = f.evolutionHeading ?? f.anim.heading + f.anim.spin
        var previousFallSpin = f.anim.spin
        var maxFallRecoveryHeadingStep: Float = 0; var maxFallSpinStep: Float = 0
        var sawFallRecovery = false; var sawFallSpin = false
        for _ in 0..<180 {
            f.step(1 / 60, at(500, 500))
            let visualHeading = f.evolutionHeading ?? f.anim.heading + f.anim.spin
            if f.anim.act == .fall {
                sawFallRecovery = true
                maxFallRecoveryHeadingStep = max(maxFallRecoveryHeadingStep, abs(wrapAngle(visualHeading - previousVisualHeading)))
                maxFallSpinStep = max(maxFallSpinStep, abs(wrapAngle(f.anim.spin - previousFallSpin)))
                if abs(wrapAngle(f.anim.spin - previousFallSpin)) > 0.001 { sawFallSpin = true }
            }
            previousFallSpin = f.anim.spin
            previousVisualHeading = visualHeading
        }
        check("fall recovery keeps heading smooth", sawFallRecovery && sawFallSpin && maxFallRecoveryHeadingStep < 0.4, "saw fall \(sawFallRecovery), saw spin \(sawFallSpin), max step \(maxFallRecoveryHeadingStep), spin step \(maxFallSpinStep)")
        f = fresh(); _ = run(1.6, f) { t, _ in at(500 + 150 * CGFloat(sin(t * 2 * .pi * 4)), 500) }
        let hadEvolution = f.evolutionProgress > 0.9
        f.evolutionEnabled = false; f.step(1 / 60, at(500, 500))
        check("disabling tiger evolution clears stale state", hadEvolution && f.evolutionProgress == 0 && f.evolutionHeading == nil)
        f = fresh(); _ = run(1.6, f) { t, _ in at(500 + 150 * CGFloat(sin(t * 2 * .pi * 4)), 500) }
        var tigerDragSample = at(500, 500); tigerDragSample.left = true; tigerDragSample.leftClicks = 1; f.step(1 / 60, tigerDragSample)
        tigerDragSample.leftClicks = 0; tigerDragSample.p = CGPoint(x: 560, y: 500); f.step(1 / 60, tigerDragSample)
        check("completed tiger keeps drag state", f.evolutionProgress > 0.9 && f.anim.act == .drag, "progress \(f.evolutionProgress) act \(f.anim.act.rawValue)")
        // A fully evolved tiger should expose both locomotion bands even though
        // the underlying procedural cat act may remain in its own hysteresis.
        f = fresh(); _ = run(1.6, f) { t, _ in at(500 + 500 * t, 500) }
        let slowDragStartProgress = f.evolutionProgress
        var tigerClips: Set<Act> = []
        for i in 0..<90 {
            f.step(1 / 60, at(1300 + 250 * Double(i) / 60, 500)); tigerClips.insert(f.anim.tigerAct)
        }
        for i in 0..<90 {
            f.step(1 / 60, at(1675 + 550 * Double(i) / 60, 500)); tigerClips.insert(f.anim.tigerAct)
        }
        check("tiger exposes walk and run bands", tigerClips.contains(.walk) && tigerClips.contains(.run), tigerClips.map(\.rawValue).sorted().joined(separator: ","))
        f = fresh(); _ = run(1.6, f) { t, _ in at(500 + 500 * t, 500) }
        var dragSlow = at(1300, 500); dragSlow.left = true; dragSlow.leftClicks = 1; f.step(1 / 60, dragSlow)
        var dragSeen = false, dragStayed = true, minAfterDragProgress: CGFloat = 1, firstDragFrame = -1
        for i in 0..<180 {
            dragSlow.leftClicks = 0; dragSlow.p = CGPoint(x: 1300 + CGFloat(i + 1), y: 500); f.step(1 / 60, dragSlow)
            if f.anim.tigerAct == .drag { if !dragSeen { firstDragFrame = i }; dragSeen = true }
            if dragSeen { minAfterDragProgress = min(minAfterDragProgress, f.evolutionProgress); dragStayed = dragStayed && f.anim.tigerAct == .drag }
        }
        check("slow tiger drag stays latched", dragSeen && dragStayed && minAfterDragProgress > 0.88 && f.evolutionProgress > 0.98, "start \(slowDragStartProgress), progress \(f.evolutionProgress) clip \(f.anim.tigerAct.rawValue), first \(firstDragFrame), minProgress \(minAfterDragProgress)")
        let dragProgressBeforeRelease = f.evolutionProgress
        dragSlow.left = false; f.step(1 / 60, dragSlow)
        check("tiger drag releases after button up", dragProgressBeforeRelease > 0.98 && (f.evolutionProgress < dragProgressBeforeRelease || f.anim.tigerAct != .drag))
        if let morphImage = Still.image(tigerStyle, evolution: 0.5) {
            check("tiger morph transparent corners stay premultiplied", premultipliedTransparentCorners(morphImage))
        } else {
            check("tiger morph transparent corners stay premultiplied", false, "image unavailable")
        }
        for (name, act) in [("purr", Act.purr), ("fall", .fall), ("drag", .drag)] {
            check("tiger \(name) renders", Still.image(tigerStyle, act: act, evolution: 1) != nil)
        }
        let actionAnimator = Animator(); actionAnimator.play(.fall); actionAnimator.seek(1)
        check("tiger action does not change the target transform", buildRig(actionAnimator.pose, style: tigerStyle, heading: -2.3, eyes: actionAnimator.eyes, spinner: -1, time: 1, evolution: 1, tigerHeading: -2.3, tigerRotation: 0.18).u.tiger2.x == 0)
        f = fresh(); let earlyEvolution = traceEvolution(0.5, f) { t, _ in at(500 + 150 * CGFloat(sin(t * 2 * .pi * 4)), 500) }
        check("tiger morph waits for locate delay", (earlyEvolution.max() ?? 0) < 0.05, "peak \(earlyEvolution.max() ?? 0)")
        f = fresh(); let activeEvolution = traceEvolution(1.6, f) { t, _ in at(500 + 150 * CGFloat(sin(t * 2 * .pi * 4)), 500) }
        check("tiger morph reaches locate state", (activeEvolution.max() ?? 0) > 0.95, "peak \(activeEvolution.max() ?? 0)")
        let monotonicEvolution = zip(activeEvolution, activeEvolution.dropFirst()).allSatisfy { $0.1 + 0.001 >= $0.0 }
        check("tiger morph progress is monotonic", monotonicEvolution)
        let visibleMorphFrames = activeEvolution.filter { $0 >= 0.10 && $0 < 0.95 }.count
        check("tiger morph has at least eighteen visible intermediate frames", visibleMorphFrames >= 18, "frames \(visibleMorphFrames)")
        let morphWindow = activeEvolution.enumerated().filter { $0.offset >= 35 && $0.offset <= 50 }.map { "\($0.offset)=\(Double($0.element))" }.joined(separator: ",")
        print("MORPH_PROGRESS firstContour=\(activeEvolution.firstIndex { $0 >= 0.34 } ?? -1) fullContour=\(activeEvolution.firstIndex { $0 >= 0.84 } ?? -1) firstColour=\(activeEvolution.firstIndex { $0 >= 0.90 } ?? -1) values=\(morphWindow)")
        // Keep the silhouette regression separate from the final hero-to-
        // action handoff below. The last 10% intentionally introduces the
        // real moving frame, so it is measured by the dedicated handoff test.
        let morphStages = (0...27).map { Float($0) / 30 }
        let morphMasks = morphStages.compactMap { Still.image(tigerStyle, heading: -2.3, scale: 1.0, evolution: $0).flatMap { alphaMask($0) } }
        let brokenMorphStages = morphMasks.enumerated().filter { $0.element.componentCount() != 1 }.map { "\($0.offset)=\($0.element.componentCount())" }
        let componentsOK = morphMasks.count == morphStages.count && brokenMorphStages.isEmpty
        let adjacentIoUs = zip(morphMasks, morphMasks.dropFirst()).map { $0.iou(with: $1) }
        let midCircularities = morphMasks.enumerated().filter { $0.offset >= 6 && $0.offset <= 14 }.map { $0.element.circularity() }
        let minAdjacentIoU = adjacentIoUs.min() ?? 0
        let maxMidCircularity = midCircularities.max() ?? 1
        check("tiger morph masks stay connected", componentsOK, brokenMorphStages.joined(separator: ","))
        check("tiger morph silhouette frames stay smooth", minAdjacentIoU >= 0.78, "min IoU \(minAdjacentIoU)")
        check("tiger morph middle is not a circular blob", maxMidCircularity < 0.82, "max circularity \(maxMidCircularity)")
        print("MORPH_MASK frames=\(morphMasks.count) minAdjacentIoU=\(minAdjacentIoU) maxMidCircularity=\(maxMidCircularity)")
        let keyStages: [Float] = [0, 0.12, 0.26, 0.42, 0.58, 0.74, 0.86, 0.94, 1]
        let keyMasks = keyStages.compactMap { Still.image(tigerStyle, heading: -2.3, scale: 1.0, evolution: $0).flatMap { alphaMask($0) } }
        let visibleKeyTransitions = zip(keyMasks, keyMasks.dropFirst()).filter { $0.iou(with: $1) < 0.995 }.count
        check("tiger morph has at least six distinct silhouette stages", visibleKeyTransitions >= 6, "transitions \(visibleKeyTransitions)")
        print("MORPH_KEYS stages=\(keyMasks.count) visibleTransitions=\(visibleKeyTransitions)")
        let morphActions: [(Act, Float)] = [(.idle, 0), (.purr, 0.7), (.fall, 1.4), (.roll, 0.7), (.drag, 0.3)]
        let morphHeadings: [Float] = [-2.3, -0.8, .pi / 2]
        var actionMasksOK = true, brokenActionMasks: [String] = []
        func morphFrame(_ action: Act, _ time: Float, _ heading: Float, _ stage: Float) -> CGImage? {
            let animator = Animator(); animator.heading = heading; animator.play(action); animator.seek(time)
            let p = stage > 0 ? Pose() : animator.pose
            let catHeading = stage > 0 ? heading : heading + animator.spin
            let frame = buildRig(p, style: tigerStyle, heading: catHeading, eyes: animator.eyes, spinner: -1, time: time, evolution: stage, tigerHeading: heading)
            return Renderer.shared.image(frame, crop: CGRect(x: 0, y: 0, width: 240, height: 220), scale: 0.8)
        }
        for action in morphActions {
            for heading in morphHeadings {
                for stage in [Float(0.3), 0.6, 0.9] {
                    guard let image = morphFrame(action.0, action.1, heading, stage), let mask = alphaMask(image) else { actionMasksOK = false; continue }
                    let components = mask.componentCount()
                    if components != 1 { actionMasksOK = false; brokenActionMasks.append("act=\(action.0) heading=\(heading) stage=\(stage) components=\(components)") }
                }
            }
        }
        check("tiger morph stays connected across actions and headings", actionMasksOK, brokenActionMasks.prefix(4).joined(separator: "; "))
        f = fresh(); _ = run(0.6, f) { _, _ in at(900, 500) }; _ = run(1.5, f) { _, _ in at(900, 500) }
        check("turns back to face you", abs(wrapAngle(f.anim.heading + 0.8)) < 0.1, "\(f.anim.heading)")
        if ProcessInfo.processInfo.environment["CATCURSOR_DIR"] != nil {
            let q = Model(), was = (q.sounds, q.soundVolume, q.locateDelay, q.locateHoldDuration, q.enabled, q.selected); q.sounds = false; q.soundVolume = 0.3; q.locateDelay = 0.55; q.locateHoldDuration = 7
            check("sound settings are remembered", { let r = Model(); return !r.sounds && r.soundVolume == 0.3 }()); q.sounds = was.0; q.soundVolume = was.1
            check("locate delay is remembered", Model().locateDelay == 0.55)
            check("locate hold setting is remembered", Model().locateHoldDuration == 7)
            q.locateDelay = Model.defaultLocateDelay
            q.locateHoldDuration = Model.defaultLocateHoldDuration
            check("locate delay restores its default", Model().locateDelay == Model.defaultLocateDelay)
            check("locate hold restores its default", Model().locateHoldDuration == Model.defaultLocateHoldDuration)
            q.restoreNormalMouse(); check("normal mouse disables Cat Cursor", !q.enabled)
            q.selectStyle("midnight"); check("selecting a skin enables Cat Cursor", q.enabled && q.selected == "midnight")
            let a = Model(); a.selected = "marmalade"; a.edit { $0.fur = "3366FF" }; a.edit { $0.name = "Blue" }
            check("editing a built-in makes one copy", a.custom.count == 1 && a.current.name == "Blue" && Style.builtins[1].fur == "F08C2E")
            a.save(); let b = Model(); check("custom style survives a restart", b.custom == a.custom && b.current == a.current)
            b.remove(b.current); check("delete falls back to Midnight", b.custom.isEmpty && b.current.id == "midnight")
            q.sounds = was.0; q.soundVolume = was.1; q.locateDelay = was.2; q.locateHoldDuration = was.3; q.enabled = was.4; q.selected = was.5
        }
        return ok
    }

    /// Visual acceptance sheet for the independent tiger target. The rows are
    /// black cat, orange cat and a second cat skin. The columns are the cat,
    /// spatial transition and complete tiger stages.
    private static func aspectFit(_ image: CGImage, in cell: CGRect) -> CGRect {
        let scale = min(cell.width / CGFloat(image.width), cell.height / CGFloat(image.height))
        let size = CGSize(width: CGFloat(image.width) * scale, height: CGFloat(image.height) * scale)
        return CGRect(x: cell.midX - size.width / 2, y: cell.midY - size.height / 2, width: size.width, height: size.height)
    }

    static func morphSheet(_ path: String) {
        let styles = [Style.builtins[0], Style.builtins[1], Style.builtins[5]]
        let stages: [Float] = [0, 0.5, 1]
        let cellW = 360, cellH = 290, width = cellW * stages.count, height = cellH * styles.count
        guard let c = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return }
        c.setFillColor(NSColor(hex: "E8E8E8").cgColor); c.fill(CGRect(x: 0, y: 0, width: width, height: height))
        for (row, style) in styles.enumerated() {
            for (col, stage) in stages.enumerated() {
                if let g = Still.image(style, heading: -2.3, scale: 1.5, evolution: stage) {
                    c.draw(g, in: aspectFit(g, in: CGRect(x: col * cellW + 8, y: row * cellH + 8, width: cellW - 16, height: cellH - 16)))
                }
            }
        }
        if let i = c.makeImage() { Still.png(i, path) }
    }

    /// Higher-resolution detail sheet for checking the tiger head, chest,
    /// paws and the spatial reveal boundary.
    static func morphDetail(_ path: String) {
        let stages: [Float] = [0, 0.10, 0.20, 0.30, 0.40, 0.50, 0.60, 0.70, 0.80, 0.90, 1]
        let cellW = 220, cellH = 360, width = cellW * stages.count, height = cellH
        guard let c = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return }
        c.setFillColor(NSColor(hex: "E8E8E8").cgColor); c.fill(CGRect(x: 0, y: 0, width: width, height: height))
        for (col, stage) in stages.enumerated() {
            if let g = Still.image(Style.builtins[0], heading: -2.3, scale: 2.5, evolution: stage) {
                c.draw(g, in: aspectFit(g, in: CGRect(x: col * cellW + 8, y: 8, width: cellW - 16, height: cellH - 16)))
            }
        }
        if let i = c.makeImage() { Still.png(i, path) }
    }

    /// 60 Hz review strip. This keeps the real frame cadence visible instead
    /// of only showing a handful of hand-picked stills.
    static func morphTimeline(_ path: String) {
        let stages = (0...30).map { Float($0) / 30 }
        let cellW = 170, cellH = 300, width = cellW * stages.count, height = cellH
        guard let c = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return }
        c.setFillColor(NSColor(hex: "E8E8E8").cgColor); c.fill(CGRect(x: 0, y: 0, width: width, height: height))
        for (col, stage) in stages.enumerated() {
            if let g = Still.image(Style.builtins[0], heading: -2.3, scale: 2.0, evolution: stage) {
                c.draw(g, in: aspectFit(g, in: CGRect(x: col * cellW + 4, y: 4, width: cellW - 8, height: cellH - 8)))
            }
        }
        if let i = c.makeImage() { Still.png(i, path) }
    }

    /// Coverage sheet for the independent target across mirror directions and
    /// the live action layer. This is a developer-only visual regression aid.
    static func tigerCoverage(_ path: String) {
        let headings: [Float] = [-2.3, -0.8, .pi / 2]
        let actions: [(Act, Float)] = [(.idle, 0), (.purr, 0.7), (.fall, 1.4), (.roll, 0.7), (.drag, 0.3)]
        let cellW = 330, cellH = 270, width = cellW * headings.count, height = cellH * actions.count
        guard let c = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return }
        c.setFillColor(NSColor(hex: "E8E8E8").cgColor); c.fill(CGRect(x: 0, y: 0, width: width, height: height))
        for (row, action) in actions.enumerated() {
            for (col, heading) in headings.enumerated() {
                if let g = Still.image(Style.builtins[0], act: action.0, t: action.1, heading: heading, scale: 1.5, evolution: 1) {
                    c.draw(g, in: aspectFit(g, in: CGRect(x: col * cellW + 8, y: row * cellH + 8, width: cellW - 16, height: cellH - 16)))
                }
            }
        }
        if let i = c.makeImage() { Still.png(i, path) }
    }

    /// Contact sheet rendered through the actual Metal atlas path. Each row
    /// shows a complete tiger clip rather than the source sheet.
    static func tigerActions(_ path: String) {
        let clips: [(Act, Int, Float, Bool)] = [(.walk, 8, 1.6, false), (.run, 8, 2.6, false), (.drag, 6, 1.3, false), (.purr, 8, 2.0, true), (.fall, 12, 2.6, true)]
        let cellW = 300, cellH = 260, width = cellW * 12, height = cellH * clips.count
        guard let c = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return }
        c.setFillColor(NSColor(hex: "E8E8E8").cgColor); c.fill(CGRect(x: 0, y: 0, width: width, height: height))
        for (row, clip) in clips.enumerated() {
            for col in 0..<clip.1 {
                let t = clip.3 ? Float(col) * clip.2 / Float(clip.1) : Float(col) / Float(clip.1) / clip.2
                if let g = Still.image(Style.builtins[0], act: clip.0, t: t, heading: -2.3, scale: 1.5, evolution: 1) {
                    c.draw(g, in: aspectFit(g, in: CGRect(x: col * cellW + 8, y: row * cellH + 8, width: cellW - 16, height: cellH - 16)))
                }
            }
        }
        if let i = c.makeImage() { Still.png(i, path) }
    }

    static func morphCoverage(_ path: String) {
        let headings: [Float] = [-2.3, -0.8, .pi / 2], stages: [Float] = [0.3, 0.6, 0.9]
        let cellW = 300, cellH = 250, width = cellW * headings.count, height = cellH * stages.count
        guard let c = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return }
        c.setFillColor(NSColor(hex: "E8E8E8").cgColor); c.fill(CGRect(x: 0, y: 0, width: width, height: height))
        for (row, stage) in stages.enumerated() {
            for (col, heading) in headings.enumerated() {
                if let g = Still.image(Style.builtins[0], act: .idle, heading: heading, scale: 1.6, evolution: stage) {
                    c.draw(g, in: aspectFit(g, in: CGRect(x: col * cellW + 8, y: row * cellH + 8, width: cellW - 16, height: cellH - 16)))
                }
            }
        }
        if let i = c.makeImage() { Still.png(i, path) }
    }

    static func morphSingle(_ stage: Float, _ heading: Float, _ path: String) {
        if let image = Still.image(Style.builtins[0], act: .idle, heading: heading, scale: 3, evolution: stage) {
            Still.png(image, path)
        }
    }

    /// Developer-only GPU timing probe for the same single Metal pass with
    /// and without the tiger target active.
    static func gpuProbe(_ path: String) {
        let style = Style.builtins[0]
        let cases: [(String, Float)] = [("default", 0.72 * 2), ("locate-max", 0.72 * 1.95 * 2), ("studio-max", 1.5 * 2)]
        var lines = ["GPU timing uses 120 completed Metal command buffers per case."]
        for (name, scale) in cases {
            for (formName, form) in [("e0", Float(0)), ("e1", Float(1))] {
                let rig = buildRig(Pose(), style: style, heading: -2.3, eyes: .open, spinner: -1, time: 0, evolution: form)
                let samples = Renderer.shared.gpuTimes(rig, scale: scale, frames: 120)
                let mean = samples.isEmpty ? 0 : samples.reduce(0, +) / Double(samples.count)
                lines.append(String(format: "%@ %@ scale=%.3f count=%d mean_ms=%.4f min_ms=%.4f max_ms=%.4f", name, formName, scale, samples.count, mean, samples.min() ?? 0, samples.max() ?? 0))
            }
        }
        try? lines.joined(separator: "\n").appending("\n").write(to: URL(fileURLWithPath: path), atomically: true, encoding: .utf8)
        print(lines.joined(separator: "\n"))
    }

    /// Separate-process check for the missing tiger asset fallback. Run this
    /// with invalid orange/black hero, SDF and action paths so the normal cat
    /// remains animated instead of freezing in the morph pose.
    static func fallbackTest() -> Bool {
        var ok = true
        func check(_ name: String, _ value: Bool, _ note: String = "") { print(value ? "PASS" : "FAIL", name, note); ok = ok && value }
        check("tiger hero palettes are absent for fallback test", !Renderer.shared.tigerAssetAvailable && !Renderer.shared.tigerBlackAssetAvailable && !Renderer.shared.tigerSDFAssetAvailable)
        check("tiger action palettes are absent for fallback test", !Renderer.shared.tigerActionAssetAvailable && !Renderer.shared.tigerBlackActionAssetAvailable)
        let style = Style.builtins[0]
        let first = Still.image(style, act: .walk, t: 0.04, evolution: 1).flatMap { alphaMask($0) }
        let second = Still.image(style, act: .walk, t: 0.54, evolution: 1).flatMap { alphaMask($0) }
        check("missing tiger assets keep cat motion", first != nil && second != nil && first!.iou(with: second!) < 0.995)
        return ok
    }

    /// Checks the per-palette fallback without requiring the orange resources
    /// to be absent. The caller invalidates the black hero and action paths.
    static func paletteFallbackTest() -> Bool {
        var ok = true
        func check(_ name: String, _ value: Bool, _ note: String = "") { print(value ? "PASS" : "FAIL", name, note); ok = ok && value }
        check("black palette is unavailable for fallback test", !Renderer.shared.tigerAssetsAvailable(for: .black))
        check("orange palette remains available", Renderer.shared.tigerAssetsAvailable(for: .orange))
        let black0 = Still.image(Style.builtins[0], act: .walk, t: 0.04, evolution: 1).flatMap { alphaMask($0) }
        let black1 = Still.image(Style.builtins[0], act: .walk, t: 0.54, evolution: 1).flatMap { alphaMask($0) }
        let orange0 = Still.image(Style.builtins[1], act: .walk, t: 0.04, evolution: 1).flatMap { alphaMask($0) }
        let orange1 = Still.image(Style.builtins[1], act: .walk, t: 0.54, evolution: 1).flatMap { alphaMask($0) }
        check("black skin keeps procedural motion when its tiger assets are absent", black0 != nil && black1 != nil && black0!.iou(with: black1!) < 0.995)
        check("orange skin keeps its tiger motion when black assets are absent", orange0 != nil && orange1 != nil && orange0!.iou(with: orange1!) < 0.995)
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
