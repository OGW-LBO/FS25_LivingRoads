# Lebendige Straßen (FS25_LivingRoads)

![Lebendige Straßen, KI-Verkehr für den Landwirtschafts-Simulator 25](docs/bilder/titelbild.jpg)

Script-Mod für den Landwirtschafts-Simulator 25 (en „Living Roads“, fr „Routes Vivantes“). Auf den Straßen der Karte
sind die Nachbarn mit ihren Traktoren unterwegs, oft mit Anhänger oder Anbaugerät. Sie fahren über das KI-Straßennetz
der Karte und haben dieselbe Fahrphysik wie die eigenen Fahrzeuge. Bei Gegenverkehr rücken sie an ihren Straßenrand,
an engen Stellen wartet einer oder setzt ein Stück zurück. An Kreuzungen lassen sie die Autos des Spiels zuerst durch.
Mit Anhänger holen sie weiter aus, wenn er sonst zu nah an einen Zaun, einen Pfosten oder eine Mauer käme, und wo er
weit neben der Straße laufen würde, nehmen sie lieber einen anderen Weg. An roten Ampeln und vor einem Zug am
Bahnübergang halten sie dort, wo die Karte ihre Ampeln und Bahnübergänge eingetragen hat, zum Beispiel auf den Karten
von GIANTS. Vor geschlossenen Schranken und Toren warten sie. Nachts und bei Regen fahren sie mit Licht.

Ihre Ziele sind die eigenen Wegpunkte. Sind sie dort angekommen, fahren sie gleich weiter zum nächsten. Ein paar
Gespanne gehören fest zum Nachbarhof und kommen immer wieder. Nachts ist niemand unterwegs. Der Nachbarhof ist ein
leerer Hof im Spielstand, ohne Spieler, Land und Gebäude. Gibt es keinen, gehören die Gespanne keinem Hof. Bekommt
dieser Hof später Spieler, Land oder Gebäude, ziehen sie auf einen anderen leeren Hof um.

Die Mod läuft im Einzelspieler, im Mehrspieler und auf dem Dedicated Server und braucht den Patch 1.26. Mit der
Einstellung „Automatisch“ wählt sie Anzahl und Größe der Gespanne passend zur Karte. Karten mit Linksverkehr erkennt
sie am Straßennetz.

Das **Spielhandbuch** erklärt alles Schritt für Schritt mit Bildern und Tabellen:
[im Browser ansehen](docs/handbuch/LebendigeStrassen_Spielhandbuch.pdf) oder
[als PDF herunterladen](https://github.com/OGW-LBO/FS25_LivingRoads/raw/main/docs/handbuch/LebendigeStrassen_Spielhandbuch.pdf).
In der heruntergeladenen Datei lässt sich das Inhaltsverzeichnis anklicken.

- Autor: OGW
- Version: steht in der `modDesc.xml` (`<version>`), `descVersion` 117
- Ab 2.0 kümmert sich die Mod nur noch um den Straßenverkehr. Die Feldarbeit der Nachbarn aus den Fassungen 1.x ist
  entfallen. Was beim Umstieg gilt, steht in [docs/UPDATE.md](docs/UPDATE.md).

## Eindrücke

Ein paar Bilder von der Karte Bergisch Land: Die Nachbarn sind bei jedem Wetter und zu jeder Jahreszeit unterwegs,
auf der Landstraße genauso wie auf den Wirtschaftswegen.

![Traktor der Nachbarn bei Regen am Hof](docs/bilder/bergischland_1.jpg)
![Traktor der Nachbarn im Sommer auf der Landstraße](docs/bilder/bergischland_2.jpg)
![Radlader der Nachbarn auf einem Feldweg im Herbst](docs/bilder/bergischland_3.jpg)
![Pick-up der Nachbarn auf nasser Landstraße](docs/bilder/bergischland_4.jpg)

## Voraussetzung: KI-Straßennetz der Karte

Gefahren wird auf den KI-Straßen-Splines der Karte. Beim Laden baut die Mod daraus ein eigenes Netz: Fahrspuren,
Einmündungen, Kreuzungen und Wendeplätze. Die Splines sind Einbahnen, der Gegenverkehr ist eine zweite Spline daneben.
Ob das Netz zur Karte passt, zeigt bei eingeschaltetem Debug-Log eine Zeile im Log beim Start:

```
[LivingRoads] Road network: <n> splines, <km> km, ...
```

Hat die Karte keine KI-Straßen, fährt niemand. Der Befehl `lrNetworkInfo` zeigt das Netz im Spiel,
`lrDumpNetwork` schreibt es als Textdatei in den Ordner `modSettings/FS25_LivingRoads/`.

## Bauen

```bash
py build.py
```

`build.py` prüft alle Lua-Dateien und packt seine feste Dateiliste zu `FS25_LivingRoads.zip` im Quellordner. Neue
Dateien gehören dort in `DATEIEN` und in `scripts/LivingRoads.lua`. Die ZIP wird nicht in den Mods-Ordner kopiert, das
geschieht von Hand. Den Dateinamen der ZIP nicht ändern, das Spiel nimmt ihn als Mod-Namen.

### Release auf GitHub

`.github/workflows/release.yml` baut die ZIP und legt ein Release mit dem Tag `v<Version>` an, die Version kommt aus
der `modDesc.xml`. Der Workflow läuft bei jedem Push auf `main`, bei einem gepushten Tag `v<Version>` und von Hand über
Actions, Release, Run workflow. Gibt es das Release zur Version schon, passiert nichts.

## Aufbau

| Ordner | Inhalt |
|---|---|
| `scripts/` | Einstieg `LivingRoads.lua`, Fahrzeugprofil, Konsolenbefehle |
| `scripts/network/` | Straßennetz aus den KI-Splines, Einmündungen, Wendeplätze, Wegsuche |
| `scripts/ai/` | Fahrer: Lenkung, Tempo, Hinderniserkennung, Begegnungen, Vorfahrt, Licht |
| `scripts/traffic/` | Verkehr: Fahrzeugkatalog, Gespanne, Zeitplan, Wegpunkte, Einstellungen, Dateien |
| `scripts/gui/` | Einstellungen und Wegpunkte im ESC-Menü |
| `scripts/events/` | Netzwerk-Events für den Mehrspieler |
| `gui/`, `help/` | Menü-Layout, Hilfe mit Bildern; die Texte stehen im `l10n`-Block der `modDesc.xml` |
| `tools/` | Hilfsskripte für den PC, nicht Teil der ZIP |

## Bedienung

| Taste (Standard) | Wirkung |
|---|---|
| `Strg+Alt+C` | Einstellungen und Wegpunkte im ESC-Menü öffnen |
| `Strg+Alt+O` | Wegpunkt an der eigenen Position setzen |
| `Strg+Alt+U` | Zuletzt gesetzten Wegpunkt entfernen |
| `Strg+Alt+L` | Alle Nachbar-Gespanne entfernen |

Im Mehrspieler wirken O, U und L nur für Admins. Die Tasten lassen sich unter Einstellungen, Steuerung ändern. Ändern
dürfen die Einstellungen und Wegpunkte nur Admins. Die Anleitung unter ESC, Hilfe, „Lebendige Straßen“ führt durch die
ersten Schritte und beantwortet die häufigsten Fragen, zum Beispiel warum niemand fährt.

Es gibt zwei Arten von Punkten: Wegpunkt und Spawnpunkt. Ein Spawnpunkt wird am besten im Fahrzeug auf der rechten Spur
gesetzt, mit der Front in Fahrtrichtung.

### Konsolenbefehle

| Befehl | Wirkung |
|---|---|
| `lrTraffic` | Nachbar-Gespanne anzeigen |
| `lrSettings [Name Wert]` | Einstellungen anzeigen oder eine ändern |
| `lrSpawn [Anzahl]` | Gespanne in der Nähe laden |
| `lrTrafficMap` | Gespanne auf der Karte zeigen (nur Admin) |
| `lrNetworkInfo`, `lrDumpNetwork [x z]` | Straßennetz anzeigen bzw. als Datei schreiben |
| `lrDebug` | Wegdarstellung und Fahrtprotokoll ein- und ausschalten |
| `lrDriveTo`, `lrSetTarget`, `lrMeet`, `lrStop` | Testfahrten mit dem eigenen Fahrzeug |

## Einstellungen und Daten

Im Profil unter `modSettings/FS25_LivingRoads/`:

- `NachbarFelderServerConfig.xml`: Server-Einstellungen (Verkehrsdichte, Anhänger, Spawn-Abstände, `logLevel`
  1 oder 2). Wirkt nach einem Neustart des Servers.
- `NachbarFelderWaypoints_<KartenId>.xml`: Wegpunkte je Karte
- `NachbarFelderClient.xml`, `NachbarFelderSetting.xml`: Anzeige- und Menüeinstellungen

Im Spielstand liegen `NachbarFelder.xml` (Einstellungen des Spielstands) und `NachbarFelderRegulars.xml` (die
Stammgespanne des Nachbarhofs).

Die Dateinamen stammen noch vom früheren Namen NachbarFelder, damit Wegpunkte und Einstellungen erhalten bleiben. Fehlt
eine Datei, liest die Mod sie aus dem alten Ordner `modSettings/FS25_NachbarFelder/`. Gespeichert wird immer im neuen
Ordner.

## Fehler melden

Fehler und Vorschläge bitte über **Issues** melden, dort gibt es Vorlagen für beides. Hilfreich sind:

- die Version der Mod (steht im Log in der Zeile `Available mod: ... FS25_LivingRoads`),
- die Karte und ob Einzelspieler, eigener Host oder Dedicated Server,
- die Log-Zeilen rund um das Problem, also alles, was mit `[LivingRoads]` beginnt.

Das Log liegt unter `%USERPROFILE%\Documents\My Games\FarmingSimulator2025\log.txt`, beim Dedicated Server im Profil
des Servers. **Bitte vor dem Einfügen persönliche Daten entfernen**: Logs enthalten Benutzernamen, Pfade und im
Mehrspieler auch Spielernamen.

Für die Fehlersuche unter ESC, Einstellungen, Lebendige Straßen das **Debug-Log** einschalten (Admin, gilt für Server
und alle Spieler) oder `logLevel` = `2` in der Server-Konfiguration setzen. Bei `2` bleibt das Debug-Log an und der
Schalter im Menü ist gesperrt.

## Discord

Fragen, Fehler und Ideen zur Mod am besten auf unserem Discord-Server
"Furchenpfuscher": https://discord.gg/vsAhgaf43w

## Lizenz und Nutzung

Alle Rechte liegen beim Autor. Die Mod darf gespielt und der Code gelesen werden. Weiterverbreitung, auch verändert oder
als Teil einer Sammlung, bitte vorher absprechen.
