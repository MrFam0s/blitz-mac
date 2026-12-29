// Added for the AmoSystems Blitz Neo maintenance fork (2026).
import SwiftUI

struct SimulatorMaintenanceSection: View {
    @Bindable var manager: SimulatorMaintenanceManager
    @State private var confirmation: SimulatorMaintenanceEntry?

    var body: some View {
        Section {
            SimulatorMaintenanceControls(manager: manager)
            if let snapshot = manager.snapshot {
                let review = manager.entriesForReview
                let ids = Set(review.map(\.id))
                let others = snapshot.entries.filter { !ids.contains($0.id) }

                if review.isEmpty && !manager.busy {
                    Text(L10n.tr("Keine Simulatoren zum Zurücksetzen vorgeschlagen."))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                ForEach(review) { entry in
                    device(entry, suggested: true)
                }
                if !others.isEmpty {
                    DisclosureGroup(review.isEmpty ? L10n.tr("Projektsimulatoren (\(others.count))")
                                    : L10n.tr("Weitere Projektsimulatoren (\(others.count))")) {
                        ForEach(others) { entry in
                            device(entry, suggested: false)
                        }
                    }
                }
                if !snapshot.others.isEmpty {
                    DisclosureGroup(L10n.tr("Geräte ohne bestätigte Zuordnung (\(snapshot.otherCount))")) {
                        Text(L10n.tr("Diese Geräte sind geschützt. Blitz kann sie keinem einzelnen, verfügbaren Projektprofil sicher zuordnen."))
                            .font(.callout).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        ForEach(snapshot.others) { device in
                            SimulatorMaintenanceSummary(name: device.name, bytes: device.dataPathSize,
                                state: device.state, lastUse: SimulatorMaintenanceEntry.lastUse(of: device))
                                .padding(.vertical, 4)
                        }
                    }
                }
            }
        } header: {
            Text(L10n.tr("Simulatoren"))
        }
        .alert(L10n.tr("Simulator zurücksetzen?"), isPresented: Binding(
            get: { confirmation != nil },
            set: { if !$0 { confirmation = nil } }
        ), presenting: confirmation) { entry in
            Button(L10n.tr("Abbrechen"), role: .cancel) {}
            Button(L10n.tr("Inhalte und Einstellungen löschen"), role: .destructive) {
                Task { await manager.resetConfirmed(entry) }
            }
        } message: { entry in
            Text(L10n.tr("Auf „\(entry.owner.profile.name)“ im Projekt „\(entry.owner.profile.projectID)“ werden alle installierten Apps, Testdaten, Anmeldungen und Einstellungen unwiderruflich gelöscht. Das Gerät und die Projektzuordnung bleiben erhalten."))
        }
    }

    private func device(_ entry: SimulatorMaintenanceEntry, suggested: Bool) -> some View {
        SimulatorMaintenanceRow(entry: entry, excluded: manager.policy.excluded.contains(entry.id),
                                suggested: suggested, resetting: manager.resetting == entry.id,
                                protect: { manager.setExcluded(entry.id, $0) },
                                reset: { confirmation = entry })
            .disabled(manager.busy)
    }
}

private func storageSize(_ bytes: Int64) -> String {
    bytes.formatted(.byteCount(style: .file).locale(L10n.locale))
}

struct SimulatorMaintenanceControls: View {
    @Bindable var manager: SimulatorMaintenanceManager

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let free = manager.freeBytes, free >= 0 {
                Label(manager.lowSpace ? L10n.tr("Nur noch \(storageSize(free)) frei") : L10n.tr("\(storageSize(free)) frei"),
                      systemImage: manager.lowSpace ? "exclamationmark.triangle" : "internaldrive")
                    .foregroundStyle(manager.lowSpace ? Color.orange : Color.secondary)
                    .font(.callout.weight(.medium))
            }
            if let snapshot = manager.snapshot {
                let count = snapshot.entries.count + snapshot.otherCount
                let devices = count == 1 ? L10n.tr("1 Simulator") : L10n.tr("\(count) Simulatoren")
                if let total = snapshot.totalBytes {
                    Text(L10n.tr("\(devices) · \(storageSize(total)) belegt"))
                } else {
                    Text(devices)
                }
            }
            Toggle(L10n.tr("Beim Start prüfen, höchstens einmal täglich"), isOn: $manager.automatic)
                .toggleStyle(.switch).controlSize(.small)
            Text(L10n.tr("Ausgeschaltete Geräte nach dieser Zeit ohne Nutzung vorschlagen. Zum Zurücksetzen ist immer deine Bestätigung erforderlich."))
                .font(.callout).foregroundStyle(.secondary)
            interval(L10n.tr("Hauptgeräte"), primary: true)
            interval(L10n.tr("Zusatzgeräte"), primary: false)

            HStack(spacing: 8) {
                Button(L10n.tr("Jetzt prüfen")) { Task { await manager.check() } }
                    .disabled(manager.busy)
                    .controlSize(.small)
                if manager.isChecking {
                    ProgressView().controlSize(.small)
                } else if let checked = manager.checkedAt {
                    let date = checked.formatted(Date.FormatStyle(date: .abbreviated, time: .shortened).locale(L10n.locale))
                    Text(L10n.tr("Geprüft am \(date)"))
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            if let error = manager.error {
                Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(.red)
            } else if let notice = manager.notice {
                Label(notice, systemImage: "checkmark.circle").foregroundStyle(.secondary)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(.vertical, 4)
    }

    private func interval(_ title: String, primary: Bool) -> some View {
        HStack {
            Text(title)
            Spacer(minLength: 8)
            Picker(title, selection: Binding(
                get: { primary ? manager.policy.primaryDays : manager.policy.additionalDays },
                set: { manager.setInterval($0, primary: primary) }
            )) {
                ForEach(SimulatorMaintenancePolicy.intervals, id: \.self) { days in
                    Text(L10n.tr("\(days) Tage")).tag(days)
                }
            }
            .labelsHidden()
            .fixedSize()
            .disabled(manager.busy)
        }
    }
}

private struct SimulatorMaintenanceSummary: View {
    let name: String
    let bytes: Int64?
    let state: String
    let lastUse: Date?
    var project: String?

    private var status: String {
        switch state {
        case "Booted": L10n.tr("Läuft")
        case "Shutdown": L10n.tr("Ausgeschaltet")
        default: L10n.tr("Nicht verfügbar")
        }
    }

    private var detail: String {
        if let last = lastUse {
            let date = last.formatted(Date.FormatStyle(date: .abbreviated, time: .omitted).locale(L10n.locale))
            return L10n.tr("Zuletzt genutzt am \(date)")
        }
        return L10n.tr("Letzte Nutzung unbekannt")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(name).fontWeight(.medium)
                Spacer(minLength: 4)
                if let bytes, bytes >= 0 {
                    Text(storageSize(bytes)).monospacedDigit().fixedSize()
                }
            }
            Text([project, status, detail].compactMap { $0 }.joined(separator: " · "))
                .font(.callout).foregroundStyle(.secondary)
        }
        .fixedSize(horizontal: false, vertical: true)
    }
}

private struct SimulatorMaintenanceRow: View {
    let entry: SimulatorMaintenanceEntry
    let excluded: Bool
    let suggested: Bool
    let resetting: Bool
    let protect: (Bool) -> Void
    let reset: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            let role = entry.owner.isPrimary ? L10n.tr("Hauptgerät") : L10n.tr("Zusatzgerät")
            SimulatorMaintenanceSummary(name: entry.owner.profile.name, bytes: entry.bytes,
                state: entry.state, lastUse: entry.lastUse, project: entry.owner.profile.projectID + " · " + role)
            if resetting {
                ProgressView(L10n.tr("Wird zurückgesetzt …")).controlSize(.small)
            } else if entry.standardName {
                Label(L10n.tr("Xcode-Standardname · geschützt"), systemImage: "lock.fill")
                    .font(.caption).foregroundStyle(.secondary)
            } else {
                if entry.matchesEmptyDevice {
                    Text(L10n.tr("Speicherbedarf wie bei einem unbenutzten Gerät"))
                        .font(.caption).foregroundStyle(.secondary)
                }
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 12) { actions }.fixedSize()
                    VStack(alignment: .leading, spacing: 6) { actions }
                }
                .controlSize(.small)
                .buttonStyle(.borderless)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(.vertical, 4)
    }

    @ViewBuilder private var actions: some View {
        if suggested {
            Button(L10n.tr("Zurücksetzen …"), role: .destructive, action: reset)
        }
        Button { protect(!excluded) } label: {
            Label(excluded ? L10n.tr("Schutz aufheben") : L10n.tr("Dauerhaft schützen"),
                  systemImage: excluded ? "lock.fill" : "lock.open")
        }
        .help(L10n.tr("Geschützte Geräte werden bei der Wartung übersprungen."))
    }
}
