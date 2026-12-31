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
    /// Only cat skins opt into the tiger evolution. The overlay updates this
    /// when the selected style changes, while tests can keep the default.
    var evolutionEnabled = true
    private(set) var shrink: CGFloat = 1
    private(set) var locateScale: CGFloat = 1
    private(set) var pawOffset: CGPoint = .zero
    private(set) var idle: Double = 0
    private(set) var gap: CGFloat = 0
    private(set) var cue: Act?            // set for the one frame where a move with a sound begins
    /// The visual morph is a spatial mapping of the existing locate scale.
    /// It has no independent trigger or recovery policy. The locate detector
    /// owns the configurable post-shake hold window.
    private(set) var evolutionProgress: CGFloat = 0
    /// The tiger target keeps the direction captured when the locate morph
    /// starts. A moving pointer may turn the cat while the morph is active,
    /// but the target artwork must not mirror halfway through one transition.
    private(set) var evolutionHeading: Float?
    /// Continuous mirror blend used by the tiger renderer. It keeps the last
    /// facing side while the pointer is vertical, then eases across the side-on
    /// boundary so a direction change does not flip on one display frame.
    private(set) var tigerMirrorBlend: Float = 0
    private var tigerMirrorTarget: Float = 0
    private var last: CGPoint?
    private var trail: CGPoint?           // dragged behind the pointer like a leash, so the cat faces where it is going
    private var velocity = 0.0
    private var locateSpeed = 0.0         // smoothed pointer speed, independent of direction
    private var locateActivity = 0.0      // direction-independent shake activity, 0...1
    private var locateActive = false
    private var locateQuiet = 0.0         // hysteresis keeps the effect alive across a missed frame
    private var locateCandidate = 0.0     // continuous fast-motion time before magnification starts
    private(set) var locateHoldActivity = 0.68 // frozen activity level during the post-shake hold
    var locateDelay = 0.6                // seconds, supplied by Model
    var locateHoldDuration = 2.0         // seconds to keep a completed locate burst enlarged
    private(set) var locateHoldRemaining = 0.0
    private var wanted: Float = -2.3
    private var downAt: CGPoint?, dragging = false, scrollIdle: Double = 9
    private var reversals: [(at: Double, speed: Double)] = [], dirX: CGFloat = 0, runX: CGFloat = 0, runStart: Double = 0
    private var dirY: CGFloat = 0, runY: CGFloat = 0, runStartY: Double = 0
    private var tigerDragLatched = false
    private var tigerLoco: Act = .walk
    private var clock: Double = 0, cooldown: Double = 0, nextStretch = 14.0
    private var evolutionHandoffDone = false

    func step(_ dt: Double, _ m: MouseSample) {
        clock += dt; cooldown -= dt; cue = nil
        let from = last ?? m.p; last = m.p
        let dx = m.p.x - from.x, dy = m.p.y - from.y, moved = hypot(dx, dy)
        let wasIdle = idle
        if moved > 0.5 || m.leftClicks + m.rightClicks + m.otherClicks > 0 || m.scroll != 0 { idle = 0 } else { idle += dt }
        if idle < wasIdle { nextStretch = .random(in: 12...17) }
        shrink += ((m.small ? 0.62 : 1) - shrink) * CGFloat(1 - exp(-12 * dt))
        let k = size * shrink, act = anim.act
        let clicked = m.leftClicks > 0 || m.rightClicks > 0 || m.otherClicks > 0
        // Resolve the drag flag before the locate detector. This lets the
        // second frame of a tiger drag preserve the tiger action while the
        // first button-down frame still cancels locating immediately.
        if m.leftClicks > 0 { downAt = m.p }
        if !m.left { downAt = nil; dragging = false }
        else if let d = downAt, hypot(m.p.x - d.x, m.p.y - d.y) > 6 { dragging = true }
        if !m.left || m.right || m.other { tigerDragLatched = false }
        else if evolutionEnabled && dragging && evolutionProgress >= 0.75 { tigerDragLatched = true }
        let locateAllowed = !m.left && !m.right && !m.other && !m.small && !clicked
        let configuredHold = max(1.0, min(10.0, locateHoldDuration))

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
            runX = 0; dirX = 0; runStart = clock
            runY = 0; dirY = 0; runStartY = clock; reversals.removeAll()
            locateSpeed = 0; locateActivity = 0; locateActive = false; locateQuiet = 0; locateCandidate = 0; locateHoldRemaining = 0; locateHoldActivity = 0.68
        }
        if !locateAllowed || warp {
            runX = 0; dirX = 0; runStart = clock
            runY = 0; dirY = 0; runStartY = clock; reversals.removeAll()
        } else {
            // Count reversals on both axes. The x-only detector sees only two
            // turns per circle, which can miss the existing five-reversal
            // threshold. Independent axis crossings keep straight shakes
            // unchanged and make circular shakes enter the same state machine.
            func accumulate(_ delta: CGFloat, _ direction: inout CGFloat, _ distance: inout CGFloat, _ started: inout Double) {
                guard delta != 0 else { return }
                if delta * direction < 0 {
                    let runTime = clock - started
                    if abs(distance) > 14, runTime < 0.6 {
                        reversals.append((clock, Double(abs(distance)) / max(0.01, runTime)))
                    }
                    distance = 0; started = clock
                }
                if distance == 0 { started = clock - dt }
                distance += delta; direction = delta
            }
            accumulate(dx, &dirX, &runX, &runStart)
            accumulate(dy, &dirY, &runY, &runStartY)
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
                // Keep the enlarged target stable through the short quiet
                // hysteresis. The post-shake hold begins after that window.
                if continuing {
                    locateQuiet = 0; locateHoldRemaining = 0
                } else {
                    locateHoldActivity = 1.0
                    locateQuiet += dt
                }
                if locateQuiet > 0.22 {
                    locateActive = false; locateCandidate = 0; locateHoldRemaining = configuredHold
                    // The active locate state has already established the
                    // enlarged target. Hold that complete target while the
                    // user is no longer moving quickly.
                    locateHoldActivity = 1.0
                }
            } else if entering {
                if locateHoldRemaining > 0 { locateHoldRemaining = configuredHold }
                locateCandidate += dt; locateQuiet = 0
                if locateCandidate >= delay { locateActive = true; locateCandidate = 0; locateHoldRemaining = 0; locateHoldActivity = 0.68 }
            } else {
                locateQuiet += dt
                if locateHoldRemaining > 0 {
                    locateHoldRemaining = max(0, locateHoldRemaining - dt)
                    if locateHoldRemaining == 0 { locateHoldActivity = 0.68 }
                }
                if locateQuiet > 0.08 { locateCandidate = 0 }
            }
        }
        let speedGate = max(0.0, min(1.0, (locateSpeed - 180) / 900))
        let targetActivity = locateActive ? (locateQuiet > 0 ? locateHoldActivity : max(0.68, speedGate)) : (locateHoldRemaining > 0 ? locateHoldActivity : 0)
        let activityTau = targetActivity > locateActivity ? 0.07 : 0.22
        locateActivity += (targetActivity - locateActivity) * (1 - exp(-dt / activityTau))
        let locateTarget = 1 + CGFloat(locateActivity) * 0.95
        locateScale += (locateTarget - locateScale) * CGFloat(1 - exp(-16 * dt))

        // The locate detector remains the sole source of truth. The 0.68
        // floor is the detector's active minimum, so the first visible locate
        // enlargement also reaches the complete tiger target. The rig applies
        // one spatial smoothstep, while this value follows locateScale
        // directly so no second time constant can make the form lag or blink.
        if !evolutionEnabled {
            // A skin or resource fallback must not leave a stale tiger state
            // waiting to reappear when the user switches back to a cat.
            evolutionProgress = 0
            evolutionHeading = nil
            evolutionHandoffDone = false
        }
        let morphTarget = evolutionEnabled ? (tigerDragLatched ? 1 : max(0, min(1, (locateScale - 1) / (0.95 * 0.68)))) : 0
        // Keep the existing locate state and window scale unchanged. The
        // visual target is rate-limited so a very fast pointer sample cannot
        // skip the silhouette stages in a single display interval. This is a
        // fixed implementation rate, with no second trigger, hold policy or
        // user-facing parameter. It is deliberately shared by rise and fall
        // so the tiger returns to the cat with the same smoothness. The rate
        // is intentionally below the display-rate jump threshold, giving the
        // black silhouette a visible sequence of intermediate shapes while
        // leaving locate's trigger and window scale unchanged.
        // Ease the last spatial interval so the real tiger frame has time to
        // replace the stable contour over several display samples. This is a
        // fixed progress curve. The locate detector still owns the hold timer,
        // so this remains a single trigger and a single recovery policy.
        let morphRate = (morphTarget > 0.86 || evolutionProgress > 0.86) ? 0.9 : 1.8
        let morphStep = CGFloat(dt) * morphRate
        evolutionProgress += max(-morphStep, min(morphStep, morphTarget - evolutionProgress))
        var shake: Act?
        if reversals.count >= 5, cooldown <= 0, !m.left {
            let v = reversals.map(\.speed).reduce(0, +) / Double(reversals.count)
            // The combined x/y detector gives a circle four crossings per
            // revolution. A 3 rev/s, 60 pt circle is already the fast class,
            // while a 1 rev/s, 120 pt circle stays in the purr class.
            shake = v > 600 ? .fall : .purr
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
        // Keep the visual heading continuous at both ends of the morph. The
        // target can change direction while the tiger is fully visible, so the
        // old lock is handed back to the live heading over a short blend
        // instead of being dropped on one frame. During the tiny final cat
        // interval, follow the cat's purr/fall spin for a smooth recovery.
        let spinningAct = act == .fall || act == .purr
        let catVisualHeading = wrapAngle(anim.heading + (spinningAct ? anim.spin : 0))
        if evolutionEnabled && evolutionProgress > 0.02 && evolutionProgress < 0.999 {
            if evolutionHeading == nil { evolutionHeading = catVisualHeading }
            evolutionHandoffDone = false
        } else if evolutionEnabled && evolutionProgress >= 0.999 {
            if !evolutionHandoffDone {
                if evolutionHeading == nil { evolutionHeading = anim.heading }
                if let h = evolutionHeading {
                    let delta = wrapAngle(anim.heading - h)
                    let blend = Float(1 - exp(-dt / 0.18))
                    evolutionHeading = wrapAngle(h + delta * blend)
                    if abs(wrapAngle(anim.heading - evolutionHeading!)) < 0.035 && !spinningAct {
                        evolutionHeading = nil
                        evolutionHandoffDone = true
                    }
                }
            }
        } else if evolutionEnabled {
            // Keep the heading override through the last transparent tiger
            // samples and blend it toward the cat's live purr/fall heading.
            // CatView also honors this override when progress reaches zero,
            // so the procedural spin can finish without a one-frame snap.
            if evolutionProgress > 0.02 && evolutionHeading == nil {
                // The completed tiger used the plain heading. Seed the
                // recovery lock from that same heading before blending in a
                // purr or fall spin, otherwise the first recovery frame can
                // jump directly to the middle of the spin.
                evolutionHeading = anim.heading
                evolutionHandoffDone = false
            }
            if let h = evolutionHeading {
                let delta = wrapAngle(catVisualHeading - h)
                let blend = Float(1 - exp(-dt / 0.12))
                evolutionHeading = wrapAngle(h + delta * blend)
                if abs(wrapAngle(catVisualHeading - evolutionHeading!)) < 0.035 {
                    evolutionHeading = nil
                    evolutionHandoffDone = false
                }
            } else {
                evolutionHandoffDone = false
            }
        } else {
            evolutionHeading = nil
            evolutionHandoffDone = false
        }
        let anchorHeading = evolutionHeading ?? anim.heading
        let q = paw(anchorHeading); pawOffset = q
        let headingCos = cos(anchorHeading)
        if headingCos > 0.35 { tigerMirrorTarget = 1 }
        else if headingCos < -0.35 { tigerMirrorTarget = 0 }
        tigerMirrorBlend += (tigerMirrorTarget - tigerMirrorBlend) * Float(1 - exp(-dt / 0.08))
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

        // The ordinary cat act remains driven by body speed. The tiger gets a
        // separate visible locomotion band because the locate effect itself
        // filters out very slow pointer motion. This keeps walk available in
        // the lower locate band and prevents entering run from pinning it.
        if anim.act == .walk || anim.act == .run {
            if tigerLoco == .run {
                if locateSpeed < 360 { tigerLoco = .walk }
            } else if locateSpeed > 420 {
                tigerLoco = .run
            }
            anim.tigerAct = tigerLoco
        } else {
            anim.tigerAct = anim.act
        }
        anim.gait = anim.act == .run ? Float(min(3.4, max(2, unit / 120))) : Float(min(2.6, max(1.1, unit / 55)))
        if m.scroll != 0 { anim.rollSpeed = max(4, min(16, Float(abs(m.scroll)) * 1.1 + 4)) * (m.scroll > 0 ? -1 : 1) }
        anim.step(Float(dt))
    }
    /// Clears transient locate/evolution state when the overlay is restarted.
    /// This keeps the "普通鼠标" switch reversible even if it was clicked in
    /// the middle of a locate burst or tiger handoff.
    func resetForRestart() {
        shrink = 1; locateScale = 1; pawOffset = .zero; idle = 0; gap = 0; cue = nil
        evolutionProgress = 0; evolutionHeading = nil; tigerMirrorBlend = 0; tigerMirrorTarget = 0
        locateSpeed = 0; locateActivity = 0; locateActive = false; locateQuiet = 0; locateCandidate = 0; locateHoldRemaining = 0; locateHoldActivity = 0.68
        tigerDragLatched = false; tigerLoco = .walk; evolutionHandoffDone = false
        last = nil; trail = nil; velocity = 0; reversals.removeAll(); dirX = 0; runX = 0; dirY = 0; runY = 0
        downAt = nil; dragging = false; scrollIdle = 9; cooldown = 0
        anim.play(.idle, restart: true)
    }

    func jump(to p: CGPoint) { pos = p; last = p }
}
