# Messenger 0.66.165

Android ARM64 · 6765 · Test

- Dacă lipsește confirmarea internă de salvare, Messenger poate relua procesarea de două ori, cu același identificator.
- Când jurnalul Android este plin, copiile intermediare neconfirmate își păstrează prioritatea și după primul minut.
- Apelurile de grup așteaptă mai mult confirmările locale întârziate pentru a evita retransmisiile inutile prin internet.
- La recuperarea sunetului pe ruta secundară, redarea ține cont de timpul deja petrecut în tranzit.
- Live Location acceptă confirmarea contactului chiar dacă Android încă așteaptă finalizarea trimiterii locale, evitând o copie prin internet.
- Live Location detectează erorile repetate ale serviciului chiar dacă între ele apar citiri fără poziție. Lipsa semnalului GPS nu oprește singură sesiunea.
- După dialogul de permisiuni, Messenger verifică starea cererii și a sesiunii pentru a recupera un răspuns Android pierdut.

## Limite

În apelurile de grup cu două rute, fereastra de redare poate ajunge la 465 ms. Actualizați toate telefoanele participante. Testele automate cu pierderi și întârzieri simulate nu garantează continuitatea pe rețele reale. Instalarea pe telefon, Doze, precizia GPS și consumul bateriei nu au fost măsurate pe dispozitive fizice pentru această versiune. Se păstrează cheia de test.
