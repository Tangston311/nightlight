import Foundation

struct AlertSound: Codable, Hashable, Identifiable, Sendable {
    enum Intensity: String, Codable, CaseIterable, Identifiable, Sendable {
        case gentle = "Gentle"
        case medium = "Medium"
        case strong = "Strong"
        case custom = "Yours"
        var id: String { rawValue }
    }

    let id: String
    var name: String
    let intensity: Intensity
    let seconds: Int

    var fileName: String { id + ".wav" }

    /// Original sounds made for this app by Tools/make_sounds.py.
    static let builtIn: [AlertSound] = [
        .init(id: "pebble", name: "Pebble", intensity: .gentle, seconds: 1),
        .init(id: "dew", name: "Dew", intensity: .gentle, seconds: 2),
        .init(id: "lantern", name: "Lantern", intensity: .gentle, seconds: 6),
        .init(id: "tide", name: "Tide", intensity: .gentle, seconds: 15),
        .init(id: "drift", name: "Drift", intensity: .gentle, seconds: 28),
        .init(id: "knock", name: "Knock", intensity: .medium, seconds: 2),
        .init(id: "chimes", name: "Chimes", intensity: .medium, seconds: 5),
        .init(id: "skylark", name: "Skylark", intensity: .medium, seconds: 8),
        .init(id: "carousel", name: "Carousel", intensity: .medium, seconds: 12),
        .init(id: "footsteps", name: "Footsteps", intensity: .medium, seconds: 20),
        .init(id: "homeward", name: "Homeward", intensity: .medium, seconds: 28),
        .init(id: "signal", name: "Signal", intensity: .strong, seconds: 3),
        .init(id: "klaxon", name: "Klaxon", intensity: .strong, seconds: 6),
        .init(id: "beacon", name: "Beacon", intensity: .strong, seconds: 10),
        .init(id: "updraft", name: "Updraft", intensity: .strong, seconds: 15),
        .init(id: "hammer", name: "Hammer", intensity: .strong, seconds: 20),
        .init(id: "relentless", name: "Relentless", intensity: .strong, seconds: 29),
    ]
}

/// Plain sample handling, kept free of Apple frameworks so the tests can run it.
enum Samples {
    /// iOS plays its default sound instead of any file of 30 seconds or more.
    static let maxSeconds = 29.0
    static let rate = 44_100.0

    static func resample(_ input: [Float], from source: Double, to target: Double = rate) -> [Float] {
        guard source > 0, source != target, input.count > 1 else { return input }
        let count = Int(Double(input.count) * target / source)
        return (0..<count).map { index in
            let position = Double(index) * source / target
            let left = min(Int(position), input.count - 1)
            let right = min(left + 1, input.count - 1)
            let mix = Float(position - Double(left))
            return input[left] * (1 - mix) + input[right] * mix
        }
    }

    /// Cuts to length with a short fade, so it doesn't end in a click.
    static func trimmed(_ input: [Float], seconds: Double) -> [Float] {
        let limit = Int(seconds * rate)
        guard input.count > limit else { return input }
        var output = Array(input.prefix(limit))
        let fade = min(Int(0.25 * rate), limit)
        for step in 0..<fade { output[limit - 1 - step] *= Float(step) / Float(fade) }
        return output
    }

    static func normalized(_ input: [Float], peak: Float = 0.9) -> [Float] {
        let loudest = input.reduce(0) { max($0, abs($1)) }
        guard loudest > 0.0001 else { return input }
        return input.map { $0 * peak / loudest }
    }

    /// 16-bit mono WAV.
    static func wav(_ samples: [Float], rate: Double = rate) -> Data {
        var data = Data(capacity: 44 + samples.count * 2)
        func text(_ value: String) { data.append(contentsOf: Array(value.utf8)) }
        func number<T: FixedWidthInteger>(_ value: T) {
            withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) }
        }
        let bytes = UInt32(samples.count * 2), hertz = UInt32(rate)
        text("RIFF"); number(36 + bytes); text("WAVE")
        text("fmt "); number(UInt32(16)); number(UInt16(1)); number(UInt16(1))
        number(hertz); number(hertz * 2); number(UInt16(2)); number(UInt16(16))
        text("data"); number(bytes)
        for sample in samples { number(Int16(max(-1, min(1, sample)) * 32_767)) }
        return data
    }
}
