// Modified for the AmoSystems Blitz Neo maintenance fork (2026).
import SwiftUI

/// The row is already a button. Put the version hit area beside that button
/// in the view tree, anchored to its actual (possibly wrapped) caption.
struct HistoryAnchor: PreferenceKey {
    struct Target {
        let history: DashboardBuildHistory
        let bounds: Anchor<CGRect>
    }
    static let defaultValue: [Target] = []
    static func reduce(value: inout [Target], nextValue: () -> [Target]) { value += nextValue() }
}

extension View {
    func dashboardHistoryTargets() -> some View {
        overlayPreferenceValue(HistoryAnchor.self) { targets in
            GeometryReader { proxy in
                ForEach(targets, id: \.history) { target in
                    let rect = proxy[target.bounds]
                    HistoryTrigger(request: target.history)
                        .frame(width: rect.width, height: rect.height)
                        .position(x: rect.midX, y: rect.midY)
                }
            }
        }
    }
}

private struct HistoryTrigger: View {
    let request: DashboardBuildHistory
    @State private var hovering = false
    @State private var inside = false
    @State private var presented = false
    @State private var expanded = false

    var body: some View {
        Button {
            expanded = true
            presented = true
        } label: {
            Color.clear.contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(L10n.tr("Änderungsverlauf öffnen"))
        .accessibilityValue(request.project.platform?.rawValue ?? "")
        .onHover { hovering = $0 }
        .task(id: hovering || inside) {
            guard hovering || presented else { return }
            if hovering {
                try? await Task.sleep(for: .milliseconds(350))
                if !Task.isCancelled && hovering { presented = true }
            } else if !inside {
                try? await Task.sleep(for: .milliseconds(350))
                if !Task.isCancelled && !expanded && !hovering && !inside { presented = false }
            }
        }
        .onChange(of: presented) { _, visible in
            if !visible { expanded = false; inside = false }
        }
        .popover(isPresented: $presented, arrowEdge: .bottom) {
            DashboardHistoryView(request: request, expanded: $expanded)
                .contentShape(Rectangle())
                .onHover { inside = $0 }
        }
    }
}

struct DashboardHistoryView: View {
    let request: DashboardBuildHistory
    @Binding var expanded: Bool
    @State var result: DashboardBuildHistory.Result?
    @State private var failed = false
    @State private var loadingMore = false
    @State private var pageError = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text(title).font(.headline)
                Spacer()
                Button { dismiss() } label: { Image(systemName: "xmark") }
                    .buttonStyle(.plain)
                    .accessibilityLabel(L10n.tr("Schließen"))
            }
            if let result {
                content(result)
            } else if failed {
                Text(L10n.tr("Der lokale Git-Verlauf ist nicht verfügbar."))
                    .foregroundStyle(.secondary)
            } else {
                ProgressView(L10n.tr("Git-Verlauf wird geladen …")).controlSize(.small)
            }
        }
        .multilineTextAlignment(.leading)
        .font(.body)
        .foregroundStyle(.primary)
        .padding(16)
        .frame(width: expanded ? 480 : 390, alignment: .leading)
        .task(id: request) {
            guard result == nil else { return }
            do {
                let value = try await request.load()
                if !Task.isCancelled { result = value }
            } catch {
                if !Task.isCancelled { failed = true }
            }
        }
    }

    private var title: String {
        if result?.confidence == .confirmed, let build = request.store.buildNumber {
            if result?.newer != nil, let local = request.local.buildNumber {
                return L10n.tr("Änderungen von Build \(build) bis \(local)")
            }
            return L10n.tr("Änderungen seit Build \(build)")
        }
        return L10n.tr("Lokaler Git-Verlauf")
    }

    @ViewBuilder private func content(_ result: DashboardBuildHistory.Result) -> some View {
        let range = result.changes
        let app = range.commits.filter { $0.kind == .app }
        let count = range.commits.count
        let total = String(count) + (range.hasMore ? "+" : "")
        VStack(alignment: .leading, spacing: 5) {
            if result.confidence == .unknown {
                Text(L10n.tr("Der ASC-Build ist keinem Commit eindeutig zugeordnet. Hier siehst du die letzten lokalen Änderungen."))
            } else if result.confidence == .estimated {
                Text(L10n.tr("Geschätzter Vergleich ab \(String(range.base?.prefix(8) ?? "")). Die Zuordnung zum ASC-Build ist nicht bestätigt."))
            }
            if count > 0 {
                Text(count == 1 ? L10n.tr("1 Commit") : L10n.tr("\(total) Commits · \(app.count) mit App-Dateien"))
            }
            if let newer = result.newer, newer.hasMore || newer.commits.contains(where: { $0.kind != .documentation }) {
                Text(L10n.tr("Commits nach dem lokalen Build · \(newer.commits.count)\(newer.hasMore ? "+" : "")"))
            }
            if result.changedFiles > 0 {
                let label = result.onlyDocumentation ? L10n.tr("Offene Änderungen · \(result.changedFiles) (nur Dokumentation)")
                    : L10n.tr("Offene Änderungen · \(result.changedFiles)")
                Label(label, systemImage: "pencil")
            }
        }
        .font(.callout)
        .foregroundStyle(.secondary)
        if expanded {
            Divider()
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 12) {
                    if let newer = result.newer, !newer.commits.isEmpty {
                        Text(L10n.tr("Nach dem lokalen Build")).font(.headline)
                        entries(newer, newer: true)
                        Divider()
                        Text(L10n.tr("Bis zum lokalen Build")).font(.headline)
                    }
                    entries(range, newer: false)
                    if pageError {
                        Text(L10n.tr("Weitere Commits konnten nicht geladen werden.")).foregroundStyle(.secondary)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.trailing, 10)
            }
            .frame(height: 340)
            .textSelection(.enabled)
        } else {
            if let newer = result.newer, let latest = newer.commits.first(where: { $0.kind == .app }) {
                Text(L10n.tr("Nach dem lokalen Build")).font(.headline)
                entry(latest)
                Divider()
            }
            if app.isEmpty {
                Text(count == 0 ? L10n.tr("Keine weiteren Commits.") : L10n.tr("Keine App-Dateien in diesen Commits geändert."))
            } else {
                ForEach(app.prefix(5)) { entry($0) }
            }
            if count > 0 || result.newer?.commits.isEmpty == false {
                Divider()
                Button(L10n.tr("Vollständigen Verlauf anzeigen")) { expanded = true }
                    .buttonStyle(.link).foregroundStyle(Color.accentColor)
            }
        }
    }

    @ViewBuilder private func entries(_ range: DashboardBuildHistory.Range, newer: Bool) -> some View {
        if range.commits.isEmpty { Text(L10n.tr("Keine weiteren Commits.")) }
        ForEach(range.commits) { entry($0) }
        if range.hasMore {
            Button(L10n.tr("Weitere Commits laden")) {
                loadingMore = true
                pageError = false
                Task {
                    defer { loadingMore = false }
                    do {
                        let next = try await range.next()
                        if newer { result?.newer = next } else { result?.changes = next }
                    } catch { pageError = true }
                }
            }
            .disabled(loadingMore)
        }
    }

    private func entry(_ commit: ProjectCommit) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            let format = Date.FormatStyle.dateTime.day().month(.abbreviated).locale(L10n.locale)
            Text(commit.date, format: expanded ? format.year() : format)
                .font(.caption).foregroundStyle(.secondary).frame(width: expanded ? 82 : 56, alignment: .leading)
            VStack(alignment: .leading, spacing: 3) {
                Text(verbatim: commit.subject.isEmpty ? String(commit.id.prefix(8)) : commit.subject)
                    .lineLimit(expanded ? nil : 2).fixedSize(horizontal: false, vertical: true)
                if expanded {
                    HStack {
                        Text(verbatim: String(commit.id.prefix(8))).monospaced()
                        switch commit.kind {
                        case .app: Text(L10n.tr("App-Dateien"))
                        case .documentation: Text(L10n.tr("Dokumentation"))
                        case .supporting: Text(L10n.tr("Projekt, Tests oder Store"))
                        }
                    }
                    .font(.caption).foregroundStyle(.secondary)
                }
            }
        }
    }
}
