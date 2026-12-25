import AppKit

/// One frame of mouse state. The live app reads it from the system; the self-test feeds a script.
struct MouseSample {
    var p = CGPoint.zero
    var left = false, right = false, other = false        // currently held
    var leftClicks = 0, rightClicks = 0, otherClicks = 0  // new presses since last frame
    var motionDistance: CGFloat = 0                       // path length from mouse-move events in this frame
    var motionEvents = 0                                  // zero means the frame used pointer polling only
    var scroll: CGFloat = 0
    var volume: Float? = nil                              // set when the volume just changed
    var busy = false, small = false
}

/// Decides what the cat does and where it stands. Position is the cat's feet, in screen points.
final class Follower {
    let anim = Animator()
    var pos = CGPoint(x: 400, y: 400)
    var size: CGFloat = 1                 // points per rig unit
    var allowSleep = true
    private(set) var shrink: CGFloat = 1
    private(set) var locateScale: CGFloat = 1
    private(set) var pawOffset: CGPoint = .zero
    private(set) var idle: Double = 0
    private(set) var gap: CGFloat = 0
    private(set) var cue: Act?            // set for the one frame where a move with a sound begins
    private var last: CGPoint?
    private var trail: CGPoint?           // dragged behind the pointer like a leash, so the cat faces where it is going
    private var velocity = 0.0
    private var locateSpeed = 0.0         // smoothed pointer speed, independent of direction
    private var locateActivity = 0.0      // direction-independent shake activity, 0...1
    private var locateActive = false
    private var locateQuiet = 0.0         // hysteresis keeps the effect alive across a missed frame
    private var locateCandidate = 0.0     // continuous fast-motion time before magnification starts
    var locateDelay = 0.6                // seconds, supplied by Model
    private var wanted: Float = -2.3
    private var downAt: CGPoint?, dragging = false, scrollIdle: Double = 9
    private var reversals: [(at: Double, speed: Double)] = [], dirX: CGFloat = 0, runX: CGFloat = 0, runStart: Double = 0
    private var clock: Double = 0, cooldown: Double = 0, nextStretch = 14.0

    func step(_ dt: Double, _ m: MouseSample) {
        clock += dt; cooldown -= dt; cue = nil
        let from = last ?? m.p; last = m.p
        let dx = m.p.x - from.x, dy = m.p.y - from.y, moved = hypot(dx, dy)
        let wasIdle = idle
        if moved > 0.5 || m.leftClicks + m.rightClicks + m.otherClicks > 0 || m.scroll != 0 { idle = 0 } else { idle += dt }
        if idle < wasIdle { nextStretch = .random(in: 12...17) }
        shrink += ((m.small ? 0.62 : 1) - shrink) * CGFloat(1 - exp(-12 * dt))
        let k = size * shrink, act = anim.act
        let locateAllowed = !m.left && !m.right && !m.other && !m.small

        // Shake: several quick left-right reversals. Speed tells petting from shaking.
        let pointerSpeed = moved / CGFloat(max(0.001, dt))
        // Keep the old warp rule for purr/fall. Locate treats a large sample as
        // a jump only for the legacy shake reactions. The locate effect uses the
        // mouse-move path below, so a fast circle is not mistaken for a stationary
        // pointer just because its endpoints are close together.
        let warp = moved > 300 || pointerSpeed > 6000
        if !locateAllowed {
            // A held button or an open menu has priority over locating the pointer.
            // Clear the detector as well, so releasing the button/menu cannot replay
            // a shake assembled from those unrelated frames.
            runX = 0; dirX = 0; runStart = clock; reversals.removeAll()
            locateSpeed = 0; locateActivity = 0; locateActive = false; locateQuiet = 0; locateCandidate = 0
        }
        if !locateAllowed || warp {
            runX = 0; dirX = 0; runStart = clock; reversals.removeAll()
        } else if dx != 0 {
            if dx * dirX < 0 {
                let runTime = clock - runStart
                if abs(runX) > 14, runTime < 0.6 {
                    let speed = Double(abs(runX)) / max(0.01, runTime)
                    reversals.append((clock, speed))
                }
                runX = 0; runStart = clock
            }
            if runX == 0 { runStart = clock - dt }
            runX += dx; dirX = dx
        }
        reversals.removeAll { clock - $0.at > 1.3 }

        // Locate magnification follows the observable macOS rule: fast motion in
        // any direction enlarges the pointer. Overlay supplies the path length
        // from mouse-move events, which keeps circles and rapid reversals visible
        // even when their net displacement in one display frame is small. The
        // polling fallback remains useful when an event monitor has no sample.
        let eventPath = m.motionEvents > 0 ? max(m.motionDistance, moved) : moved
        let eventSpeed = eventPath / CGFloat(max(0.001, dt))
        // A very large polling jump after a pause is usually a stale sample. An
        // event-backed sample is trusted, and an already active burst may bridge
        // one large frame without collapsing the effect.
        let continuousMotion = m.motionEvents > 0 || moved <= 300 || (locateActive && locateQuiet < 0.20)
        let delay = max(0.1, min(1.0, locateDelay))
        if locateAllowed {
            if continuousMotion {
                locateSpeed += (Double(eventSpeed) - locateSpeed) * (1 - exp(-dt / 0.08))
            } else {
                locateSpeed *= exp(-dt / 0.12)
            }
            let entering = continuousMotion && (locateSpeed > 300 || eventSpeed > 600)
            let continuing = continuousMotion && (locateSpeed > 180 || eventSpeed > 280)
            if locateActive {
                if continuing { locateQuiet = 0 } else { locateQuiet += dt }
                if locateQuiet > 0.22 { locateActive = false; locateCandidate = 0 }
            } else if entering {
                locateCandidate += dt; locateQuiet = 0
                if locateCandidate >= delay { locateActive = true; locateCandidate = 0 }
            } else {
                locateQuiet += dt
                if locateQuiet > 0.08 { locateCandidate = 0 }
            }
        }
        let speedGate = max(0.0, min(1.0, (locateSpeed - 180) / 900))
        let targetActivity = locateActive ? max(0.68, speedGate) : 0
        let activityTau = targetActivity > locateActivity ? 0.07 : 0.22
        locateActivity += (targetActivity - locateActivity) * (1 - exp(-dt / activityTau))
        let locateTarget = 1 + CGFloat(locateActivity) * 0.95
        locateScale += (locateTarget - locateScale) * CGFloat(1 - exp(-16 * dt))
        var shake: Act?
        if reversals.count >= 5, cooldown <= 0, !m.left {
            let v = reversals.map(\.speed).reduce(0, +) / Double(reversals.count)
            shake = v > 1100 ? .fall : .purr
            reversals.removeAll(); cooldown = 3
        }

        // Where to look and stand: paws just behind the pointer.
        let reach: Float = 33
        func paw(_ h: Float) -> CGPoint { let g = projectGround(cos(h) * reach, sin(h) * reach); return CGPoint(x: CGFloat(g.x) * k, y: CGFloat(g.y) * k - 1) }
        let to = CGPoint(x: m.p.x - pos.x, y: m.p.y - pos.y), dist = hypot(to.x, to.y)
        let tail = trail ?? m.p, pull = CGPoint(x: m.p.x - tail.x, y: m.p.y - tail.y), leash = hypot(pull.x, pull.y), reachLeash = 12 * k
        trail = tail
        if leash > reachLeash {
            trail = CGPoint(x: m.p.x - pull.x / leash * reachLeash, y: m.p.y - pull.y / leash * reachLeash)
            wanted = atan2(Float(pull.y) / 0.62, Float(pull.x))
        }
        else if idle > 0.35, !m.left, act != .fall, act != .purr {
            // Settle facing the viewer, so the body never hides what the pointer is on for long.
            wanted = cos(wanted) <= 0 ? -2.35 : -0.8
        }
        let locked = (act == .fall || act == .purr) && !anim.finished
        if !locked {
            var turn = wrapAngle(wanted - anim.heading)
            // Turn around through the front, so the face stays in view.
            if abs(turn) > 2.2, sin(wanted) < 0.4, sin(anim.heading + turn / 2) > 0.1 { turn -= turn > 0 ? 2 * .pi : -2 * .pi }
            let maxTurn = Float(dt) * 15, now = max(-maxTurn, min(maxTurn, turn * Float(1 - exp(-18 * dt))))
            anim.heading = wrapAngle(anim.heading + now)
            anim.turnRate += (now / Float(dt) - anim.turnRate) * Float(1 - exp(-20 * dt))
        } else { anim.turnRate = 0 }
        let q = paw(anim.heading); pawOffset = q
        let goal = CGPoint(x: m.p.x - q.x, y: m.p.y - q.y)
        let ex = goal.x - pos.x, ey = goal.y - pos.y, err = hypot(ex, ey)
        gap = dist
        var speed: CGFloat = 0
        if !locked || dist > 260 {
            let f = CGFloat(1 - exp(-(m.left ? 22.0 : 11.0) * dt))
            pos.x += ex * f; pos.y += ey * f
            speed = err * f / CGFloat(dt)
        }
        let unit = speed / k   // rig units per second
        let push = (Double(unit) - velocity) * (1 - exp(-9 * dt)); velocity += push
        anim.push = max(-1, min(1, Float(push / dt) / 2200))

        // Pick the move, most urgent first.
        anim.held = m.left || m.right || m.other
        if m.leftClicks > 0 { downAt = m.p }
        if !m.left { downAt = nil; dragging = false } else if let d = downAt, hypot(m.p.x - d.x, m.p.y - d.y) > 6 { dragging = true }
        scrollIdle = m.scroll != 0 ? 0 : scrollIdle + dt
        let moving = unit > 26 || err > 9 * k
        if let s = shake {
            if s == .fall { anim.heading = cos(anim.heading) <= 0 ? -2.75 : -0.4; wanted = anim.heading }
            anim.play(s, restart: true); cue = s
        }
        else if m.leftClicks > 0 { anim.play(.leftPaw, restart: true); cue = .leftPaw }
        else if m.rightClicks > 0 { anim.play(.rightPaw, restart: true); cue = .rightPaw }
        else if m.otherClicks > 0 { anim.play(.bothPaws, restart: true); cue = .bothPaws }
        else if dragging { anim.play(.drag) }
        else if let v = m.volume {
            anim.loudness = v
            let again = act == .meow
            anim.play(.meow, restart: true); cue = .meow
            if again { anim.step(0.13) }          // already talking: skip the pop-in
        }
        else if act.duration != nil, !anim.finished, !(moving && (act == .stretch || act == .wake) && dist > 70 * k) { }
        else if scrollIdle < 0.32, abs(m.scroll) > 0 || act == .roll { if act != .roll { cue = .roll }; anim.play(.roll) }
        else if moving {
            if act == .sleep, anim.t > 3, dist < 90 * k { anim.play(.wake) }
            else { anim.play(unit > (act == .run ? 190 : 260) ? .run : .walk) }
        }
        else if m.busy { anim.play(.loading) }
        else if act == .sleep, idle < 0.1 { anim.play(.wake) }
        else if idle > 40, allowSleep { anim.play(.sleep) }
        else if idle > 6 { if idle > nextStretch { nextStretch = idle + .random(in: 14...24); anim.play(.stretch, restart: true) } else { anim.play(.sit) } }
        else { anim.play(.idle) }

        anim.gait = anim.act == .run ? Float(min(3.4, max(2, unit / 120))) : Float(min(2.6, max(1.1, unit / 55)))
        if m.scroll != 0 { anim.rollSpeed = max(4, min(16, Float(abs(m.scroll)) * 1.1 + 4)) * (m.scroll > 0 ? -1 : 1) }
        anim.step(Float(dt))
    }
    func jump(to p: CGPoint) { pos = p; last = p }
}
