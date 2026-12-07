# Lebendige Straßen (FS25_LivingRoads)

![Lebendige Straßen – KI-Verkehr für den Landwirtschafts-Simulator 25](docs/bilder/banner.png)

Script-Mod für den Landwirtschafts-Simulator 25 (en „Living Roads“, fr „Routes Vivantes“). Die Nachbarn fahren mit
ihren Traktoren, teils mit Anbaugerät, über das KI-Straßennetz der Karte, halten an Wegpunkten, stellen sich eine Weile
ab und fahren weiter. Die Mod läuft im Einzelspieler, im Multiplayer und auf dem Dedicated Server. Die Karte muss ein
KI-Straßennetz mitbringen (siehe unten).

- Autor: OGW
- modDesc-Version: `1.0.1.1` (`descVersion` 113)
- Interner Stand: `NachbarFelderManager.BUILD = 198`, im Log als `LivingRoads: loadMap auf SERVER (Build 198)`
- Update von der alten ZIP `FS25_NachbarFelder.zip`: die alte ZIP aus dem Mods-Ordner entfernen.
  Liegen beide ZIPs gleichzeitig dort, startet „Lebendige Straßen" nicht und meldet das im Spiel
  und im Log (Zeile mit `WARNUNG - die alte Mod-ZIP`). Wegpunkte und Einstellungen werden beim
  ersten Start automatisch aus dem alten `modSettings`-Ordner übernommen.
- Worauf beim Umstieg von Build 182 zu achten ist, steht in [docs/UPDATE.md](docs/UPDATE.md):
  kein neuer Spielstand nötig, aber beim ersten Start fliegen die Verkehrsfahrzeuge der letzten
  Sitzung raus, und für Serverbetreiber gibt es `fahrerfigurenAufServer = auto`. Der Text hängt
  der Release-Workflow an die Release-Notizen.

Maßgeblich ist die Build-Nummer, nicht die modDesc-Version.

Bis Build 178 hieß die Mod technisch `FS25_NachbarFelder`. Dateien aus `modSettings/FS25_NachbarFelder/` werden
weiter gelesen, solange es im neuen Ordner noch keine gibt (siehe unten).

## Voraussetzung: KI-Straßennetz der Karte

Die Fahrziele kommen aus den **KI-Straßen-Splines** der Karte — Splines unter einem Knoten mit
`onCreate` = `AISystem.onCreateAIRoadSpline`, die auf dem Server in
`g_currentMission.aiSystem.roadSplines` landen. `buildRoadSamples` tastet sie alle 4 m ab und legt
die Stützpunkte in einem 32-m-Raster ab; `buildRoadWaypointList` dünnt daraus bis zu 150 Fahrziele
mit 200 m Mindestabstand aus.

Vier Dinge hängen daran: die Fahrziele, der Ladeplatz an der Straße (`setzeLadepositionStrasse`),
das Längsparken an Wegpunkten (`getRoadHeadingAt`) und der Ausweichplatz für festsitzende oder
schlafende Fahrzeuge (`getNearestRoadPoint`, `getRoadPointInRichtung`).

**Ohne KI-Splines** liefert `buildRoadSamples` false. Die Mod bricht nicht ab: Fahrzeuge laden dann
auf den Shop-Spawnplätzen, und als Ziele bleiben allein die selbst gesetzten Wegpunkte. Sind auch
keine gesetzt, fährt niemand.

**Einbahnen zählen.** KI-Splines gelten nur in Spline-Richtung; Gegenverkehr ist eine zweite Spline
daneben, oft mit „R" am Namen. Die KI fährt nur vorwärts und lehnt ein Ziel gegen die Fahrtrichtung
mit `AIMessageErrorNotReachable` ab. Deshalb sucht `getRoadPointInRichtung` die Spur, deren Richtung
höchstens 60° von der Wunschrichtung abweicht, und dreht nie um 180°.

**Offene Spline-Enden** (`Error: Traffic system road spline '<name>' dead-end found`) betreffen das
**Verkehrssystem** der Karte, nicht diese Mod. `trafficSystem` wird hier nur angefasst, um die
eigenen Fahrzeuge an- und abzumelden, damit die Autos für sie bremsen.

Prüfen lässt sich das Netz an zwei Zeilen im Log beim Start:

```
LivingRoads: [TRAFFIC] Strassenrichtung: <n> KI-Splines, <m> Stuetzpunkte - <x> von <y> Wegpunkten parken laengs zur Strasse
LivingRoads: [TRAFFIC] <k> Fahrziele aus dem KI-Strassennetz erzeugt (Mindestabstand 200 m)
```

Steht dort `0 KI-Splines`, hat die Karte keines.

## Bauen

```bash
py build.py
```

`build.py` packt seine feste Dateiliste zu `FS25_LivingRoads.zip` im Quellordner. Neue Dateien müssen dort in
`DATEIEN` eingetragen werden. Die ZIP wird nicht in den Mods-Ordner kopiert, das geschieht von Hand. Den Ordner selbst
nicht zippen: `modDesc.xml` muss in der ZIP ganz oben liegen. Den Dateinamen der ZIP nicht ändern, das Spiel nimmt ihn
als Mod-Namen.

### Release auf GitHub

`.github/workflows/release.yml` baut die ZIP und legt ein Release mit dem Tag `build<N>` an
(N = `NachbarFelderManager.BUILD`). Der Workflow läuft bei jedem Push auf `main`, bei einem gepushten Tag `build<N>`
und von Hand über **Actions → Release → Run workflow**. Gibt es das Release zur Build-Nummer schon, passiert nichts.

## Aufbau

| Datei | Inhalt |
|---|---|
| `NachbarFelder.lua` | Einstieg aus `extraSourceFiles`, lädt die übrigen Dateien, Netzwerk-Events, Tasten |
| `NachbarFelderManager.lua` | Spawn, Verkehr, Wegpunkte, Server-Konfiguration, Konsolenbefehle |
| `NachbarFelderWorker.lua` | Ende einer Fahrt auswerten (angekommen, nicht erreichbar, festgefahren) |
| `NachbarFelderSettingsPage.lua` | Einstellungen im ESC-Menü |
| `NachbarFelderWaypointPage.lua` | Reiter „Wegpunkte“ im ESC-Menü |
| `NachbarFelderWaypointDialog.lua`, `NachbarFelderUIHelper.lua` | Dialog und GUI-Hilfsfunktionen |
| `gui/` | GUI-Layouts und Profile |
| `help/` | Ingame-Hilfe mit Bildern; die Texte stehen im `l10n`-Block der `modDesc.xml` |
| `tools/` | Hilfsskripte, nicht Teil der ZIP (`hilfebilder.py` erzeugt die Bilder der Hilfe) |
| `docs/PROJEKTSTAND.md` | Arbeitsstand und Änderungen je Build |
| `docs/UPDATE.md` | Was beim Umstieg von der Vorgängerfassung gilt; wird an die Release-Notizen gehängt |
| `docs/MODHUB_REGELN.md` | Was GIANTS bei der ModHub-Prüfung beanstandet |

## Bedienung

| Taste (Standard) | Wirkung |
|---|---|
| `Strg+Alt+L` | Alle Nachbar-Fahrzeuge entfernen (nur Admin) |
| `Strg+Alt+O` | Wegpunkt an der eigenen Position setzen |
| `Strg+Alt+U` | Zuletzt gesetzten Wegpunkt entfernen |
| `Strg+Alt+C` | Wegpunkte nacheinander anzeigen |

Die Tasten lassen sich unter Einstellungen → Steuerung ändern. Einstellungen gibt es unter ESC → Einstellungen im
Abschnitt „Lebendige Straßen“, Wegpunkte und Spawnpunkte im Reiter **Wegpunkte**, eine Kurzanleitung unter
ESC → Hilfe → „Lebendige Straßen“.

Am zuverlässigsten starten die Fahrzeuge von einem eigenen Spawnpunkt. Er wird am besten im Traktor auf der rechten
Spur gesetzt, mit der Front in Fahrtrichtung. Ohne Spawnpunkt sucht die Mod selbst einen freien Platz an einer
KI-Straße.

Wegpunkt-Typen: 0 Normal, 1 Kurz, 2 Lang, 3 Durchfahrt, 4 Spawnpunkt.

### Konsolenbefehle

| Befehl | Wirkung |
|---|---|
| `nachbarFelderTimer` | Zeit bis zum nächsten Spawn |
| `nachbarFelderEntfernen` | Alle Nachbar-Fahrzeuge entfernen |
| `nachbarFelderTrafficStop` / `nachbarFelderTrafficStart` | Verkehr anhalten bzw. wieder zulassen |

### Spielverkehr

Die Autos des Spielverkehrs bremsen nur für Objekte, die bei ihnen angemeldet sind. Die Mod meldet ihre Traktoren und
Geräte beim Losfahren an und beim Abstellen, Löschen und Spielende wieder ab. Abschalten lässt sich das in der
Server-Konfiguration mit `spielverkehrAnmelden` = `false`. Auf Minimap und Karte haben die Nachbar-Fahrzeuge kein
Helfer-Symbol.

## Einstellungen und Daten

Im Profil unter `modSettings/FS25_LivingRoads/`:

- `NachbarFelderServerConfig.xml`: Server-Einstellungen (Verkehrsdichte, Fahrzeugkategorien, Spawn-Abstände,
  `aufraeumenMinTage`, `logLevel` 1 oder 2)
- `NachbarFelderWaypoints_<KartenId>.xml`: Wegpunkte je Karte
- `NachbarFelderLadeplaetze_<KartenId>.xml`: Ladeplätze an der KI-Straße, an denen Fahrzeuge nicht wegkamen. Sie
  werden auf dieser Karte nicht mehr benutzt; zum Freigeben die Datei löschen.
- `NachbarFelderClient.xml`, `NachbarFelderSetting.xml`: Anzeige- und Menüeinstellungen

Fehlt eine dieser Dateien, liest die Mod sie aus dem alten Ordner `modSettings/FS25_NachbarFelder/`. Gespeichert wird
immer im neuen Ordner. Die Server-Konfiguration schreibt die Mod nie selbst; wer sie angepasst hat, verschiebt sie am
besten von Hand in den neuen Ordner.

## Fehler melden

Fehler und Vorschläge bitte über **Issues** melden, dort gibt es Vorlagen für beides. Hilfreich sind:

- die Build-Nummer aus dem Log (`LivingRoads: loadMap auf SERVER (Build …)`),
- die Karte und ob Einzelspieler, eigener Host oder Dedicated Server,
- die Log-Zeilen rund um das Problem, also alles, was mit `LivingRoads:` beginnt.

Das Log liegt unter `%USERPROFILE%\Documents\My Games\FarmingSimulator2025\log.txt`, beim Dedicated Server im Profil
des Servers. **Bitte vor dem Einfügen persönliche Daten entfernen**: Logs enthalten Benutzernamen, Pfade und im
Multiplayer auch Spielernamen.

Ohne Debug-Log schreibt die Mod nur Warnungen, Fehler und die Startzeile ins Log. Für die Fehlersuche unter
ESC → Einstellungen → Lebendige Straßen → **Debug-Log** einschalten (Admin, gilt für Server und alle Spieler) oder
`logLevel` = `2` in der Server-Konfiguration setzen.

## Discord

Fragen, Fehler und Ideen zur Mod am besten auf unserem Discord-Server
"Furchenpfuscher": https://discord.gg/vsAhgaf43w

## Lizenz und Nutzung

Alle Rechte liegen beim Autor. Die Mod darf gespielt und der Code gelesen werden. Weiterverbreitung, auch verändert oder
als Teil einer Sammlung, bitte vorher absprechen.

## Hinweise für die Weiterarbeit

- Vor jeder Auslieferung die Lua-Syntax prüfen (Strukturcheck und vollständiger Parse), kein `pcall`.
- Textdateien sind UTF-8. Nicht mit PowerShell `Get-Content`/`Set-Content` bearbeiten, das zerstört die Umlaute.
- Die KI fährt nicht entlang der Straßen-Splines, sondern über den Navigations-Agenten der Engine (`AIDrivable`).
  `AIMessageErrorNotReachable` kommt von dort.
- KI-Straßen sind Einbahnen; der Gegenverkehr läuft über die Zwillings-Spline mit „R“ im Namen. Fahrzeug oder Ziel nie
  um 180 Grad gegen die Spline drehen.
