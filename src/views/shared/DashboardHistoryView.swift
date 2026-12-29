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
    @State private var preview: DashboardBuildHistory.Result?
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
                // Resolve before showing anything. Unknown ranges leave the
                // ordinary row help in place. A click can explain why.
                guard !Task.isCancelled, hovering, !presented,
                      let value = try? await request.load(), value.showsPreview,
                      !Task.isCancelled, hovering, !presented else { return }
                preview = value
                presented = true
            } else if !inside {
                try? await Task.sleep(for: .milliseconds(350))
                if !Task.isCancelled && !expanded && !hovering && !inside { presented = false }
            }
        }
        .onChange(of: presented) { _, visible in
            if !visible {
                expanded = false
                inside = false
                preview = nil
            }
        }
        .popover(isPresented: $presented, arrowEdge: .bottom) {
            DashboardHistoryView(request: request, expanded: $expanded, result: preview)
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

    private var isBeta: Bool { request.source == .testFlight }

    private var title: String {
        switch result {
        case .storeAhead:
            return isBeta ? L10n.tr("Neuerer Stand in TestFlight") : L10n.tr("Neuerer Stand bei Apple")
        case .changes where isBeta:
            return L10n.tr("Seit TestFlight-Build \(request.store.buildNumber ?? "—")")
        case .changes:
            return L10n.tr("Seit der Einreichung von Build \(request.store.buildNumber ?? "—")")
        default:
            return L10n.tr("Versionsvergleich")
        }
    }

    @ViewBuilder private func content(_ value: DashboardBuildHistory.Result) -> some View {
        switch value {
        case .storeAhead:
            let apple = request.store
            let local = request.local
            let submittedVersion = "\(apple.version) (\(apple.buildNumber ?? "—"))"
            let localVersion = "\(local.version) (\(local.buildNumber ?? "—"))"
            Text(isBeta ? L10n.tr("TestFlight \(submittedVersion) · Lokal \(localVersion)")
                        : L10n.tr("Eingereicht \(submittedVersion) · Lokal \(localVersion)"))
                .foregroundStyle(.secondary)
        case .unavailable:
            Text(isBeta ? L10n.tr("Der TestFlight-Build lässt sich keinem lokalen Commit sicher zuordnen.")
                        : L10n.tr("Der eingereichte Build lässt sich keinem lokalen Commit sicher zuordnen."))
                .foregroundStyle(.secondary)
        case let .changes(range):
            if range.commits.isEmpty {
                Text(isBeta ? L10n.tr("Keine neuen Commits seit diesem TestFlight-Build.")
                            : L10n.tr("Keine neuen Commits seit dieser Einreichung.")).foregroundStyle(.secondary)
            } else {
                changes(range)
            }
        }
    }

    @ViewBuilder private func changes(_ range: DashboardBuildHistory.Range) -> some View {
        let app = range.commits.filter { $0.kind == .app }
        let count = range.commits.count
        let total = String(count) + (range.hasMore ? "+" : "")
        Text(count == 1 ? L10n.tr("1 Commit") : L10n.tr("\(total) Commits · \(app.count) mit App-Dateien"))
            .font(.callout).foregroundStyle(.secondary)
        if expanded {
            Divider()
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 12) {
                    ForEach(range.commits) { entry($0) }
                    if range.hasMore { loadMore(range) }
                    if pageError {
                        Text(L10n.tr("Weitere Commits konnten nicht geladen werden.")).foregroundStyle(.secondary)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.trailing, 10)
            }
            .frame(height: min(340, CGFloat(count) * 90))
            .textSelection(.enabled)
        } else {
            if app.isEmpty {
                Text(L10n.tr("Keine App-Dateien in diesen Commits geändert."))
            } else {
                ForEach(app.prefix(5)) { entry($0) }
            }
            Divider()
            Button(L10n.tr("Neue Commits im Detail")) { expanded = true }
                .buttonStyle(.link).foregroundStyle(Color.accentColor)
        }
    }

    private func loadMore(_ range: DashboardBuildHistory.Range) -> some View {
        Button(L10n.tr("Weitere Commits laden")) {
            loadingMore = true
            pageError = false
            Task {
                defer { loadingMore = false }
                do {
                    result = .changes(try await range.next())
                } catch { pageError = true }
            }
        }
        .disabled(loadingMore)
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
