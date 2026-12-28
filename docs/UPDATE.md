## Neu seit der 2.0.0.79

Die Nachbarn wechseln sich jetzt viel öfter ab.

- Ein Gespann fährt jetzt drei bis sechs Ziele an statt zehn bis zwanzig. Danach löst ein anderes es ab. Sind viele gleichzeitig unterwegs, kann das etwas länger dauern.
- Was gerade da war, kommt erst wieder, wenn andere an der Reihe waren. Das gilt auch für Anhänger und Geräte.
- Die bis zu drei festen Fahrzeuge des Nachbarhofs gibt es nicht mehr.
- Fahrzeuge und Anhänger fahren mit der Ausstattung, die der Shop zuerst anbietet. Einzelne Kipper kamen bisher als Ballenwagen.

**Für Serverbetreiber:** Stehen in der `NachbarFelderServerConfig.xml` noch die alten Vorgaben 10 und 20 für `patrolHopsMin` und `patrolHopsMax`, stellt die Mod sie beim ersten Start einmal auf 3 und 6 um. Eigene Werte bleiben stehen.

Das [Spielhandbuch als PDF](https://github.com/OGW-LBO/FS25_LivingRoads/blob/main/docs/handbuch/LebendigeStrassen_Spielhandbuch.pdf) ist auf dem Stand dieser Version.

## Umstieg von 1.x auf 2.0

**Kein neuer Spielstand nötig.** Wegpunkte, Spawnpunkte und Einstellungen werden aus denselben Dateien gelesen wie vorher.

**Die Feldarbeit ist entfallen.** Ab 2.0 fahren die Nachbarn nur noch auf der Straße. Dafür steckt ein neuer Fahrkern drin: Die Gespanne fahren mit der echten Fahrphysik über das KI-Straßennetz der Karte, weichen bei Gegenverkehr aus, lassen an Kreuzungen die Autos des Spiels durch und fahren nachts mit Licht.

**Die alte ZIP muss raus.** Liegt noch `FS25_NachbarFelder.zip` im Mods-Ordner, bitte entfernen. Beide zusammen bringen doppelten Verkehr.

**Die Mod verlangt mindestens Patch 1.26.** `descVersion` ist 117.

**Im Mehrspieler brauchen Server und alle Mitspieler dieselbe Fassung.** Das gilt für jeden Script-Mod, der Server vergleicht beim Beitritt die Prüfsumme.

Fragen und Wünsche gern auch im Discord: https://discord.gg/vsAhgaf43w
