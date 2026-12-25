import Foundation

struct ShareCredentials: Codable, Equatable, Sendable {
    enum Region: String, Codable, CaseIterable, Identifiable, Sendable {
        case us = "United States"
        case outsideUS = "Outside the US"
        case japan = "Japan"
        var id: String { rawValue }
    }

    var username: String
    var password: String
    var region: Region
}
