import Foundation

/// What Leafy is doing. Every surface speaks in moods, never raw poses.
/// Ported exactly from Rivertide `packages/leafy/src/animations.ts`.
public enum LeafyMood: String, CaseIterable, Codable, Hashable, Sendable {
    case idle, greeting, listening, thinking, working, searching, speaking, writing, success, error
    case confirm, clap, notify, caring, celebrate, sleeping, yawning, dragging, dropped
}

public struct AnimationStep: Hashable, Sendable {
    public let pose: String
    public let ms: Int
    /// Body lift in grid pixels for this step (negative = up).
    public let offsetY: Int

    public init(_ pose: String, _ ms: Int, _ offsetY: Int = 0) {
        self.pose = pose
        self.ms = ms
        self.offsetY = offsetY
    }
}

public struct LeafyAnimation: Hashable, Sendable {
    public let steps: [AnimationStep]
    public let loop: Bool
    /// Mood to fall back to when a one-shot animation finishes.
    public let then: LeafyMood?
    /// Gentle 1px breathing bob layered on top of the steps.
    public let breathe: Bool
    /// Periodic blinks layered on top of the steps.
    public let blink: Bool

    public init(_ steps: [AnimationStep], loop: Bool, then: LeafyMood? = nil, breathe: Bool = false, blink: Bool = false) {
        self.steps = steps
        self.loop = loop
        self.then = then
        self.breathe = breathe
        self.blink = blink
    }

    public var duration: Int { steps.reduce(0) { $0 + $1.ms } }
}

/// Which pose, lift and blink state Leafy shows at a moment of a mood.
public struct LeafyFrameState: Hashable, Sendable {
    public let pose: String
    public let offsetY: Int
    public let blink: Bool
    /// True once a one-shot animation has played its final step.
    public let done: Bool

    public init(pose: String, offsetY: Int, blink: Bool, done: Bool) {
        self.pose = pose
        self.offsetY = offsetY
        self.blink = blink
        self.done = done
    }
}

public enum LeafyAnimations {
    public static let breathPeriodMs = 2400
    public static let breathLiftMs = 1100
    public static let blinkPeriodMs = 3900
    public static let blinkMs = 130

    private typealias S = AnimationStep

    public static let table: [LeafyMood: LeafyAnimation] = [
        .idle: LeafyAnimation([S("neutral", 4200), S("smile", 2400), S("neutral", 3600), S("happy", 1400)], loop: true, breathe: true, blink: true),
        .greeting: LeafyAnimation([S("wave-hi", 650), S("happy", 250), S("wave-hi", 650), S("hello-speech", 1500)], loop: false, then: .idle, blink: true),
        .listening: LeafyAnimation([S("smile", 520, -1), S("smile", 520, 0), S("neutral", 520, -1), S("neutral", 520, 0)], loop: true),
        .thinking: LeafyAnimation([S("think-dots", 850), S("think-hmm", 850), S("think-question", 850), S("think-dots", 850), S("think-idea", 650)], loop: true, blink: true),
        .working: LeafyAnimation([S("typing", 420), S("typing-happy", 420)], loop: true),
        .searching: LeafyAnimation([S("reading", 900), S("reading-wow", 700)], loop: true),
        .speaking: LeafyAnimation([S("happy", 210), S("laugh", 210), S("smile", 210), S("laugh", 210)], loop: true),
        .writing: LeafyAnimation([S("writing-notes", 1300), S("smile", 700)], loop: false, then: .idle),
        .success: LeafyAnimation([S("task-done", 900), S("thumbs-up", 1000)], loop: false, then: .idle),
        .error: LeafyAnimation([S("error", 1400), S("confused", 1100)], loop: false, then: .idle),
        .confirm: LeafyAnimation([S("think-question", 1200), S("think-answer", 1200)], loop: true, blink: true),
        .clap: LeafyAnimation([S("clap", 220, -1), S("neutral", 140), S("clap", 220, -1), S("excited", 900)], loop: false, then: .listening),
        .notify: LeafyAnimation([S("notification", 700, -1), S("notification", 700, 0), S("hello-speech", 1400)], loop: false, then: .idle),
        .caring: LeafyAnimation([S("holding-heart", 1800)], loop: false, then: .idle, breathe: true),
        .celebrate: LeafyAnimation([S("confetti", 800), S("party-hat", 900), S("star-struck", 700)], loop: false, then: .idle),
        .sleeping: LeafyAnimation([S("sleepy", 2200), S("snore-bubble", 2200)], loop: true, breathe: true),
        .yawning: LeafyAnimation([S("yawn", 1300), S("stretch", 1300)], loop: false, then: .idle),
        .dragging: LeafyAnimation([S("surprised", 400, -1), S("surprised", 400, 0)], loop: true),
        .dropped: LeafyAnimation([S("dizzy", 700), S("relieved", 900)], loop: false, then: .idle),
    ]

    public static func animation(_ mood: LeafyMood) -> LeafyAnimation {
        table[mood]!
    }

    public static func duration(_ mood: LeafyMood) -> Int {
        animation(mood).duration
    }

    /// Pure frame lookup: which pose, lift and blink state Leafy shows `elapsedMs` after a mood started.
    /// With `reducedMotion`, Leafy holds each pose without bobbing or blinking.
    public static func frameAt(_ mood: LeafyMood, elapsedMs: Int, reducedMotion: Bool = false) -> LeafyFrameState {
        let animation = animation(mood)
        let total = animation.duration
        let elapsed = max(0, elapsedMs)
        let done = !animation.loop && elapsed >= total
        let t = animation.loop ? elapsed % total : min(elapsed, total - 1)

        var cursor = 0
        var current = animation.steps[animation.steps.count - 1]
        for step in animation.steps {
            if t < cursor + step.ms {
                current = step
                break
            }
            cursor += step.ms
        }

        if reducedMotion {
            return LeafyFrameState(pose: current.pose, offsetY: 0, blink: false, done: done)
        }
        let breathLift = animation.breathe && elapsed % breathPeriodMs < breathLiftMs ? -1 : 0
        let blink = animation.blink && elapsed % blinkPeriodMs > blinkPeriodMs - blinkMs
        return LeafyFrameState(pose: current.pose, offsetY: current.offsetY + breathLift, blink: blink, done: done)
    }

    /// The mood a one-shot animation settles into, or the mood itself when it loops.
    public static func settledMood(_ mood: LeafyMood) -> LeafyMood {
        let animation = animation(mood)
        return animation.loop ? mood : animation.then ?? .idle
    }
}

/// Pixel transforms on a pose grid (blink, 1-px body shift), ported from `render.ts`.
public enum LeafyFrames {
    static let body = UInt8(ascii: "G")
    static let eyeDark = UInt8(ascii: "E")
    static let eyeShine = UInt8(ascii: "W")
    /// Face rows on the 24×28 grid where Leafy's eyes live (shared by every front-facing pose).
    static let eyeRowStart = 17
    static let eyeRowEnd = 23

    /// Eyes closed: the top row of each eye becomes body colour, the bottom row a dark lid line.
    /// Poses without the standard two-row eyes come back unchanged.
    public static func blink(_ rows: [[UInt8]]) -> [[UInt8]] {
        var result = rows
        var changed = false
        var y = eyeRowStart
        while y < min(eyeRowEnd, result.count - 1) {
            for x in 0..<result[y].count {
                let top = result[y][x]
                let isEyeTop = (top == eyeDark || top == eyeShine) && result[y + 1][x] == eyeDark
                guard isEyeTop else { continue }
                result[y][x] = body
                result[y + 1][x] = eyeDark
                changed = true
            }
            y += 1
        }
        return changed ? result : rows
    }

    /// Shifts every row except the ground shadow by `offsetY` grid pixels, padding with transparency.
    public static func shiftBody(_ rows: [[UInt8]], offsetY: Int) -> [[UInt8]] {
        guard offsetY != 0, let shadow = rows.last else { return rows }
        let width = rows.first?.count ?? 0
        let empty = Array(repeating: PosePack.transparent, count: width)
        let body = Array(rows.dropLast())
        let shifted = body.indices.map { y -> [UInt8] in
            let source = y - offsetY
            return body.indices.contains(source) ? body[source] : empty
        }
        return shifted + [shadow]
    }

    public static func frame(_ pose: LeafyPose, blink: Bool = false, offsetY: Int = 0) -> [[UInt8]] {
        shiftBody(blink ? self.blink(pose.rows) : pose.rows, offsetY: offsetY)
    }
}
