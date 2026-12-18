import SwiftUI

/// Uses a fresh read of the expanded purchase. Editing the product form never changes its sale status.
struct IAPSalePanel: View {
    let asc: ASCManager
    let iap: ASCInAppPurchase
    @State private var snapshot: IAPSaleSnapshot?
    @State private var loading = false
    @State private var errorText: String?
    @State private var confirmation: IAPSaleSnapshot?

    private var target: IAPSaleTarget? {
        guard let app = asc.app, let account = DashboardSummaryStore.accountKey(for: asc.credentials),
              let productID = iap.attributes.productId else { return nil }
        return IAPSaleTarget(accountKey: account, appID: app.id, bundleID: app.bundleId,
                             iapID: iap.id, productID: productID)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text(L10n.tr("Verkaufsgebiete")).font(.subheadline.weight(.semibold))
                if loading {
                    ProgressView().controlSize(.small)
                } else {
                    Button { Task { await load() } } label: { Image(systemName: "arrow.clockwise") }
                        .buttonStyle(.borderless)
                        .accessibilityLabel(L10n.tr("Verkaufsgebiete aktualisieren"))
                }
            }
            if let errorText {
                Text(errorText).font(.callout).foregroundStyle(.secondary).textSelection(.enabled)
            } else if let snapshot, target == snapshot.target {
                IAPSaleSummary(snapshot: snapshot) { confirmation = snapshot }
                    .disabled(loading)
            }
        }
        .task(id: target) { await load() }
        .alert(confirmation?.action == .resume ? L10n.tr("Verkauf fortsetzen?") : L10n.tr("Verkauf pausieren?"),
               isPresented: Binding(get: { confirmation != nil }, set: { if !$0 { confirmation = nil } }),
               presenting: confirmation) { selected in
            if selected.action == .pause {
                Button(L10n.tr("Verkauf pausieren"), role: .destructive) { Task { await load(changing: selected) } }
            } else {
                Button(L10n.tr("Verkauf fortsetzen")) { Task { await load(changing: selected) } }
            }
            Button(L10n.tr("Abbrechen"), role: .cancel) {}
        } message: { selected in
            Text(selected.action == .pause
                 ? L10n.tr("„\(selected.target.productID)“ auf allen Plattformen dieser App aus dem Verkauf nehmen? Die bisherigen Länder werden auf diesem Mac gesichert. Prüfe vorher die Ankündigung und beende laufende Werbeaktionen.")
                 : L10n.tr("Für „\(selected.target.productID)“ auf allen Plattformen dieser App die angezeigte Länderauswahl und die Einstellung für neue Länder wiederherstellen?"))
        }
    }

    @MainActor private func load(changing selected: IAPSaleSnapshot? = nil) async {
        guard let target, let credentials = asc.credentials, selected == nil || selected?.target == target else {
            snapshot = nil
            errorText = ReleaseWorkflowError.identityChanged.localizedDescription
            return
        }
        let revision = asc.projectRevision
        let activation = asc.credentialActivationRevision
        let platform = asc.releasePlatform?.ascPlatformValue
        let check: () async throws -> Void = { [weak asc] in
            try await MainActor.run {
                guard let asc, asc.projectRevision == revision, asc.credentialActivationRevision == activation,
                      DashboardSummaryStore.accountKey(for: asc.credentials) == target.accountKey,
                      asc.app?.id == target.appID, asc.app?.bundleId == target.bundleID,
                      asc.inAppPurchases.contains(where: { $0.id == target.iapID && $0.attributes.productId == target.productID })
                else { throw ReleaseWorkflowError.identityChanged }
            }
        }
        loading = true
        errorText = nil
        defer { if self.target == target { loading = false } }
        let api = ReleaseWorkflowASCAdapter(credentials: credentials, validateContext: check)
        let service = IAPSaleService(api: api)
        do {
            let result: IAPSaleSnapshot
            if let selected {
                guard let action = selected.action, let platform else { throw ReleaseWorkflowError.invalidTarget }
                result = try await service.change(action, target: target, digest: selected.digest, platform: platform)
            } else {
                result = try await service.read(target)
            }
            try await check()
            guard self.target == target else { return }
            snapshot = result
            if let index = asc.inAppPurchases.firstIndex(where: { $0.id == target.iapID }) {
                let old = asc.inAppPurchases[index].attributes
                if old.state != result.productState {
                    asc.inAppPurchases[index] = .init(id: target.iapID, attributes: .init(
                        name: old.name, productId: old.productId, inAppPurchaseType: old.inAppPurchaseType,
                        state: result.productState, reviewNote: old.reviewNote))
                }
            }
        } catch {
            guard self.target == target else { return }
            snapshot = nil
            errorText = error.localizedDescription
        }
    }
}

struct IAPSaleSummary: View {
    let snapshot: IAPSaleSnapshot
    let onChange: () -> Void
    @State private var expanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let settings = snapshot.current {
                BlitzFlowLayout(horizontalSpacing: 12, verticalSpacing: 5) {
                    if settings == .offSale {
                        Label(L10n.tr("Vom Verkauf ausgenommen"), systemImage: "pause.circle")
                    } else {
                        Text(L10n.tr("Ausgewählte Länder und Regionen: \(settings.territoryCodes.count)"))
                    }
                    if let action = snapshot.action {
                        Button(action == .pause ? L10n.tr("Verkauf pausieren") : L10n.tr("Verkauf fortsetzen"),
                               action: onChange).controlSize(.small)
                    }
                }
                if settings == .offSale && snapshot.restore == nil {
                    Text(L10n.tr("Auf diesem Mac ist keine frühere Länderauswahl für diesen Kauf gespeichert."))
                        .font(.caption).foregroundStyle(.secondary)
                } else {
                    let selection = snapshot.restore ?? settings
                    DisclosureGroup(isExpanded: $expanded) {
                        Text(selection.territoryCodes.joined(separator: ", "))
                            .font(.caption).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                    } label: {
                        Text(snapshot.restore == nil ? L10n.tr("Länderauswahl anzeigen") :
                                L10n.tr("Gesicherte Länder und Regionen: \(selection.territoryCodes.count)"))
                    }
                    Text(selection.availableInNewTerritories ? L10n.tr("Neue Länder automatisch einschließen") :
                            L10n.tr("Neue Länder nicht automatisch einschließen"))
                        .font(.caption).foregroundStyle(.secondary)
                }
                if snapshot.action == nil && (snapshot.restore != nil || settings != .offSale) {
                    Text(L10n.tr("Der aktuelle Produktstatus erlaubt hier keine Änderung."))
                        .font(.caption).foregroundStyle(.secondary)
                }
            } else {
                Text(L10n.tr("Keine bestätigte Länderauswahl bei Apple.")).foregroundStyle(.secondary)
            }
        }
        .font(.callout)
    }
}
