#if DEBUG
import Foundation

/// Made-up readings for screenshots. Start with the launch argument `-demo <screen>`.
/// Never saved, never sends alerts, and not included in release builds.
struct Demo {
    let screen: String
    let readings: [GlucoseReading]
    var settings = AlertSettings()

    static let requested: Demo? = UserDefaults.standard.string(forKey: "demo").map(Demo.init)

    private init(screen: String) {
        self.screen = screen
        settings.displayName = "Demo"
        let now = Date.now
        let isLow = screen == "low"
        readings = (0..<(31 * 288)).reversed().map { step in
            let date = now.addingTimeInterval(-Double(step) * 300 - 60)
            let parts = Calendar.current.dateComponents([.hour, .minute, .day], from: date)
            let hour = Double(parts.hour ?? 0) + Double(parts.minute ?? 0) / 60
            let day = Double(parts.day ?? 0)
            func meal(_ at: Double, _ size: Double) -> Double {
                let since = hour - at - 0.4 * sin(day * 1.7 + at)
                return since > 0 ? size * (1 + 0.4 * sin(day * 2.3 + at)) * since * exp(1 - since / 1.1) / 1.1 : 0
            }
            var value = 112 + 12 * sin(day * 1.1) + 8 * sin(hour * 1.9 + day)
                + meal(7.5, 78) + meal(12.3, 62) + meal(18.2, 88)
            if isLow, step < 14 { value = value * Double(step) / 14 + 64 * Double(14 - step) / 14 }
            let trend: Trend = isLow && step < 14 ? .fortyFiveDown : .flat
            return GlucoseReading(value: Int(value.rounded()), trend: trend, date: date)
        }
    }
}
#endif
