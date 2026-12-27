## Neu seit der 2.0.0.77

Die 2.0.0.78 ist nicht einzeln erschienen, ihre Änderungen sind in der 2.0.0.79 mit drin.

- Gespanne mit Anhänger holen an Kreuzungen weiter aus, wenn der Anhänger sonst zu nah an einen Zaun, einen Pfosten oder eine Mauer käme. Fehlt der Platz dafür, fahren sie wie bisher.
- Wo die Räder des Anhängers weit neben der Straße laufen würden, nehmen die Nachbarn lieber einen anderen Weg. Gibt es keinen besseren, fahren sie weiterhin dort.
- Die Länge eines Gespanns stimmt jetzt auch, wenn der Anhänger beim Losfahren schräg steht. Davon hängt zum Beispiel ab, ob hinter einem Bahnübergang genug Platz ist. Bahnübergänge kennen die Nachbarn nur auf Karten, die sie eingetragen haben, zum Beispiel auf denen von GIANTS.
- Die Wegsuche braucht weniger Rechenzeit.
- Die Hilfe im ESC-Menü hat zwei neue Seiten, „Erste Schritte“ und „Wenn etwas nicht klappt“. Auch die Größen der Anhänger in Litern und Tonnen stehen jetzt dort.
- Der Schalter „An Wegpunkten parken“ ist entfallen, er hatte seit der 2.0 keine Wirkung mehr. Die Nachbarn fahren zu den Wegpunkten und von dort gleich weiter. Aus „Kurz“, „Normal“ und „Lang“ wird einfach „Wegpunkt“, gesetzte Punkte bleiben erhalten.

**Für Serverbetreiber:** In der `NachbarFelderServerConfig.xml` fallen die vier Werte zum Parken weg. Die Mod schreibt die Datei dafür einmal neu, die übrigen Werte bleiben.

## Umstieg von 1.x auf 2.0

**Kein neuer Spielstand nötig.** Wegpunkte, Spawnpunkte und Einstellungen werden aus denselben Dateien gelesen wie vorher.

**Die Feldarbeit ist entfallen.** Ab 2.0 fahren die Nachbarn nur noch auf der Straße. Dafür steckt ein neuer Fahrkern drin: Die Gespanne fahren mit der echten Fahrphysik über das KI-Straßennetz der Karte, weichen bei Gegenverkehr aus, lassen an Kreuzungen die Autos des Spiels durch und fahren nachts mit Licht.

**Die alte ZIP muss raus.** Liegt noch `FS25_NachbarFelder.zip` im Mods-Ordner, bitte entfernen. Beide zusammen bringen doppelten Verkehr.

**Die Mod verlangt mindestens Patch 1.26.** `descVersion` ist 117.

**Im Mehrspieler brauchen Server und alle Mitspieler dieselbe Fassung.** Das gilt für jeden Script-Mod, der Server vergleicht beim Beitritt die Prüfsumme.

Fragen und Wünsche gern auch im Discord: https://discord.gg/vsAhgaf43w
