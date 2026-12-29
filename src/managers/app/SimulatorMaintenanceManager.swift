// Added for the AmoSystems Blitz Neo maintenance fork (2026).
import Foundation

@MainActor
@Observable
final class SimulatorMaintenanceManager {
    private enum Key {
        static let automatic = "simulatorMaintenance.automatic"
        static let lastCheck = "simulatorMaintenance.lastCheck"
        static let primary = "simulatorMaintenance.primaryDays"
        static let additional = "simulatorMaintenance.additionalDays"
        static let exclusions = "simulatorMaintenance.exclusions"
        static let resets = "simulatorMaintenance.resets"
    }

    private let defaults: UserDefaults
    private let service: SimulatorMaintenanceService
    private let now: () -> Date
    private(set) var policy = SimulatorMaintenancePolicy()
    private(set) var snapshot: SimulatorMaintenanceSnapshot?
    private(set) var checkedAt: Date?
    private(set) var freeBytes: Int64?
    private(set) var isChecking = false
    private(set) var resetting: UUID?
    private(set) var error: String?
    private(set) var notice: String?
    var automatic: Bool { didSet { defaults.set(automatic, forKey: Key.automatic) } }
    var busy: Bool { isChecking || resetting != nil }

    init(defaults: UserDefaults = .standard, service: SimulatorMaintenanceService = .live,
         now: @escaping () -> Date = Date.init) {
        self.defaults = defaults
        self.service = service
        self.now = now
        automatic = defaults.object(forKey: Key.automatic) as? Bool ?? true
        let primary = defaults.integer(forKey: Key.primary)
        let additional = defaults.integer(forKey: Key.additional)
        if SimulatorMaintenancePolicy.intervals.contains(primary) { policy.primaryDays = primary }
        if SimulatorMaintenancePolicy.intervals.contains(additional) { policy.additionalDays = additional }
        policy.excluded = Set((defaults.stringArray(forKey: Key.exclusions) ?? []).compactMap(UUID.init(uuidString:)))
        for (key, value) in defaults.dictionary(forKey: Key.resets) ?? [:] {
            if let id = UUID(uuidString: key), let date = value as? Date { policy.lastReset[id] = date }
        }
        freeBytes = service.availableBytes()
    }

    var lowSpace: Bool { freeBytes.map { $0 >= 0 && $0 < 20_000_000_000 } ?? false }

    var suggestions: [SimulatorMaintenanceEntry] {
        entriesForReview.filter { $0.id != resetting }
    }

    /// Keep the progress row in place while the device is locked for the reset.
    var entriesForReview: [SimulatorMaintenanceEntry] {
        guard let snapshot, let checkedAt else { return [] }
        return snapshot.entries.filter {
            $0.id == resetting || (policy.suggests($0, at: checkedAt) && !ProjectSimulatorCoordinator.isOccupied($0.owner))
        }.sorted { ($0.bytes ?? 0) > ($1.bytes ?? 0) }
    }

    func setInterval(_ days: Int, primary: Bool) {
        guard !busy, SimulatorMaintenancePolicy.intervals.contains(days) else { return }
        if primary { policy.primaryDays = days } else { policy.additionalDays = days }
        defaults.set(days, forKey: primary ? Key.primary : Key.additional)
    }

    func setExcluded(_ id: UUID, _ excluded: Bool) {
        guard !busy else { return }
        if excluded { policy.excluded.insert(id) } else { policy.excluded.remove(id) }
        defaults.set(policy.excluded.map(\.uuidString).sorted(), forKey: Key.exclusions)
    }

    /// The launch check is read-only and rate-limited even across relaunches.
    /// Opening Maintenance or choosing Refresh is an explicit, independent read.
    func check(atLaunch: Bool = false) async {
        guard !busy else { return }
        let date = now()
        if atLaunch {
            guard automatic else { return }
            if let last = defaults.object(forKey: Key.lastCheck) as? Date,
               (0..<86_400).contains(date.timeIntervalSince(last)) { return }
        }
        defaults.set(date, forKey: Key.lastCheck)
        notice = nil
        isChecking = true
        defer { isChecking = false }
        do {
            try await refresh()
            error = nil
        } catch {
            snapshot = nil
            checkedAt = nil
            self.error = SimulatorProblem.classify(error).message
        }
    }

    private func refresh() async throws {
        freeBytes = service.availableBytes()
        snapshot = try await service.snapshot()
        checkedAt = now()
    }

    /// Called only from the destructive confirmation button, with the exact displayed entry.
    func resetConfirmed(_ entry: SimulatorMaintenanceEntry) async {
        guard !busy else { return }
        notice = nil
        error = nil
        guard suggestions.contains(entry) else { error = SimulatorProblem.changed.message; return }
        resetting = entry.id
        defer { resetting = nil }
        var issued = false
        do {
            try await ProjectSimulatorCoordinator.withResetLease(entry.owner) {
                guard try await !service.testsInProgress() else {
                    self.error = L10n.tr("Xcode führt gerade einen Build oder Test aus. Warte bis zum Abschluss und prüfe erneut.")
                    return
                }
                try await refresh()
                guard snapshot?.entries.contains(entry) == true, policy.suggests(entry, at: now()) else {
                    throw SimulatorProblem.changed
                }
                try Task.checkCancellation()
                // If Xcode keeps the old usage stamp after a reset, do not offer the
                // same data again. Also avoid blind retries after an ambiguous result.
                policy.lastReset[entry.id] = now()
                defaults.set(Dictionary(uniqueKeysWithValues: policy.lastReset.map { ($0.key.uuidString, $0.value) }),
                             forKey: Key.resets)
                issued = true
                try await service.erase(entry.id)
                try await refresh()
                guard snapshot?.entries.contains(where: { $0.owner == entry.owner && $0.state == "Shutdown" }) == true
                else { throw SimulatorProblem.unconfirmed }
                notice = L10n.tr("„\(entry.owner.profile.name)“ wurde zurückgesetzt. Die Projektzuordnung bleibt erhalten.")
            }
        } catch {
            if issued {
                self.error = L10n.tr("Zurücksetzen von „\(entry.owner.profile.name)“ nicht bestätigt. Prüfe das Gerät in Xcode. Blitz versucht es nicht erneut.")
            } else {
                self.error = SimulatorProblem.classify(error).message
            }
            // Never leave an actionable list based on a snapshot from before a failure.
            snapshot = nil
            checkedAt = nil
        }
    }
}
