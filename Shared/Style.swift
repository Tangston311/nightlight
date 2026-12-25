import SwiftUI

extension GlucoseZone {
    var color: Color {
        switch self {
        case .urgentLow: Color(red: 0.86, green: 0.20, blue: 0.27)
        case .low: Color(red: 0.91, green: 0.38, blue: 0.36)
        case .inRange: Color(red: 0.24, green: 0.64, blue: 0.60)
        case .high: Color(red: 0.88, green: 0.60, blue: 0.20)
        case .veryHigh: Color(red: 0.84, green: 0.42, blue: 0.16)
        }
    }
}

struct TrendArrow: View {
    let trend: Trend

    var body: some View {
        if let symbol = trend.symbolName {
            HStack(spacing: 0) {
                Image(systemName: symbol)
                if trend.isDouble { Image(systemName: symbol) }
            }
            .accessibilityLabel(trend.words)
        }
    }
}
