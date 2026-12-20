import Foundation

enum SimulatorProblem: String, LocalizedError, Sendable {
    case ready, unselected, legacyUnknown, missingDevice, missingRuntime, incompatible, pinned, ambiguous
    case foreign, generic, transition, permission, offline, incomplete, deployment
    case changed, unconfirmed, registration, saveFailed, create, created, reuse, select

    var message: String {
        switch self {
        case .ready: L10n.tr("Dieser Projektsimulator ist verfügbar.")
        case .unselected: L10n.tr("Wähle einen Simulator für dieses Projekt.")
        case .legacyUnknown: L10n.tr("Die gespeicherte ID ist nicht verfügbar. Name oder Gerätetyp fehlen. Wähle das Projektgerät aus der Liste.")
        case .missingDevice: L10n.tr("Das gespeicherte Gerät fehlt.")
        case .missingRuntime: L10n.tr("Die bisherige Laufzeit ist nicht mehr verfügbar.")
        case .incompatible: L10n.tr("Keine stabile iOS-Laufzeit unterstützt Gerätetyp und Mindestversion. Prüfe die installierten Laufzeiten in Xcode.")
        case .pinned: L10n.tr("Die festgelegte Laufzeit ist nicht kompatibel oder fehlt. Installiere sie oder ändere die Bindung.")
        case .ambiguous: L10n.tr("Mehrere passende Geräte oder Laufzeiten gefunden. Wähle das Gerät anhand der Laufzeit und ID.")
        case .foreign: L10n.tr("Dieses Gerät ist einem anderen Projekt oder Profil zugeordnet. Wähle ein eigenes Gerät.")
        case .generic: L10n.tr("Für ein Standardgerät ist keine automatische Zuordnung möglich. Wähle einen eindeutig benannten Projektsimulator.")
        case .transition: L10n.tr("Der Gerätewechsel läuft noch. Aktualisiere die Liste nach Abschluss.")
        case .permission: L10n.tr("Der Zugriff auf die Projektdatei oder CoreSimulator wurde verweigert. Prüfe die Zugriffsrechte.")
        case .offline: L10n.tr("Das Simulatorinventar ist momentan nicht erreichbar. Versuche es erneut.")
        case .incomplete: L10n.tr("Das Simulatorinventar ist unvollständig. Aktualisiere die Geräteliste.")
        case .deployment: L10n.tr("Die Mindestversion des iOS-Ziels ist unklar. Prüfe das Build-Ziel und die Konfiguration.")
        case .changed: L10n.tr("Projekt oder Geräteauswahl hat sich geändert. Prüfe den aktuellen Stand.")
        case .unconfirmed: L10n.tr("Das neue Gerät konnte nicht bestätigt werden. Prüfe die Geräteliste vor einem weiteren Versuch.")
        case .registration: L10n.tr("Das Projekt oder Simulatorprofil ist nicht eindeutig registriert.")
        case .saveFailed: L10n.tr("Die Simulatorauswahl konnte nicht gespeichert werden.")
        case .create: L10n.tr("Bei der Reparatur wird ein neues Gerät ohne bisherige Testdaten angelegt.")
        case .created: L10n.tr("Das neue Projektgerät hat keine bisherigen Testdaten.")
        case .reuse: L10n.tr("Die Reparatur ordnet das passende Projektgerät wieder zu.")
        case .select: L10n.tr("Wähle ein verfügbares Gerät im Gerätemenü.")
        }
    }

    var errorDescription: String? { message }

    static func classify(_ error: Error) -> Self {
        if let known = error as? Self { return known }
        if error is DecodingError { return .registration }
        if error is CancellationError { return .changed }
        let ns = error as NSError
        if ns.domain == NSCocoaErrorDomain && [NSFileReadNoPermissionError, NSFileWriteNoPermissionError].contains(ns.code) ||
           ns.domain == NSPOSIXErrorDomain && [Int(EACCES), Int(EPERM)].contains(ns.code) { return .permission }
        if let process = error as? ProcessRunner.ProcessError, denied(process.stderr) { return .permission }
        return .offline
    }

    static func denied(_ detail: String) -> Bool {
        ["permission denied", "operation not permitted", "not authorized", "access denied", "keine berechtigung"]
            .contains { detail.localizedCaseInsensitiveContains($0) }
    }
}
