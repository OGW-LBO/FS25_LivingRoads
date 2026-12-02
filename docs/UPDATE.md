## Update von Build 182 auf Build 197

**Kein neuer Spielstand nötig.** Das Speicherformat der Mod ist unverändert.
Wegpunkte, Spawnpunkte, Einstellungen und die Server-Konfig bleiben, wie sie
sind — die Dateien in `modSettings` und im Savegame werden genauso gelesen wie
vorher.

Zwei Dinge passieren beim ersten Start trotzdem, und zwar mit Absicht:

- **Die Verkehrsfahrzeuge der letzten Sitzung werden entfernt.** Bisher blieben
  sie im Spielstand liegen und sammelten sich dort über die Zeit. Betroffen
  sind nur Fahrzeuge, die der Helfer-Farm der Mod gehören, nicht deine
  eigenen. Im Log steht, was weg ist.
- **Die Liste der gesperrten Halteplätze wird nicht mehr aus dem Ordner der
  alten Mod nachgeladen.** Wer sie bisher nur unter
  `modSettings/FS25_NachbarFelder/` hatte, fängt mit einer leeren Liste an.
  Das ist gewollt: Die Liste kam sonst nach jedem Löschen wieder.

**Die alte ZIP muss raus.** Liegt `FS25_NachbarFelder.zip` noch im
Mods-Ordner, startet „Lebendige Straßen" nicht — vorher liefen beide
Fassungen gleichzeitig, mit doppeltem Verkehr. Ab dieser Fassung sagt die Mod
das im Spiel und schreibt eine Zeile ins Log, statt es stillschweigend zu tun.

**Die Mod verlangt jetzt eine niedrigere Spielversion als vorher.**
`descVersion` ist von 115 auf 113 zurückgenommen. Wer mit einem älteren Patch
spielt, kommt also wieder mit.

**Im Mehrspieler brauchen Server und alle Mitspieler dieselbe Fassung.** Das
gilt für jeden Script-Mod; der Server vergleicht beim Beitritt die Prüfsumme.

Build 197 ist gegenüber 196 reine Textarbeit an der Beschreibung.

**Die Tasten sind unverändert** — Strg+Alt+L, +O, +U, +C wie bisher.

### Für Serverbetreiber

`fahrerfigurenAufServer` in der Server-Konfig kennt jetzt einen dritten Wert:
`auto`. Damit entscheidet die Mod selbst, ob Fahrerfiguren geladen werden —
auf einem Dedicated Server keine, beim lokalen Host welche.

In einer bestehenden Konfig steht aber `true`, das war der alte Standard. Der
Wert gilt weiter, und damit lädt der Server nach wie vor Figuren, die dort
niemand sieht. Wer die Automatik will, setzt den Eintrag auf `auto` oder
löscht die Zeile.
