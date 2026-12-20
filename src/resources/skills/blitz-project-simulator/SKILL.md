---
name: blitz-project-simulator
description: Run simulator tests, inspect iOS or iPadOS app UI, and capture screenshots for a Blitz Neo project on its own device. Use for requests such as “App testen”, “UI prüfen” or “Screenshots erstellen”, including iPhone Duo.
---

# Tests und Screenshots auf dem Projektsimulator

Wähle das zum Auftrag gehörende App-Target. Native macOS-Tests und Bildschirmfotos laufen auf dem Mac. Tests ohne Gerätedestination können den üblichen Projekt-Testbefehl verwenden.

## Projektsimulator ermitteln

1. Gleiche die Projektwurzel mit dem aufgelösten Pfad aus `blitz_macos.project_list` ab. Blitz registriert importierte Projekte häufig über einen Symlink. Prüfe bei separaten Git-Worktrees die Zugehörigkeit über Git und baue den beauftragten Checkout. Wenn zwei Chats dasselbe Projektgerät verwenden, koordiniere die Nutzung vor einem neuen App-Start oder Testlauf.
2. Lies die vereinbarte Gerätezuordnung in den Projektanweisungen. Rufe `blitz_macos.simulator_project_status` mit der ermittelten `projectId` auf. Die Standardauswahl heißt `primary`. Verwende für abweichende Testgeräte und Screenshots nur das vereinbarte, in `registeredProfiles` aufgeführte `profileId`. Ein Projekt kann etwa ein Duo als Hauptgerät und ein anderes iPhone für Standardtests haben. Wechsle dafür das sichtbare Blitz-Projekt nicht.
3. `simulator_list_devices` mit derselben `projectId` und `profileId` zeigt verwendbare Geräte. Für die reine Prüfung genügen diese beiden Leseaufrufe. Die alte `savedUDID`, eine `candidateUDID`, ein ähnlich klingender Name oder der Zustand `Booted` sind keine bestätigte Auswahl.
4. Bei einem beauftragten Start verwende `simulator_start` mit genau diesem Projekt und Profil. Für eine beauftragte Reparatur ohne Start verwende `simulator_repair`. Beide können bei `proposedAction` gleich `create` ein neues Gerät ohne bisherige Testdaten anlegen. Weise darauf hin. Bei `reuse` wird die eindeutige Zuordnung wiederhergestellt. Prüfe danach `projectId`, `profileId`, `proposedAction` gleich `none` und die bestätigte `udid`. Verwende nur diese ID. Keine parallele Anlage per Shell, kein Löschen oder Zurücksetzen.
5. Bei `retry` kläre die Diagnose und prüfe erneut lesend. Bei `select` kläre die konkrete Wahl anhand von Typ, exaktem Namen, Laufzeit und UDID. Erfinde bei verschwundener alter ID keine Identität aus dem App-Titel. Eine ausdrückliche Auswahl mit `simulator_select_device` erfordert `projectId` und `udid` und startet das Gerät nicht. Ein zusätzliches vereinbartes Profil registrierst du mit eigener `profileId` und `purpose` (`standard`, `duo` oder `screenshot`). `pinnedRuntime` nur auf ausdrücklichen Wunsch setzen oder lösen. Fremde Profil- und Archivdateien unverändert lassen.

## Testen und aufnehmen

- Führe den projektspezifischen Testwrapper mit seiner dokumentierten UDID-Option aus oder prüfe, dass sein eigener Resolver genau diese UDID liefert. Für direkte Xcode-Tests verwende `-destination "platform=iOS Simulator,id=$UDID"`. Wenn eine UI-Prüfung denselben Bildschirminhalt wie MCP beobachten muss, unterbinde dafür Xcode-Testklone. Simulator-Builds lassen sich mit `xcrun simctl install "$UDID" <Pfad-zur-Simulator-App>` installieren.
- Übergib `udid` bei **jedem** Aufruf von `blitz-iphone`. Starte den installierten Build mit `launch_app` und seiner exakten `bundleId`.
- Für einen Demo- oder Testmodus prüfe die unterstützten Startargumente im Projekt. Übergib sie auf dem Projektsimulator als `launchArguments` an `launch_app`, etwa `["--demo"]`. Jeder Eintrag ist ein einzelnes Argument, auch bei Leerzeichen. Das startet die ausgewählte App neu. Mit `[]` startest du sie wieder ohne Argumente. Lass das Feld weg, um eine laufende App in den Vordergrund zu holen. Startargumente sind nur auf Simulatoren mit expliziter UDID verfügbar.
- Prüfe den sichtbaren Modus mit `describe_screen` oder `scan_ui`, bediene die App mit `device_action` oder `device_actions` und kontrolliere das Ergebnis. Berichte Testergebnis und beobachteten UI-Zustand getrennt.
- `get_screenshot` liefert im Textteil den Pfad zum nativen PNG. Kopiere dieses Original an den vorgesehenen Projekt- oder Ausgabeort und prüfe Motiv, Ausrichtung und Pixelmaße. Das eingebettete Bild ist eine Vorschau in Touch-Koordinaten. Ein Auftrag für Screenshots allein endet bei den lokalen Bildern.

## Faltstellung auf dem iPhone Duo

Rufe `blitz_macos.simulator_set_pose` mit `projectId`, der geprüften `udid` und `pose` (`closed`, `partiallyOpen`, `open`) auf. Blitz prüft, dass dies das aktive Projekt und sein ausgewählter, laufender Duo-Simulator ist. Bei abweichender Zuordnung kläre zuerst, welches Projekt oder Gerät gemeint ist.

Blitz verwendet bevorzugt die lokal verfügbare Scharniersteuerung von AXe für genau diese UDID. Diese benötigt keine Bedienungshilfen-Freigabe für Blitz. Fehlt ein kompatibles AXe, verwendet Blitz die Faltsteuerung im Xcode Device Hub. Für diesen Weg braucht Blitz Neo die Freigabe unter „Systemeinstellungen → Datenschutz & Sicherheit → Bedienungshilfen“.

Bei `confirmed: true` enthält die AXe-Antwort den vom Simulator gemessenen Winkel (`degrees`) und das aktive Display (`activeDisplay`). Bei `backend: deviceHub` und `confirmed: false` wurde der Wechsel angefordert. Prüfe das sichtbare Ergebnis, bevor du die neue Stellung meldest oder weitere Eingaben sendest. Für einen Screenshot des Außen- oder Innendisplays übergib bei `get_screenshot` zusätzlich `display: outer` bzw. `display: inner`. Bei einer über AXe bestätigten Aufnahme nennt `structuredContent.display` die Rolle, Display-ID, Display-UUID und Simulator-UDID des aufgenommenen Panels. Das gilt auch in Buchstellung, wenn das App-Fenster nur einen Teil des Displays ausfüllt.
