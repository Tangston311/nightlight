import SwiftUI

/// A label and value with round minus and plus buttons. Hold either to repeat.
struct AmountRow: View {
    let title: String
    let text: String
    @Binding var value: Int
    let range: ClosedRange<Int>
    let step: Int

    init(_ title: String, text: String, value: Binding<Int>, in range: ClosedRange<Int>, step: Int) {
        self.title = title
        self.text = text
        _value = value
        self.range = range
        self.step = step
    }

    var body: some View {
        HStack(spacing: 10) {
            Text(title)
            Spacer(minLength: 8)
            Text(text)
                .foregroundStyle(.secondary)
                .monospacedDigit()
                .contentTransition(.numericText(value: Double(value)))
            button("minus", by: -step).disabled(value <= range.lowerBound)
            button("plus", by: step).disabled(value >= range.upperBound)
        }
        .sensoryFeedback(.selection, trigger: value)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue(text)
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: change(by: step)
            case .decrement: change(by: -step)
            @unknown default: break
            }
        }
    }

    private func button(_ symbol: String, by amount: Int) -> some View {
        Button { change(by: amount) } label: {
            Image(systemName: symbol)
                .font(.subheadline.weight(.bold))
                .frame(width: 34, height: 34)
                .background(Color(.tertiarySystemFill), in: .circle)
                .contentShape(.circle)
        }
        // Without its own style, a tap anywhere in the row would press both buttons.
        .buttonStyle(.borderless)
        .buttonRepeatBehavior(.enabled)
    }

    private func change(by amount: Int) {
        withAnimation(.snappy) {
            value = min(max(value + amount, range.lowerBound), range.upperBound)
        }
    }
}
