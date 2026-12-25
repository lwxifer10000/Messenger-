# Messenger 0.66.161

Android ARM64 · 6761 · Test

- Apelurile de grup recuperează separat loturile audio lipsă și le reordonează într-o fereastră de 95 ms când există două rute autorizate.
- Confirmările întârziate ajustează timpul de retransmitere pentru a limita traficul redundant.
- Pachetele noi solicită procesarea în fundal dacă există deja un consumator activ.
- Mesajele amânate din cauza cheii indisponibile pot fi reluate când aplicația obține din nou cheia.
- Jurnalul atribuie identificatori la salvare pentru a reduce rescrierile în timpul recuperării.
- Live Location poate folosi ruta de internet permisă după refuzul trimiterii locale.
- Harta și radarul folosesc vechimea măsurării GPS la expedierea poziției live.
- Durata partajării nu mai depinde de schimbarea orei telefonului.

## Limite

Actualizați ambele telefoane. Recuperarea audio depinde de latență și de existența unei rute de rezervă. Android poate limita activitatea în fundal. Testele de laborator nu măsoară autonomia sau calitatea semnalului pe telefoane fizice.
