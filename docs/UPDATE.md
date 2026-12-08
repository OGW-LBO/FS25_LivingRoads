## Update von Build 182 auf Build 199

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

Build 197 war gegenüber 196 reine Textarbeit an der Beschreibung.

**Build 198 räumt eine Pause weg, die auf der Fahrbahn stattfand.** Blieb ein
Gespann unterwegs hängen und bekam ein Ersatzziel, stand es danach 20 bis 60
Sekunden am neuen Ziel — auch dann, wenn dieses Ziel mitten auf der Straße lag.
Gedacht waren dort zwei Sekunden: anhalten, weiterfahren. Jetzt gilt das wieder.
Am deutlichsten merkt man es auf Karten, auf denen keine eigenen Wegpunkte
gesetzt sind — dort sind alle Ziele Straßenziele.

**Build 199 setzt kein Fahrzeug mehr in eine Hauswand.** Kommt ein Gespann
nicht weiter, versetzt die Mod es auf die nächste KI-Straße. Geprüft wurde
dabei bisher nur der Abstand zum nächsten Fahrzeug — Gebäude, Mauern und
Zäune kamen in der Prüfung gar nicht vor, und die Länge des Gespanns auch
nicht. In engen Ortsdurchfahrten landete das Gespann dann in der Wand, und die
Physik stellte den Traktor hochkant. Diese Stellen prüfen den Platz jetzt
genauso wie den regulären Abstellplatz: freier Raum über die ganze
Gespannlänge, nichts über der Fahrbahn, befahrbares KI-Netz. Betroffen waren
das Freifahren nach längerem Stillstand, das Ausweichen bei zwei Fahrzeugen,
die aufeinander warten, der erste Weg vom Shop-Platz und der Platz fürs
nächtliche Abstellen.

**Die Tasten sind unverändert** — Strg+Alt+L, +O, +U, +C wie bisher.

### Für Serverbetreiber

`fahrerfigurenAufServer` in der Server-Konfig kennt jetzt einen dritten Wert:
`auto`. Damit entscheidet die Mod selbst, ob Fahrerfiguren geladen werden —
auf einem Dedicated Server keine, beim lokalen Host welche.

In einer bestehenden Konfig steht aber `true`, das war der alte Standard. Der
Wert gilt weiter, und damit lädt der Server nach wie vor Figuren, die dort
niemand sieht. Wer die Automatik will, setzt den Eintrag auf `auto` oder
löscht die Zeile.
