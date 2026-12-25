# Messenger 0.66.160

Android ARM64 · 6760 · Test

- Harta păstrează contactul și zoomul după o întrerupere scurtă. Dacă poziția expiră sau identitatea se schimbă, alegi din nou destinația.
- Harta și radarul din chat reîncearcă localizarea după erori temporare, la 5, 10 și 20 de secunde. Nu repetă automat solicitarea unei permisiuni refuzate.
- După oprirea partajării live, butonul „Poziția mea” permite folosirea radarului local fără reluarea partajării.
- Când Android oferă ora rețelei sau a sateliților, Messenger o folosește pentru a corecta diferențele dintre ceasuri. Pozițiile expiră după 30 de secunde.
- Pe conexiuni lente, timpul de trimitere este inclus în intervalul dintre citiri. Radarul poate afișa deplasarea locală în timp ce cardul trimis arată ultima poziție acceptată de transport.
- Aplicația verifică din nou contactul și poziția înainte de deschiderea hărții externe sau solicitarea indicațiilor.

## Limite

Actualizați ambele telefoane și activați ora automată. Dacă Android nu oferă o referință de timp, aplicația folosește ceasul telefonului. Semnalul GPS, conexiunea și restricțiile Android pot afecta actualizările. Testele au folosit poziții simulate. Funcționarea cu ecranul stins și consumul în Doze necesită verificări pe telefoane fizice.
