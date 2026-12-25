import Foundation

/// 8-bit RGBA colour from `#rrggbb` or `#rrggbbaa`.
public struct RGBA8: Hashable, Sendable {
    public var r: UInt8
    public var g: UInt8
    public var b: UInt8
    public var a: UInt8

    public init(r: UInt8, g: UInt8, b: UInt8, a: UInt8 = 255) {
        self.r = r
        self.g = g
        self.b = b
        self.a = a
    }

    public init?(hex: String) {
        var text = hex.trimmingCharacters(in: .whitespaces)
        if text.hasPrefix("#") { text.removeFirst() }
        guard text.count == 6 || text.count == 8, let value = UInt64(text, radix: 16) else { return nil }
        if text.count == 6 {
            self.init(r: UInt8((value >> 16) & 0xff), g: UInt8((value >> 8) & 0xff), b: UInt8(value & 0xff))
        } else {
            self.init(r: UInt8((value >> 24) & 0xff), g: UInt8((value >> 16) & 0xff), b: UInt8((value >> 8) & 0xff),
                      a: UInt8(value & 0xff))
        }
    }
}

/// One static pose: rows of single-character palette keys, `.` is transparent.
public struct LeafyPose: Hashable, Sendable {
    public let name: String
    public let category: String
    /// ASCII palette keys, row-major (`height` rows of `width` bytes).
    public let rows: [[UInt8]]

    public var pixelStrings: [String] { rows.map { String(decoding: $0, as: UTF8.self) } }
}

/// The 100-pose Leafy pack (`leafy-poses.json`: 24×28 grid + palette).
public final class PosePack: @unchecked Sendable {
    public enum PackError: Error, Equatable {
        case missingResource
        case malformed(String)
    }

    public static let transparent = UInt8(ascii: ".")

    public let width: Int
    public let height: Int
    public let palette: [UInt8: RGBA8]
    public let poses: [String: LeafyPose]
    /// Pose names in pack order.
    public let names: [String]

    /// The bundled pack. Looks in the main bundle first (the app and widget copy the JSON there),
    /// then in this package's resources.
    public static let shared: PosePack = {
        let candidates = [
            Bundle.main.url(forResource: "leafy-poses", withExtension: "json"),
            Bundle.module.url(forResource: "leafy-poses", withExtension: "json"),
        ]
        for url in candidates.compactMap({ $0 }) {
            if let data = try? Data(contentsOf: url), let pack = try? PosePack(data: data) { return pack }
        }
        // A tiny fallback so a missing resource never crashes the UI.
        return PosePack.placeholder
    }()

    public init(data: Data) throws {
        struct Raw: Decodable {
            struct Pose: Decodable {
                let category: String
                let name: String
                let pixels: [String]
            }
            let size: [Int]
            let palette: [String: String]
            let poses: [Pose]
        }
        let raw = try JSONDecoder().decode(Raw.self, from: data)
        guard raw.size.count == 2 else { throw PackError.malformed("size") }
        let width = raw.size[0]
        let height = raw.size[1]
        var palette: [UInt8: RGBA8] = [:]
        for (key, hex) in raw.palette {
            guard let byte = key.utf8.first, key.utf8.count == 1, let color = RGBA8(hex: hex) else {
                throw PackError.malformed("palette \(key)")
            }
            palette[byte] = color
        }
        var poses: [String: LeafyPose] = [:]
        var names: [String] = []
        for pose in raw.poses {
            let rows = pose.pixels.map { Array($0.utf8) }
            guard rows.count == height, rows.allSatisfy({ $0.count == width }) else {
                throw PackError.malformed("pose \(pose.name) does not match the \(width)x\(height) grid")
            }
            poses[pose.name] = LeafyPose(name: pose.name, category: pose.category, rows: rows)
            names.append(pose.name)
        }
        self.width = width
        self.height = height
        self.palette = palette
        self.poses = poses
        self.names = names
    }

    private init(width: Int, height: Int, palette: [UInt8: RGBA8], poses: [String: LeafyPose]) {
        self.width = width
        self.height = height
        self.palette = palette
        self.poses = poses
        self.names = Array(poses.keys).sorted()
    }

    private static var placeholder: PosePack {
        let row = Array(repeating: transparent, count: 24)
        let pose = LeafyPose(name: "neutral", category: "emotions", rows: Array(repeating: row, count: 28))
        return PosePack(width: 24, height: 28, palette: [:], poses: ["neutral": pose])
    }

    public func pose(_ name: String) -> LeafyPose? {
        poses[name]
    }

    /// The named pose, falling back to `neutral` (then any pose) so drawing never fails.
    public func poseOrNeutral(_ name: String) -> LeafyPose {
        poses[name] ?? poses["neutral"] ?? poses.values.first!
    }
}

/// Every pose name in the pack, grouped like the pack README.
public enum PoseCategories {
    public static let all: [String: [String]] = [
        "thinking": ["think-dots", "think-question", "think-idea", "think-no-idea-yet", "think-hmm", "think-code", "think-binary", "think-water", "think-love", "think-math", "think-answer", "think-daydream", "confused", "overthinking", "eureka"],
        "emotions": ["neutral", "smile", "happy", "laugh", "shy", "love-eyes", "star-struck", "surprised", "shocked", "scared", "sad", "crying", "angry", "grumpy", "sleepy", "yawn", "dizzy", "sick", "hurt", "proud", "smug-wink", "bored", "determined", "cool", "relieved", "embarrassed", "excited", "wilted"],
        "actions": ["wave-hi", "thumbs-up", "clap", "jump", "stretch", "lean-left", "dance", "sing", "run", "peek-curious", "sprouting", "seed", "float-meditate", "back-view", "sneeze", "hug"],
        "work": ["typing", "typing-happy", "bug-found", "debugging", "coffee", "reading", "reading-wow", "writing-notes", "lab-test-tube", "dna", "awareness-ribbon", "holding-heart", "task-done", "error", "level-up", "streak-fire", "notification", "got-mail", "hello-speech"],
        "celebrate": ["party-hat", "confetti", "crown", "graduation", "trophy", "gift", "gift-opened", "balloon", "bloom", "holding-flower", "star-catch"],
        "nature": ["watered", "sunbathing", "umbrella", "snowy", "windy", "autumn", "ladybug-friend", "night", "dormant", "dreaming", "snore-bubble"],
    ]

    public static var allNames: [String] { all.values.flatMap { $0 } }
}
