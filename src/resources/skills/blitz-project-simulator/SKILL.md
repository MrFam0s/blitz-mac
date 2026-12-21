---
name: blitz-project-simulator
description: Set up and name a dedicated Blitz Neo project simulator in Xcode Device Hub, run iOS or iPadOS tests, inspect the UI and capture screenshots, including iPhone Duo.
---

# Tests und Screenshots auf dem Projektsimulator

Wähle das zum Auftrag gehörende App-Target. Native macOS-Tests und Bildschirmfotos laufen auf dem Mac. Tests ohne Gerätedestination können den üblichen Projekt-Testbefehl verwenden.

## Projektsimulator ermitteln

1. Gleiche die Projektwurzel mit dem aufgelösten Pfad aus `blitz_macos.project_list` ab. Blitz registriert importierte Projekte häufig über einen Symlink. Prüfe bei separaten Git-Worktrees die Zugehörigkeit über Git und baue den beauftragten Checkout. Wenn zwei Chats dasselbe Projektgerät verwenden, koordiniere die Nutzung vor einem neuen App-Start oder Testlauf.
2. Lies die vereinbarte Gerätezuordnung in den Projektanweisungen. Rufe `blitz_macos.simulator_project_status` mit der ermittelten `projectId` auf. Die Standardauswahl heißt `primary`. Verwende für abweichende Testgeräte und Screenshots nur das vereinbarte, in `registeredProfiles` aufgeführte `profileId`. Ein Projekt kann etwa ein Duo als Hauptgerät und ein anderes iPhone für Standardtests haben. Wechsle dafür das sichtbare Blitz-Projekt nicht.
3. `simulator_list_devices` mit derselben `projectId` und `profileId` zeigt verwendbare Geräte. Für die reine Prüfung genügen diese beiden Leseaufrufe. Die alte `savedUDID`, eine `candidateUDID`, ein ähnlich klingender Name oder der Zustand `Booted` sind keine bestätigte Auswahl.
4. Bei `diagnosis=unselected` und `proposedAction=select` ohne `savedUDID` gilt die Ersteinrichtung unten. Bei anderen Gründen für `select` kläre die konkrete Wahl anhand von Typ, exaktem Namen, Laufzeit und UDID. Erfinde bei verschwundener alter ID keine Identität aus dem App-Titel. Bei `retry` kläre die Diagnose und prüfe erneut lesend.
5. Für einen beauftragten Start verwende `simulator_start`, für eine Reparatur ohne Start `simulator_repair`. Bei `reuse` ordnet Blitz das eindeutige Gerät wieder zu. Bei `create` legt Blitz ein leeres Ersatzgerät unter dem gespeicherten Namen an. Weise auf den leeren Teststand hin. Keine parallele Anlage per Shell, kein Löschen oder Zurücksetzen. Prüfe danach Projekt, Profil, Namen, `proposedAction=none` und die bestätigte `udid`.

## Eigene Geräte im Device Hub

- **Ersteinrichtung beim ersten Test mit Gerätebedarf.** Jedes Projekt behält einen eigenen Hauptsimulator. Beim Import oder bei einer Bestandsprüfung bleibt das Inventar unverändert. Verwende den projektspezifisch vereinbarten Gerätenamen, sonst `<Projekt> <Modell>`, etwa `Beispiel iPhone 18 Pro`. Für Zusatzprofile ergänze den Zweck, etwa `Beispiel Store iPad Pro 13-inch (M5)`. Verwende den Namen direkt in Xcode Device Hub. Die Profilbezeichnung in Blitz allein genügt nicht.
- **Vor der Anlage** prüfe mit `xcrun simctl list -j` das vollständige Inventar und mit Blitz die Zuordnung. Verwende ein bestehendes, eindeutig belegtes Projektgerät weiter. Kläre widersprüchliche Zuordnungen oder Namenskonflikte. Übernimm kein Standardgerät, fremdes Gerät oder Gerät eines anderen Profils. Prüfe Mindestversion, vereinbartes Modell und unterstützte stabile iOS-Laufzeit. Beachte vorhandene Testskripte und ihre Gerätewahl.
- **Nur bei fehlendem Gerät** prüfe Projektstatus und freien Namen direkt vor der Erstanlage nochmals. Nutze die exakten Typ- und Laufzeit-IDs aus dem Inventar. Lege das Gerät einmal mit `xcrun simctl create "$NAME" "$DEVICE_TYPE_ID" "$RUNTIME_ID"` an. Prüfe die zurückgegebene UDID mit Name, Typ und Laufzeit im Inventar. Bei unklarem Ergebnis oder einer zwischenzeitlichen Auswahl halte an und prüfe erneut lesend.
- **Speichern und nachprüfen.** Binde genau dieses Gerät über `simulator_select_device` mit `projectId`, `profileId` und `udid` ohne Start. Für ein vereinbartes Zusatzprofil gib dessen eigene `profileId` und `purpose` (`standard`, `duo` oder `screenshot`) an. `pinnedRuntime` nur auf ausdrücklichen Wunsch ändern. Prüfe mit `simulator_project_status` erneut Projekt, Profil, `proposedAction=none`, `udid` und `name` gegen Xcode. Nach dem Start muss dieselbe UDID bestätigt bleiben. Übergib nur diese ID an Tests und MCP.
- **Namenskorrektur.** Bei einem beauftragten Umbenennen prüfe zuerst die exklusive Zuordnung, die bestätigte UDID und den freien Zielnamen. Nutze `xcrun simctl rename "$UDID" "$NAME"` nur für dieses Gerät. Zeigt Xcode bereits den richtigen Namen, entfällt das Umbenennen. Speichere den Namen über `simulator_select_device` mit derselben UDID und demselben Profil erneut. Prüfe auch `savedName`, sofern verfügbar. Bei einer Abweichung halte an. Bewahre laufende Tests, andere Geräte und Profile.

## Testen und aufnehmen

- Übergib die aktuell bestätigte UDID über die dokumentierte Option oder Umgebungsvariable des Testskripts. Prüfe bei automatischer Auswahl, dass das Skript genau diese ID liefert. Eine veraltete Standard-ID darf keinen anderen Simulator starten. Für direkte Xcode-Tests verwende `-destination "platform=iOS Simulator,id=$UDID"`. Wenn eine UI-Prüfung denselben Bildschirminhalt wie MCP beobachten muss, unterbinde dafür Xcode-Testklone. Simulator-Builds lassen sich mit `xcrun simctl install "$UDID" <Pfad-zur-Simulator-App>` installieren.
- Übergib `udid` bei **jedem** Aufruf von `blitz-iphone`. Starte den installierten Build mit `launch_app` und seiner exakten `bundleId`.
- Für einen Demo- oder Testmodus prüfe die unterstützten Startargumente im Projekt. Übergib sie auf dem Projektsimulator als `launchArguments` an `launch_app`, etwa `["--demo"]`. Jeder Eintrag ist ein einzelnes Argument, auch bei Leerzeichen. Das startet die ausgewählte App neu. Mit `[]` startest du sie wieder ohne Argumente. Lass das Feld weg, um eine laufende App in den Vordergrund zu holen. Startargumente sind nur auf Simulatoren mit expliziter UDID verfügbar.
- Prüfe den sichtbaren Modus mit `describe_screen` oder `scan_ui`, bediene die App mit `device_action` oder `device_actions` und kontrolliere das Ergebnis. Berichte Testergebnis und beobachteten UI-Zustand getrennt.
- `get_screenshot` liefert im Textteil den Pfad zum nativen PNG. Kopiere dieses Original an den vorgesehenen Projekt- oder Ausgabeort und prüfe Motiv, Ausrichtung und Pixelmaße. Das eingebettete Bild ist eine Vorschau in Touch-Koordinaten. Ein Auftrag für Screenshots allein endet bei den lokalen Bildern.

## Faltstellung auf dem iPhone Duo

Rufe `blitz_macos.simulator_set_pose` mit `projectId`, der geprüften `udid` und `pose` (`closed`, `partiallyOpen`, `open`) auf. Blitz prüft, dass dies das aktive Projekt und sein ausgewählter, laufender Duo-Simulator ist. Bei abweichender Zuordnung kläre zuerst, welches Projekt oder Gerät gemeint ist.

Blitz verwendet bevorzugt die lokal verfügbare Scharniersteuerung von AXe für genau diese UDID. Diese benötigt keine Bedienungshilfen-Freigabe für Blitz. Fehlt ein kompatibles AXe, verwendet Blitz die Faltsteuerung im Xcode Device Hub. Für diesen Weg braucht Blitz Neo die Freigabe unter „Systemeinstellungen → Datenschutz & Sicherheit → Bedienungshilfen“.

Bei `confirmed: true` enthält die AXe-Antwort den vom Simulator gemessenen Winkel (`degrees`) und das aktive Display (`activeDisplay`). Bei `backend: deviceHub` und `confirmed: false` wurde der Wechsel angefordert. Prüfe das sichtbare Ergebnis, bevor du die neue Stellung meldest oder weitere Eingaben sendest. Für einen Screenshot des Außen- oder Innendisplays übergib bei `get_screenshot` zusätzlich `display: outer` bzw. `display: inner`. Bei einer über AXe bestätigten Aufnahme nennt `structuredContent.display` die Rolle, Display-ID, Display-UUID und Simulator-UDID des aufgenommenen Panels. Das gilt auch in Buchstellung, wenn das App-Fenster nur einen Teil des Displays ausfüllt.
