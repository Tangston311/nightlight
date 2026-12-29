import CloudKit
import CryptoKit
import Foundation
import Observation
import UIKit

/// Passes snoozes between the family's phones through this app's iCloud space.
///
/// Each phone writes only its own note and reads everyone else's. Notes are found by
/// a name made from the family code, so nothing needs setting up in iCloud first.
@MainActor
@Observable
final class FamilySync {
    static let shared = FamilySync()

    struct Membership: Codable, Equatable {
        let code: String
        let slot: Int
        let name: String
    }

    enum Delivery: Equatable { case none, sending, delivered, failed }

    enum SyncError: LocalizedError {
        case invalidCode, codeNotFound, full, signedOut, unreachable

        var errorDescription: String? {
            switch self {
            case .invalidCode: "That code doesn't look right. It has 8 letters and numbers."
            case .codeNotFound: "No phone is using that code. Check it on the other phone."
            case .full: "That code already has \(FamilySync.slots) phones."
            case .signedOut: "Sign in to iCloud in this iPhone's Settings app, then try again."
            case .unreachable: "iCloud couldn't be reached. Check the connection and try again."
            }
        }
    }

    nonisolated static let slots = 6

    private(set) var membership: Membership?
    private(set) var others: [String] = []
    private(set) var delivery = Delivery.none
    @ObservationIgnored private var publishing: Task<Void, Never>?

    private init() {
        membership = SharedStore.familyData.flatMap { try? JSONDecoder().decode(Membership.self, from: $0) }
    }

    // MARK: Pairing

    func create(name: String) async throws {
        try await start(Membership(code: FamilyCode.make(), slot: 0, name: name))
    }

    func join(code typed: String, name: String) async throws {
        guard let code = FamilyCode.clean(typed) else { throw SyncError.invalidCode }
        guard let notes = await Self.read(code: code) else { throw SyncError.unreachable }
        guard !notes.isEmpty else { throw SyncError.codeNotFound }
        guard let slot = (0..<Self.slots).first(where: { notes[$0] == nil }) else { throw SyncError.full }
        try await start(Membership(code: code, slot: slot, name: name))
        others = notes.values.map(\.name).sorted()
    }

    private func start(_ new: Membership) async throws {
        do {
            try await Self.write(SnoozeNote(name: new.name, snoozes: []), new)
        } catch let error as CKError where error.code == .notAuthenticated {
            throw SyncError.signedOut
        } catch {
            throw SyncError.unreachable
        }
        membership = new
        SharedStore.familyData = try? JSONEncoder().encode(new)
        delivery = .none
        others = []
    }

    func leave() {
        guard let old = membership else { return }
        publishing?.cancel()
        membership = nil
        SharedStore.familyData = nil
        others = []
        delivery = .none
        Task { _ = try? await Self.database.deleteRecord(withID: Self.recordID(old.code, old.slot)) }
    }

    // MARK: Snoozes

    /// The other phones' snoozes, or nil if iCloud didn't answer in time.
    /// Callers must treat nil as "not snoozed", so a bad connection never causes silence.
    func partnerSnoozes() async -> [PartnerSnooze]? {
        guard let membership else { return [] }
        guard let notes = await Self.read(code: membership.code) else { return nil }
        let theirs = notes.filter { $0.key != membership.slot }.map(\.value)
        others = theirs.map(\.name).sorted()
        return theirs.flatMap(\.snoozes)
    }

    func publish(_ snoozes: [PartnerSnooze]) {
        guard let membership else { return }
        let previous = publishing
        previous?.cancel()
        delivery = .sending
        // Gives a snooze tapped on the Lock Screen time to be sent.
        let background = UIApplication.shared.beginBackgroundTask()
        publishing = Task {
            defer { UIApplication.shared.endBackgroundTask(background) }
            // Wait for the last one to finish, so an older note can't land on top of this one.
            await previous?.value
            for attempt in 0..<4 {
                if Task.isCancelled { return }
                do {
                    try await Self.write(SnoozeNote(name: membership.name, snoozes: snoozes), membership)
                    if !Task.isCancelled { delivery = .delivered }
                    return
                } catch {
                    try? await Task.sleep(for: .seconds(1 + 2 * attempt))
                }
            }
            if !Task.isCancelled { delivery = .failed }
        }
    }

    // MARK: iCloud

    nonisolated private static var database: CKDatabase {
        let id = Bundle.main.object(forInfoDictionaryKey: "NLCloudContainer") as? String ?? ""
        return CKContainer(identifier: id).publicCloudDatabase
    }

    nonisolated private static var configuration: CKOperation.Configuration {
        let configuration = CKOperation.Configuration()
        configuration.qualityOfService = .userInitiated
        configuration.timeoutIntervalForRequest = 5
        configuration.timeoutIntervalForResource = 8
        return configuration
    }

    /// The code itself is never stored in iCloud, only this fingerprint of it.
    nonisolated private static func recordID(_ code: String, _ slot: Int) -> CKRecord.ID {
        let digest = SHA256.hash(data: Data("nightlight-family-\(code)".utf8))
        let hex = digest.map { String(format: "%02x", $0) }.joined()
        return CKRecord.ID(recordName: "\(hex.prefix(40))-\(slot)")
    }

    nonisolated private static func write(_ note: SnoozeNote, _ member: Membership) async throws {
        let id = recordID(member.code, member.slot)
        let record = CKRecord(recordType: "SnoozeNote", recordID: id)
        record["note"] = note.text
        let result = try await database.configuredWith(configuration: configuration) { database in
            try await database.modifyRecords(saving: [record], deleting: [], savePolicy: .allKeys)
        }
        _ = try result.saveResults[id]?.get()
    }

    /// Notes by slot. Empty means the code isn't in use; nil means iCloud didn't answer.
    nonisolated private static func read(code: String) async -> [Int: SnoozeNote]? {
        await answer(within: 5) {
            let ids = (0..<slots).map { recordID(code, $0) }
            let results = try await database.configuredWith(configuration: configuration) { database in
                try await database.records(for: ids)
            }
            var notes: [Int: SnoozeNote] = [:]
            for (slot, id) in ids.enumerated() {
                switch results[id] {
                case .success(let record):
                    notes[slot] = (record["note"] as? String).flatMap(SnoozeNote.init(text:))
                case .failure(let error as CKError) where error.code == .unknownItem:
                    continue
                case .failure(let error):
                    throw error
                case nil:
                    continue
                }
            }
            return notes
        }
    }

    /// Returns nil on an error or once time is up, even if iCloud never replies,
    /// because an alert may be waiting on the answer.
    nonisolated private static func answer<T: Sendable>(
        within seconds: Double, _ work: @escaping @Sendable () async throws -> T
    ) async -> T? {
        await withCheckedContinuation { continuation in
            let once = Once(continuation)
            let task = Task { once.finish(try? await work()) }
            Task {
                try? await Task.sleep(for: .seconds(seconds))
                once.finish(nil)
                task.cancel()
            }
        }
    }

    private final class Once<T: Sendable>: @unchecked Sendable {
        private let lock = NSLock()
        private var continuation: CheckedContinuation<T?, Never>?
        init(_ continuation: CheckedContinuation<T?, Never>) { self.continuation = continuation }

        nonisolated func finish(_ value: T?) {
            let waiting = lock.withLock { () -> CheckedContinuation<T?, Never>? in
                defer { continuation = nil }
                return continuation
            }
            waiting?.resume(returning: value)
        }
    }
}
