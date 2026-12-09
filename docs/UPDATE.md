## Update von Build 182 auf Build 226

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

**Build 200 hängt den Traktoren mehr als einen Wender an.** Für den Verkehr
kamen bisher zwei Gerätearten in Frage, und von den beiden gibt es in FS25 nur
eine: Wender. Schwader standen in der Mod unter einem Kategorienamen, den das
Spiel nicht kennt, und Anhänger waren gleich zweifach gesperrt. Zur Wahl stehen
jetzt Wender, Schwader, Mähwerk, Pflug, Kreiselegge, Walze, Mulcher,
Tiefenlockerer und Wiesenpflege, dazu Kipper, Güllefass, Wasserfass, Mist- und
Düngerstreuer sowie Ballen- und Viehanhänger. Was davon tatsächlich mitfährt,
entscheidet weiter der Traktor: Leistungsbedarf, Gewicht und Arbeitsbreite
müssen zu ihm passen, sonst fährt er solo. Grubber, Sämaschinen und Striegel
bleiben bewusst draußen — sie klappen nach oben und bleiben an Brücken und
Oberleitungen hängen. Sattelauflieger, Tieflader, Überlade- und Ladewagen
ebenfalls, auch wenn sie in einer zweiten Kategorie als Anhänger geführt werden.

**Die Einstellung „Geräte & Anhänger" wirkt wieder.** Ihre Stufen 1 bis 3 waren
seit längerem ohne Wirkung, es zählte nur noch 0 oder nicht 0. Jetzt lässt
Stufe 1 bis 4.000 Liter und 2 Tonnen durch, Stufe 2 bis 8.000 Liter und 4
Tonnen, Stufe 3 bis 15.000 Liter und 6 Tonnen. Geräte ohne Fülltank fahren ab
Stufe 1 mit, und 0 heißt wie bisher: alle fahren ohne alles. Wer die Stufe im
Menü ändert, bekommt die neue Auswahl beim nächsten Fahrzeug, das losfährt.

**Traktoren drehen am Ziel keine Runden mehr.** Am Ende jeder Etappe soll das
Fahrzeug längs zur Straße stehen. Die Spiel-KI rangiert dafür so lange, bis der
Winkel stimmt, und darf dabei nicht zurücksetzen. An Einmündungen liegen zwei
Fahrbahnen im Prüfradius — traf es die quer verlaufende, drehte das Gespann
Runden über Wiese und Hof, bis die Stellung passte, und blockierte dabei alles,
was entgegenkam. Weicht die Fahrbahnrichtung um mehr als etwa 30 Grad von der
Anfahrt ab, wird sie jetzt nicht mehr erzwungen: Das Fahrzeug hält an, wie es
ankommt, und fährt nach der Pause weiter. An den eigenen Parkpunkten bleibt die
saubere Längsausrichtung.

**Die Größenstufen greifen wirklich.** Das Füllvolumen stand nicht als Zahl in
den Shop-Daten, sondern als Liste der Füllstand-Konfigurationen — gelesen wurde
daraus nichts, und damit galt jeder Anhänger als volumenlos. Im Log stand „0 l"
an einem 14.000-Liter-Streuer. Jetzt wird der Wert richtig geholt, und „klein"
heißt auch klein.

**Die Einstellung sagt jetzt, was sie meint.** „Geräte & Anhänger" war ein
Zahlenregler, der 1 bis 4 anzeigte, während intern 0 bis 3 gemeint waren — man
musste raten, wo man steht. Stattdessen steht dort jetzt *aus*, *klein*,
*mittel* oder *alles*. Die gespeicherten Werte ändern sich nicht, eingestellte
Stufen bleiben erhalten.

**Parkende Gespanne stehen nicht mehr auf dem Weg.** Am Parkpunkt richtete sich
das Fahrzeug nach der nächsten Straße aus statt nach der Richtung, in der es beim
Setzen des Punktes stand — in einer Kurve oder einer Bucht steht es damit quer,
und seit Anhänger im Verkehr mitfahren blieb deren hinteres Ende auf der Fahrbahn
stehen und staute den Verkehr. Jetzt gilt am Parkplatz die gesetzte Richtung, und
das Zugfahrzeug fährt so weit hinein, bis auch der Anhänger von der Fahrbahn
herunter ist — geprüft wird Meter für Meter, bis zu 16 Meter weit, und nur dorthin,
wo die KI fahren kann. Ist ein Parkpunkt dafür zu knapp, steht das einmal als Warnung
im Log, mit der Nummer des Wegpunkts: dann hilft nur, ihn weiter weg von der Straße
zu setzen.

**Kein stehengelassenes Fahrzeug mehr auf der Fahrbahn.** Fahrzeuge, die nicht
mehr gebraucht werden, legt die Mod schlafen und nimmt sie in einen Pool, statt sie
zu löschen — jedes neu geladene Modell kostet den Server mehrere hundert
Millisekunden. Ein Schläfer bekommt aber von sich aus nie wieder einen Auftrag: Stand
er auf der Straße, blieb er dort bis zum Serverneustart stehen und staute den
gesamten Verkehr. Geschlafen wird jetzt nur noch abseits der Fahrbahn. Ist dort kein
Platz, wird das Fahrzeug entfernt. Und ein Fahrzeug, dessen Fahrten zweimal in Folge
abgewiesen wurden, bekommt auf der Fahrbahn keinen dritten Versuch mehr — der hätte
nur weitere sechs Sekunden Stau gekostet.

**Neue Einstellung „An Wegpunkten parken".** Steht sie auf aus, fahren die
Nachbarn deine eigenen Wegpunkte nicht mehr an: Sie fahren nur noch durch und
halten unterwegs nie. Das ist die ruhige Wahl für enge Karten — ein parkendes
Gespann kann dann nichts mehr blockieren. Die Wegpunkte bleiben erhalten, auch
Spawnpunkte funktionieren weiter. Auf dem Server lässt sich derselbe Wert als
`parkenAktiv` vorgeben.

**Zu knappe Parkplätze werden übersprungen.** Bevor ein Gespann zu einem
Wegpunkt losfährt, prüft die Mod, ob es dort überhaupt ganz von der Fahrbahn
herunterkommt. Wenn nicht, nimmt es gleich ein anderes Ziel, statt eine halbe
Minute mit dem Heck auf der Straße zu stehen.

**Ein Wächter über alle Fahrzeuge.** Bisher hatte jede Ursache ihre eigene
Notbremse — abgewiesene Fahrten, Begegnungen, zu knappe Parkplätze, schlafende
Fahrzeuge. Wer eine Ursache übersah, bekam einen Dauerstau. Jetzt prüft die Mod
alle zwei Sekunden einfach den Zustand: Steht eines ihrer Fahrzeuge auf der
Fahrbahn und bewegt sich nicht? Nach 45 Sekunden wird es zur Seite gesetzt und
seine Fahrt neu gestartet, nach 90 Sekunden entfernt. Schlafende Fahrzeuge haben
gar keine Frist, die fahren von selbst nie wieder los. Damit bleibt auch ein
Fehler, den noch niemand gemeldet hat, höchstens anderthalb Minuten sichtbar.

**Die Mod merkt sich jetzt die guten Ladeplätze.** Bisher kannte sie nur die
schlechten: Wo eine Fahrt sofort abgewiesen wurde, kam der Platz auf eine Sperrliste
- die aber nur zwölf Einträge fasst und die ältesten wieder vergisst. Danach wurden
dieselben Stellen erneut probiert, und irgendwann lud die Mod mitten auf der Fahrbahn,
wo die Fahrt meist sofort scheiterte. Jetzt wird umgekehrt gezählt: Kommt ein Fahrzeug
von einem Platz wirklich los und fährt seine erste Etappe zu Ende, wird der Platz
dauerhaft gemerkt, bis zu zwanzig Stück je Karte. Beim nächsten Mal wird zuerst dort
geladen. Die Mod lernt die brauchbaren Stellen einer Karte also selbst, ohne dass
jemand Spawnpunkte setzen muss - wer welche setzt, behält weiterhin Vorrang.

**Die Mod sperrt nicht mehr den Falschen.** Wenn eine Fahrt sofort abgewiesen
wird, stand bisher immer der Ladeplatz unter Verdacht — obwohl genauso gut das Ziel
schuld sein kann. Auf einer Testkarte waren dadurch zwölf von zwölf Ladeplätzen
gesperrt, während dieselben zwei untauglichen Ziele munter weiter vergeben wurden.
Jetzt wird beides beobachtet: Ein Ladeplatz wird erst gesperrt, wenn von dort
mindestens zwei verschiedene Ziele gescheitert sind, und ein Ziel, wenn es auch von
einer weit entfernten Stelle abgewiesen wurde.

**Unterwegs wird nicht mehr angehalten.** Bisher war jeder Haltepunkt ein
eigener Fahrauftrag: ankommen, stehen bleiben, neuer Auftrag — rund zwei Sekunden
Stillstand je Teilstrecke, mitten auf der Strecke. Jetzt wird das Ziel kurz vorher
im laufenden Auftrag umgesetzt, das Fahrzeug fährt einfach durch. Angehalten wird
nur noch am Etappenziel selbst.

**Der Verkehr fährt langsamer als bisher.** Vorher gab jedes Fahrzeug, was es
hergab; ein Traktor mit Anhänger raste mit Höchstgeschwindigkeit über den
Wirtschaftsweg. Jetzt gilt ein Tempolimit, für Gespanne niedriger als für
Einzelfahrzeuge.

**Staus werden früher erkannt.** Das Spiel führt selbst mit, ob ein KI-Fahrzeug
fahren will und nicht vorankommt. Diese Meldung wertet die Mod jetzt aus und
reagiert nach fünfzehn statt nach dreißig Sekunden.

**Die Fahrzeuge halten nicht mehr alle an derselben Stelle.** Weil die Route für
alle gleich berechnet wird, lagen auch die Haltepunkte übereinander — zwei Fahrzeuge
auf derselben Strecke hielten am selben Punkt, und das hintere lief auf. Die
Reichweite bis zum nächsten Haltepunkt wird jetzt je Teilstrecke gestreut, und ein
Punkt, an dem schon jemand steht, wird übersprungen.

**Der Verkehr sucht sich seinen Weg über die Straßen.** Die Mod baut aus den
KI-Splines ein Knotennetz — alle zwanzig Meter ein Punkt, Verbindungen in
Fahrtrichtung, Übergänge an Kreuzungen — und sucht darauf die Route zum Etappenziel,
wie ein Navigationsgerät. Abgefahren wird sie in Sprüngen: immer bis zum weitesten
Punkt, dessen Luftlinie noch der Fahrbahn folgt. Auf gerader Strecke sind das
zweihundert Meter am Stück, in Kurven entsprechend weniger.

**Der Verkehr bleibt auf der Straße.** Bisher bekam ein Fahrzeug nur sein Ziel
genannt, den Weg dorthin plante das Spiel selbst - und für dessen Wegplanung ist ein
bestelltes Feld genauso befahrbar wie eine Straße. Auf langen Etappen wurde deshalb
quer durch die Frucht abgekürzt, was bei eingeschalteter Fruchtzerstörung eine tote
Spur hinterlässt. Jetzt bekommt das Fahrzeug auf Etappen über 220 Meter zuerst einen
Haltepunkt auf der Straße, dessen Luftlinie noch der Fahrbahn folgt; dort wird der
nächste bestimmt, bis das Ziel nah genug ist. Am Haltepunkt wird nicht geparkt,
sondern sofort weitergefahren.

**Die Tasten sind unverändert** — Strg+Alt+L, +O, +U, +C wie bisher.

### Für Serverbetreiber

`logLevel = 2` in der Server-Konfig hielt bisher nicht. Die Konfig wird vor dem
Spielstand gelesen, und die dort gespeicherte Menü-Einstellung „Debug-Log aus"
hat sie gleich wieder zurückgesetzt — im Log sah man das an einem „Debug-Log
an" und zwei Zeilen später „Debug-Log aus". Jetzt behält die Konfig recht.
Einschalten lässt sich das ausführliche Log weiterhin jederzeit im Menü.


`fahrerfigurenAufServer` in der Server-Konfig kennt jetzt einen dritten Wert:
`auto`. Damit entscheidet die Mod selbst, ob Fahrerfiguren geladen werden —
auf einem Dedicated Server keine, beim lokalen Host welche.

In einer bestehenden Konfig steht aber `true`, das war der alte Standard. Der
Wert gilt weiter, und damit lädt der Server nach wie vor Figuren, die dort
niemand sieht. Wer die Automatik will, setzt den Eintrag auf `auto` oder
löscht die Zeile.
