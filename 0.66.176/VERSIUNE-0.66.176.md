# Messenger 0.66.176

Android ARM64 · 6776 · Test

- Nostr reia o singură dată sincronizarea imediat dacă revenirea în aplicație sau schimbarea rețelei coincide cu o citire eșuată.
- Apelurile directe verifică dacă o confirmare WebRTC aparține negocierii active. Protecția necesită două versiuni compatibile. Telefoanele mai vechi folosesc formatul anterior.
- Traseul rămâne disponibil când GPS-ul repetă aceeași măsurătoare. Dacă poziția sau precizia se schimbă la confirmare, aplicația cere reconfirmarea înainte de a trimite coordonatele.
- Live Location păstrează ultimul punct valid la o citire lipsă, fără să îi prelungească valabilitatea.
- Radarul mărește treptat pauza dintre încercări dacă fluxul GPS nu pornește.
- Contactul selectat pe radar rămâne vizibil la corectarea ceasului cât timp poziția live este validă.
- Atlasul redeschide zona salvată în centrul corect și la limitele nordică și sudică ale hărții.

## Limite

Precizia localizării depinde de telefon și semnal. Continuitatea apelurilor și consumul bateriei necesită verificări pe telefoane reale. Conectarea prin toate tipurile de punți Tor și interoperabilitatea completă cu Briar nu sunt confirmate. Versiunea păstrează statutul de test.
