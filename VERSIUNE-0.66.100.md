# Messenger 0.66.100 · Android ARM64

Versiune de test pentru invitații, stabilitate și notificări. Codul versiunii este 6700.

## Ce s-a schimbat

- O actualizare de profil nu mai transformă o cerere trimisă într-o conversație acceptată. Scanarea unui link cu un cod de invitație valid rămâne disponibilă.
- Versiunile noi corelează răspunsul cu invitația printr-un identificator aleatoriu transmis în pachetul criptat. Pentru compatibilitate, răspunsurile vechi fără identificator sunt acceptate doar dacă există o cerere trimisă în așteptare. Actualizați ambele telefoane pentru protecția împotriva unui răspuns vechi la o cerere înlocuită.
- După o eroare de transport, Messenger reîncearcă automat confirmarea timp de până la 10 minute. Ștergerea contactului anulează reîncercările. O eroare de criptare întârziată sau un refuz rămas în coadă nu mai recreează contactul șters.
- Verificarea de proximitate pornește separat după salvare. O eroare a verificării lasă contactul neverificat și conversația disponibilă.
- Android consultă setarea de notificare pentru conversații individuale și folosește perioada temporară de vizibilitate a radarului la procesarea invitațiilor în fundal. După repornire, profilul rămâne ascuns.

## Verificare pe telefoane

Instalați APK-ul semnat peste 0.66.99 pe ambele telefoane, fără dezinstalare. Activați temporar vizibilitatea și folosiți două profiluri de test. A invită B din Caută persoane. B acceptă când A ține radarul deschis. Verificați că apare o singură conversație și că primul mesaj ajunge. Repetați cu lista deschisă și cu o întrerupere scurtă a conexiunii în momentul acceptării. Pentru notificări, comparați un chat silențios cu unul activ când ecranul este blocat.

Închiderea completă a procesului raportată pe telefonul expeditorului nu a fost reprodusă în laborator. Dacă reapare, redeschideți Messenger și apăsați rapid de cinci ori pe rândul Messenger din secțiunea Despre din Setări pentru a activa modul dezvoltator. În jurnalul local căutați linia „Android last exit reason=… status=…”. Ea apare când sistemul păstrează o înregistrare pentru procesul principal și poate descrie o altă oprire. Păstrați doar acea linie, ora incidentului, modelul telefonului și versiunea Android. Evitați distribuirea jurnalului complet. Aceleași cinci apăsări dezactivează modul dezvoltator.
