# Messenger 0.66.166

Android ARM64 · 6766 · Test

- Când jurnalul Android este plin și o confirmare întârzie, Messenger poate elibera spațiu procesând copii deja deschise, păstrând înregistrarea neconfirmată.
- Live Location tolerează o întârziere temporară la verificarea serviciului Android și oprește sesiunea dacă erorile persistă.
- În apelurile de grup, Messenger așteaptă până la 300 ms pentru confirmările locale lente, reducând copiile audio inutile prin internet.
- Live Location mărește progresiv intervalul dintre încercările eșuate, până la 30 de secunde, și cere o poziție nouă la reapariția rutei.
- Pe rute lente, Messenger cere actualizări GPS mai dese dacă poziția ar expira în tranzit. Limita de prospețime rămâne 15 secunde.
- În apelurile individuale, Android anunță schimbările ieșirii audio. Messenger păstrează o verificare de rezervă la 15 secunde.

## Limite

Actualizați toate telefoanele participante. O poziție nouă depinde de semnal și de disponibilitatea rețelei. Testele cu întârzieri și pierderi simulate nu garantează continuitatea pe telefon. Instalarea pe dispozitive fizice, Doze, precizia GPS, comutarea căștilor și consumul bateriei nu au fost măsurate pentru această versiune. Se păstrează cheia de test.
