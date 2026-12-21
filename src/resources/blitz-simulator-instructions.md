## App-Tests und Screenshots

Für iOS- und iPadOS-Tests, UI-Prüfungen und Screenshots verwende automatisch
den eigenen Projektsimulator über Blitz-MCP. Lies den Skill
`blitz-project-simulator` unter `.agents/skills/` oder `.claude/skills/`.
Diese plattformspezifische Zuordnung hat Vorrang vor allgemeinen Gerätebeispielen
in älteren Blitz-Regeln.
Ordne den Arbeitsordner mit `project_list` über den aufgelösten Pfad zu.
Lies `simulator_project_status` mit dieser `projectId` und dem vereinbarten
`profileId` (Standard `primary`). Nutze für weitere Geräte ausschließlich
ausdrücklich registrierte Profile. Ein Duo, ein Standardtestgerät und
Screenshot-Geräte können im selben Projekt unterschiedliche Aufgaben haben.
`simulator_list_devices` mit denselben IDs dient der Diagnose. Ein laufendes
Gerät ist kein Beleg für die Projektzuordnung.

Jedes Projekt behält einen eigenen Hauptsimulator für parallele Tests.
Bei `diagnosis=unselected` ohne gespeicherte UDID richte ihn erst beim ersten
Test mit Gerätebedarf nach dem Skill ein. Prüfe zuerst vorhandene Geräte.
Verwende bei der Anlage im Device Hub den vereinbarten Projektnamen mit
Modell, etwa `Beispiel iPhone 18 Pro`. Nach Anlage oder Umbenennung speichere
genau diese UDID mit `simulator_select_device` und prüfe Namen und ID erneut
in Blitz und Xcode. Keine fremden oder allgemeinen Geräte umwidmen.

Nutze zum Start `simulator_start`, zur beauftragten Reparatur ohne Start
`simulator_repair`. Bei `create` entsteht ein Gerät ohne bisherige Testdaten.
Bei unklarer Zuordnung oder unbekannter alter UDID zuerst die konkrete Wahl
klären. Keine Ersatzgeräte aus dem App-Titel ableiten, keine Simulatoren
löschen oder zurücksetzen. Prüfe Projekt und Profil erneut und verwende die
bestätigte `udid` für den Test-Wrapper des Projekts.

Übergib dieselbe UDID als Testdestination und bei jeder Aktion an
`blitz-iphone`, auch bei `launch_app`, `describe_screen` und `get_screenshot`.
Für Demo- und Testmodi übergib die im Projekt belegten Startargumente mit
`launch_app` als `launchArguments`, etwa `["--demo"]`. Dadurch startet die App
auf dem gewählten Simulator neu. Prüfe den sichtbaren Modus vor der Aufnahme.

Die Faltstellung eines iPhone Duo setzt du über `blitz_macos.simulator_set_pose`
für das aktive Projekt und dessen ausgewählte UDID.
Für die Aufnahme hat `blitz-project-simulator` Vorrang vor `asc-shots-pipeline`.
Speichere das native PNG. Für Rahmung und Nachbearbeitung kann es an
`asc-shots-pipeline` übergeben werden. Lass parallel laufende Projekte und
deren Geräte in Ruhe. Native macOS-Ziele laufen auf dem
Mac. Bei mehreren Plattformen gilt die zum Auftrag gehörende Destination.
