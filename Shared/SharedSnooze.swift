import Foundation

/// A snooze made on another phone in the family.
struct PartnerSnooze: Codable, Equatable, Sendable {
    var name: String
    let kind: AlertKind
    let start: Date
    let until: Date
}

/// Everything one phone posts for the others. It holds no glucose readings.
struct SnoozeNote: Codable, Equatable, Sendable {
    var name: String
    var snoozes: [PartnerSnooze]

    var text: String {
        (try? JSONEncoder().encode(self)).flatMap { String(data: $0, encoding: .utf8) } ?? ""
    }

    init(name: String, snoozes: [PartnerSnooze]) {
        self.name = name
        self.snoozes = snoozes
    }

    init?(text: String) {
        guard let note = try? JSONDecoder().decode(SnoozeNote.self, from: Data(text.utf8)) else { return nil }
        self = note
    }
}

/// The code that links the family's phones, such as "K7QM-3XRP".
enum FamilyCode {
    /// Leaves out characters that are easy to mix up: 0, O, 1, I and L.
    private static let letters = Array("ABCDEFGHJKMNPQRSTUVWXYZ23456789")

    static func make() -> String {
        String((0..<8).map { _ in letters.randomElement()! })
    }

    static func display(_ code: String) -> String {
        code.count == 8 ? "\(code.prefix(4))-\(code.suffix(4))" : code
    }

    /// Accepts any spacing, dashes or lowercase. Nil if it can't be a code.
    static func clean(_ typed: String) -> String? {
        let code = typed.uppercased().filter { $0.isLetter || $0.isNumber }
        return code.count == 8 && code.allSatisfy(letters.contains) ? code : nil
    }
}

extension AlertKind {
    /// Urgent lows are never shared: each phone keeps alerting until it is snoozed itself.
    var snoozeIsShared: Bool { self != .urgentLow }
}

extension AlertEngine {
    /// The other phone's snooze that covers this alert, if there is one.
    static func partnerSnooze(_ kind: AlertKind, in partners: [PartnerSnooze],
                              state: AlertState, now: Date) -> PartnerSnooze? {
        guard kind.snoozeIsShared else { return nil }
        let recovered = state.recoveredAt[kind] ?? .distantPast
        return partners
            .filter {
                $0.kind == kind && $0.until > now
                    // From this episode, not one that glucose has since recovered from.
                    && $0.start > recovered
                    // No snooze lasts over an hour, so a phone with a wrong clock can't silence this one.
                    && $0.until <= now.addingTimeInterval(61 * 60)
            }
            .max { $0.until < $1.until }
    }

    /// This phone's current snoozes that the other phones should respect.
    static func snoozesToShare(_ state: AlertState, name: String, now: Date) -> [PartnerSnooze] {
        AlertKind.allCases.compactMap { kind in
            guard kind.snoozeIsShared, let until = state.snoozeEnd(kind, now: now),
                  let start = state.snoozedAt[kind] else { return nil }
            return PartnerSnooze(name: name, kind: kind, start: start, until: until)
        }
    }
}
