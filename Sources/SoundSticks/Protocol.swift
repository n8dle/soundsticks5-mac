import Foundation

// SoundSticks 5 (Bluetooth edition) BLE control protocol.
// Based on the research in neqq3/soundsticks5-protocol (Apache-2.0 / CC BY 4.0).
//
// Frame:  AA CMD LEN DATA(LEN)      (EQ frames 0xE2/0xE3 carry an extra 00 after LEN)
// ACK:    AA 00 02 <cmd> <result>   (result 00 = success)

enum SS5 {
    static let serviceUUID = "65786365-6C70-6F69-6E74-2E636F6D0000"
    static let notifyUUID = "65786365-6C70-6F69-6E74-2E636F6D0001"
    static let commandUUID = "65786365-6C70-6F69-6E74-2E636F6D0002"
    static let harmanAdvertUUID = "FDDF"
    static let fastPairUUID = "FE2C"

    enum Cmd {
        static let ack: UInt8 = 0x00
        static let rename: UInt8 = 0x13
        static let lightQuery: UInt8 = 0x31
        static let lightState: UInt8 = 0x32
        static let lightSet: UInt8 = 0x33
        static let aggregateQuery: UInt8 = 0x41
        static let aggregateState: UInt8 = 0x42
        static let aggregateSet: UInt8 = 0x43
        static let autoOffQuery: UInt8 = 0xB8
        static let autoOffState: UInt8 = 0xB9
        static let autoOffSet: UInt8 = 0xBA
        static let eqQuery: UInt8 = 0xE1
        static let eqState: UInt8 = 0xE2
        static let eqSet: UInt8 = 0xE3
        static let feedbackQuery: UInt8 = 0xF1
        static let feedbackState: UInt8 = 0xF2
        static let feedbackSet: UInt8 = 0xF3
    }

    static func hasSeparator(_ cmd: UInt8) -> Bool { cmd == Cmd.eqState || cmd == Cmd.eqSet }
}

struct Frame: CustomStringConvertible {
    let command: UInt8
    let data: [UInt8]

    var isSuccessfulAck: Bool { command == SS5.Cmd.ack && data.count == 2 && data[1] == 0 }
    func isAck(for cmd: UInt8) -> Bool { command == SS5.Cmd.ack && data.count == 2 && data[0] == cmd }

    var description: String {
        String(format: "cmd=%02x ", command) + data.map { String(format: "%02x", $0) }.joined(separator: " ")
    }

    /// TLV records of status/setting frames (first data byte is a status byte).
    var tlvs: [(tag: UInt8, value: [UInt8])] {
        guard [SS5.Cmd.lightState, SS5.Cmd.lightSet, SS5.Cmd.aggregateState].contains(command), !data.isEmpty else { return [] }
        var out: [(UInt8, [UInt8])] = []
        var i = 1
        while i + 2 <= data.count {
            let tag = data[i], len = Int(data[i + 1])
            i += 2
            guard i + len <= data.count else { break }
            out.append((tag, Array(data[i..<i + len])))
            i += len
        }
        return out
    }
}

enum FrameCodec {
    static func encode(_ cmd: UInt8, _ data: [UInt8] = []) -> Data {
        var bytes: [UInt8] = [0xAA, cmd, UInt8(data.count)]
        if SS5.hasSeparator(cmd) { bytes.append(0x00) }
        return Data(bytes + data)
    }

    static func tlv(_ tag: UInt8, _ value: [UInt8]) -> [UInt8] { [tag, UInt8(value.count)] + value }
}

/// Reassembles notification chunks into complete frames.
struct FrameReassembler {
    private var buffer: [UInt8] = []
    private var lastAppend = Date.distantPast

    mutating func reset() { buffer.removeAll() }

    mutating func append(_ chunk: Data) -> [Frame] {
        let now = Date()
        if now.timeIntervalSince(lastAppend) > 1.0 { buffer.removeAll() }  // stale partial frame
        lastAppend = now
        buffer.append(contentsOf: chunk)
        var frames: [Frame] = []
        while true {
            if let start = buffer.firstIndex(of: 0xAA), start > 0 { buffer.removeFirst(start) }
            guard buffer.count >= 3, buffer[0] == 0xAA else {
                if !buffer.isEmpty && buffer[0] != 0xAA { buffer.removeAll() }
                break
            }
            let cmd = buffer[1]
            let header = SS5.hasSeparator(cmd) ? 4 : 3
            let total = header + Int(buffer[2])
            guard buffer.count >= total else { break }
            frames.append(Frame(command: cmd, data: Array(buffer[header..<total])))
            buffer.removeFirst(total)
        }
        return frames
    }
}

// MARK: - Domain values

enum LightTheme: UInt8, CaseIterable, Identifiable {
    case ocean = 0x10, aurora = 0x11, blossom = 0x12, sunrise = 0x13, fireplace = 0x14, staticLight = 0x15
    var id: UInt8 { rawValue }

    var name: String {
        switch self {
        case .ocean: "Ocean"
        case .aurora: "Aurora"
        case .blossom: "Blossom"
        case .sunrise: "Sunrise"
        case .fireplace: "Fireplace"
        case .staticLight: "Static"
        }
    }

    var defaultColor: Int {
        switch self {
        case .ocean: 54
        case .aurora: 50
        case .blossom: 75
        case .sunrise: 60
        case .fireplace: 72
        case .staticLight: 0
        }
    }

    /// Approximate colour range of the theme's "color" slider (0 → 100).
    var sliderHex: [UInt32] {
        switch self {
        case .ocean: [0x06DFBE, 0x37ACFF, 0x5B32FF]
        case .aurora: [0x42EA66, 0x0E8ED9]
        case .blossom: [0xD786C5, 0x8C53E8]
        case .sunrise: [0xFF5359, 0xF7A86B, 0xEBCC6C, 0xE1ED6E]
        case .fireplace: [0xE7BA5A, 0xF64302]
        case .staticLight: [0xFFE9C9, 0xF5C96A, 0x8FEA7F, 0x66B9F2, 0xD36BE5, 0xF075A2]
        }
    }
}

enum LightSpeed: UInt8, CaseIterable, Identifiable {
    case low = 1, medium = 2, high = 3
    var id: UInt8 { rawValue }
    var name: String { ["", "Slow", "Normal", "Fast"][Int(rawValue)] }
}

enum AutoOff: Int, CaseIterable, Identifiable {
    case tenMinutes = 600, oneHour = 3600, twoHours = 7200, fourHours = 14400, never = 0
    var id: Int { rawValue }
    var name: String {
        switch self {
        case .tenMinutes: "10 minutes"
        case .oneHour: "1 hour"
        case .twoHours: "2 hours"
        case .fourHours: "4 hours"
        case .never: "Never"
        }
    }
}

enum EQ {
    static let frequencies: [Float] = [125, 250, 500, 1000, 2000, 4000, 8000]
    static let labels = ["125", "250", "500", "1k", "2k", "4k", "8k"]
    static let q: [Float] = [0.707, 2, 2, 2, 2, 2, 0.707]
    static let filterTypes: [UInt8] = [0, 1, 1, 1, 1, 1, 2]
    static let bodyPrefix: [UInt8] = [0xC2, 0x07, 0x80, 0xBB, 0x00, 0x00]
    static let stepRange = -12...12

    /// Same mapping as the official app: step/2 dB, 125 Hz cut is scaled by 1.5.
    static func gain(index: Int, step: Int) -> Float {
        let g = Float(step) / 2
        return index == 0 && g < 0 ? g * 1.5 : g
    }

    static func step(index: Int, gain: Float) -> Int {
        let raw = index == 0 && gain < 0 ? gain / 0.75 : gain * 2
        return max(-12, min(12, Int(raw.rounded())))
    }
}

// MARK: - Device state

struct DeviceState: Equatable {
    var lightOn: Bool?
    var brightness: Int?
    var speed: LightSpeed?
    var theme: LightTheme?
    var colors: [LightTheme: Int] = [:]
    var volume: Int?
    var feedbackTone: Bool?
    var autoOffConfigured: Int?
    var autoOffRemaining: Int?
    var eqSteps: [Int]?

    var currentColor: Int? { theme.flatMap { colors[$0] } }

    mutating func apply(_ frame: Frame) {
        switch frame.command {
        case SS5.Cmd.lightState:
            for (tag, v) in frame.tlvs {
                switch (tag, v.count) {
                case (0x99, 1): lightOn = v[0] != 0
                case (0x45, 1): brightness = Int(v[0])
                case (0x4D, 1): speed = LightSpeed(rawValue: v[0])
                case (0x4F, 1): theme = LightTheme(rawValue: v[0])
                case (0x4C, 2): if let t = LightTheme(rawValue: v[0]) { colors[t] = Int(v[1]) }
                default: break
                }
            }
        case SS5.Cmd.aggregateState:
            for (tag, v) in frame.tlvs where tag == 0x42 && v.count == 1 {
                volume = min(Int(v[0]), 100)
            }
        case SS5.Cmd.feedbackState where frame.data.count == 1:
            feedbackTone = frame.data[0] != 0
        case SS5.Cmd.autoOffState where frame.data.count == 4:
            autoOffConfigured = Int(frame.data[0]) | Int(frame.data[1]) << 8
            autoOffRemaining = Int(frame.data[2]) | Int(frame.data[3]) << 8
        case SS5.Cmd.eqState:
            var body = frame.data
            if body.count == 98, body.first == 0xC2 { body.removeFirst() }
            guard body.count == 97, Array(body[0..<6]) == EQ.bodyPrefix else { return }
            var steps: [Int] = []
            for i in 0..<7 {
                let off = 6 + i * 13 + 1
                let gain = body[off..<off + 4].withUnsafeBytes { $0.loadUnaligned(as: Float32.self) }
                steps.append(EQ.step(index: i, gain: Float(gain)))
            }
            eqSteps = steps
        default:
            break
        }
    }
}

// MARK: - Commands

enum Command {
    static let queryLight = FrameCodec.encode(SS5.Cmd.lightQuery)
    static let queryAggregate = FrameCodec.encode(SS5.Cmd.aggregateQuery)
    static let queryEQ = FrameCodec.encode(SS5.Cmd.eqQuery)
    static let queryFeedback = FrameCodec.encode(SS5.Cmd.feedbackQuery)
    static let queryAutoOff = FrameCodec.encode(SS5.Cmd.autoOffQuery)

    private static func light(_ items: [UInt8]) -> Data { FrameCodec.encode(SS5.Cmd.lightSet, [0x00] + items) }
    private static func clamp(_ v: Int) -> UInt8 { UInt8(max(0, min(100, v))) }

    static func lightPower(_ on: Bool) -> Data { light(FrameCodec.tlv(0x99, [on ? 1 : 0])) }
    static func brightness(_ v: Int) -> Data { light(FrameCodec.tlv(0x45, [clamp(v)])) }
    static func speed(_ s: LightSpeed) -> Data { light(FrameCodec.tlv(0x4D, [s.rawValue])) }
    static func themeColor(_ t: LightTheme, _ color: Int) -> Data {
        light(FrameCodec.tlv(0x4F, [t.rawValue]) + FrameCodec.tlv(0x4C, [t.rawValue, clamp(color)]))
    }
    static func resetColor(_ t: LightTheme) -> Data { light(FrameCodec.tlv(0x50, [t.rawValue])) }

    static func volume(_ v: Int) -> Data {
        FrameCodec.encode(SS5.Cmd.aggregateSet, [0x00] + FrameCodec.tlv(0x42, [clamp(v)]))
    }
    static func feedbackTone(_ on: Bool) -> Data { FrameCodec.encode(SS5.Cmd.feedbackSet, [on ? 1 : 0]) }
    static func autoOff(_ a: AutoOff) -> Data {
        FrameCodec.encode(SS5.Cmd.autoOffSet, [UInt8(a.rawValue & 0xFF), UInt8(a.rawValue >> 8)])
    }

    static func eq(_ steps: [Int]) -> Data {
        precondition(steps.count == 7)
        var body = EQ.bodyPrefix
        for i in 0..<7 {
            body.append(EQ.filterTypes[i])
            for f in [EQ.gain(index: i, step: steps[i]), EQ.frequencies[i], EQ.q[i]] {
                withUnsafeBytes(of: f.bitPattern.littleEndian) { body.append(contentsOf: $0) }
            }
        }
        return FrameCodec.encode(SS5.Cmd.eqSet, body)
    }

    static func rename(_ name: String) -> Data? {
        let utf8 = Array(name.utf8)
        guard (1...60).contains(utf8.count) else { return nil }
        return FrameCodec.encode(SS5.Cmd.rename, [0x00, 0xC1, UInt8(utf8.count)] + utf8)
    }
}
