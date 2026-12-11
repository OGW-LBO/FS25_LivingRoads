## Umstieg von 1.x auf 2.0

**Kein neuer Spielstand nötig.** Wegpunkte, Spawnpunkte und Einstellungen werden aus denselben Dateien gelesen wie
vorher.

**Die Feldarbeit ist entfallen.** Ab 2.0 fahren die Nachbarn nur noch auf der Straße. Dafür steckt ein neuer Fahrkern
drin: Die Gespanne fahren mit der echten Fahrphysik über das KI-Straßennetz der Karte, weichen bei Gegenverkehr aus,
lassen an Kreuzungen die Autos des Spiels durch und fahren nachts mit Licht.

**Die alte ZIP muss raus.** Liegt noch `FS25_NachbarFelder.zip` im Mods-Ordner, bitte entfernen. Beide zusammen
bringen doppelten Verkehr.

**Die Mod verlangt mindestens Patch 1.26.** `descVersion` ist 117.

**Im Mehrspieler brauchen Server und alle Mitspieler dieselbe Fassung.** Das gilt für jeden Script-Mod, der Server
vergleicht beim Beitritt die Prüfsumme.
