import Foundation
import LeafyCore
import Testing

@Suite("Leafy pose pack, renderer and mood sequencing")
struct CoreLeafyArtTests {
    let pack = PosePack.shared

    @Test func loadsAllHundredPosesOnTheGrid() {
        #expect(pack.width == 24)
        #expect(pack.height == 28)
        #expect(pack.poses.count == 100)
        #expect(Set(PoseCategories.allNames) == Set(pack.names))
    }

    @Test func everyPixelIsAPaletteKeyOrTransparent() {
        for pose in pack.poses.values {
            for row in pose.rows {
                for key in row { #expect(key == PosePack.transparent || pack.palette[key] != nil) }
            }
        }
    }

    @Test func paletteParsesAlphaHex() {
        #expect(RGBA8(hex: "#00000022") == RGBA8(r: 0, g: 0, b: 0, a: 0x22))
        #expect(RGBA8(hex: "#8fd27a") == RGBA8(r: 0x8f, g: 0xd2, b: 0x7a))
        #expect(RGBA8(hex: "nope") == nil)
    }

    @Test func blinkClosesFrontFacingEyes() {
        let neutral = pack.poseOrNeutral("neutral").rows
        let blinked = LeafyFrames.blink(neutral)
        #expect(blinked != neutral)
        #expect(!blinked.flatMap { $0 }.contains(UInt8(ascii: "W")))
    }

    @Test func blinkLeavesEyelessPosesAlone() {
        let back = pack.poseOrNeutral("back-view").rows
        #expect(LeafyFrames.blink(back) == back)
    }

    @Test func shiftLiftsBodyButKeepsShadow() {
        let rows = pack.poseOrNeutral("neutral").rows
        let lifted = LeafyFrames.shiftBody(rows, offsetY: -1)
        #expect(lifted.count == rows.count)
        #expect(lifted.last == rows.last)
        #expect(lifted[rows.count - 3] == rows[rows.count - 2])
        #expect(LeafyFrames.shiftBody(rows, offsetY: 0) == rows)
    }

    @Test func rendererMakesCrispScaledImages() throws {
        let image = try #require(LeafyRenderer.image(pose: "happy", scale: 4))
        #expect(image.width == 96)
        #expect(image.height == 112)
        #expect(image.shouldInterpolate == false)
    }

    @Test func thinkingWalksPosesInOrder() {
        #expect(LeafyAnimations.frameAt(.thinking, elapsedMs: 0).pose == "think-dots")
        #expect(LeafyAnimations.frameAt(.thinking, elapsedMs: 900).pose == "think-hmm")
        #expect(LeafyAnimations.frameAt(.thinking, elapsedMs: 1800).pose == "think-question")
    }

    @Test func loopsLoopAndOneShotsFinish() {
        let working = LeafyAnimations.duration(.working)
        #expect(LeafyAnimations.frameAt(.working, elapsedMs: working + 10).pose == "typing")
        #expect(LeafyAnimations.frameAt(.working, elapsedMs: working * 3).done == false)
        let success = LeafyAnimations.duration(.success)
        #expect(LeafyAnimations.frameAt(.success, elapsedMs: success + 1).done)
        #expect(LeafyAnimations.frameAt(.success, elapsedMs: success + 1).pose == "thumbs-up")
    }

    @Test func holdsStillUnderReducedMotion() {
        for t in stride(from: 0, to: 10_000, by: 97) {
            let frame = LeafyAnimations.frameAt(.idle, elapsedMs: t, reducedMotion: true)
            #expect(frame.offsetY == 0)
            #expect(frame.blink == false)
        }
    }

    @Test func blinksAndBreathesWhileIdle() {
        let frames = (0..<400).map { LeafyAnimations.frameAt(.idle, elapsedMs: $0 * 25) }
        #expect(frames.contains { $0.blink })
        #expect(frames.contains { $0.offsetY == -1 })
    }

    @Test func everyAnimationUsesRealPoses() {
        for mood in LeafyMood.allCases {
            for step in LeafyAnimations.animation(mood).steps { #expect(pack.pose(step.pose) != nil, "\(mood) uses \(step.pose)") }
        }
    }

    @Test func settledMoodFollowsTheTable() {
        #expect(LeafyAnimations.settledMood(.clap) == .listening)
        #expect(LeafyAnimations.settledMood(.success) == .idle)
        #expect(LeafyAnimations.settledMood(.thinking) == .thinking)
        #expect(LeafyAnimations.settledMood(.greeting) == .idle)
    }

    @Test(arguments: LeafyMood.allCases)
    func sequencingIsMonotonicWithinOneCycle(mood: LeafyMood) {
        let animation = LeafyAnimations.animation(mood)
        var cursor = 0
        for step in animation.steps {
            let frame = LeafyAnimations.frameAt(mood, elapsedMs: cursor, reducedMotion: true)
            #expect(frame.pose == step.pose)
            cursor += step.ms
        }
    }

    @Test func cuesFollowRealEvents() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let base = 1_790_000_000
        let noon = Date(timeIntervalSince1970: TimeInterval(base - base % 86_400 + 12 * 3600))
        let midnight = noon.addingTimeInterval(-12 * 3600 + 3600)
        #expect(LeafyCue.pick(.init(now: midnight), calendar: calendar).mood == .sleeping)
        #expect(LeafyCue.pick(.init(now: noon, recentSeverity: 8), calendar: calendar).mood == .caring)
        #expect(LeafyCue.pick(.init(now: noon, dueDoses: 2), calendar: calendar).mood == .notify)
        #expect(LeafyCue.pick(.init(now: noon, takenToday: 2, scheduledToday: 2), calendar: calendar).mood == .success)
        #expect(LeafyCue.pick(.init(now: noon), calendar: calendar).mood == .idle)
    }
}
