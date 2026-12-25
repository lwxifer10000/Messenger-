# Messenger 0.66.164

Android ARM64 · 6764 · Test

- Dacă lipsește confirmarea internă de salvare, Messenger reia o singură dată procesarea mesajului după cinci minute, cu același identificator.
- La repornire cu jurnalul plin, Messenger recuperează mai întâi copiile intermediare. Comenzile de transfer lasă 16 locuri pentru mesaje text.
- În apelurile de grup, Messenger ajustează momentul retransmiterii și întârzierea redării pentru a recupera sunetul când ruta secundară este lentă.
- Live Location se oprește și solicită retragerea poziției după cinci expirări consecutive ale cererilor către serviciul GPS. Lipsa temporară a semnalului GPS permite continuarea căutării.
- La schimbarea orei telefonului, harta și radarul păstrează vechimea poziției primite fără a-i prelungi valabilitatea.
- Messenger compactează jurnalul mai rar în timpul traficului continuu, reducând volumul de date rescrise.

## Limite

Actualizați ambele telefoane. În apelurile de grup, așteptarea copiilor audio poate adăuga întârziere la redare. Android poate amâna procesarea în fundal. Testele de laborator nu măsoară autonomia pe telefoane fizice și nu garantează continuitatea pe orice rețea.
