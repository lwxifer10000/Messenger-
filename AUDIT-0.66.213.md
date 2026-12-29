# Audit tehnic SimpleX pentru Messenger 0.66.213

Analiza pornește de la Stable 0.66.212, f1497fec44a921d668c157a491e68597b6737f8c. Nu avem jurnale sincronizate de pe cele două dispozitive din incident.

## Tor pregătit, SimpleX indisponibil

În messenger_mobile.dart, torReady validează proxy-ul, generația rețelei și motorul. available cere suplimentar un contact autorizat cu asociere în instantaneul nativ. contactReady exclude și erorile rutelor ori cota epuizată. Confirmarea reciprocă are un termen separat. Starea PQXDH nu dovedește o eroare SMP. În messenger_rtc.dart, semnalizarea prin SimpleX depinde de asociere, chiar dacă ambele telefoane permit apel direct.

## Probleme identificate înaintea modificărilor

1. _healthy verifica doar penalizările de trimitere. _reserve putea considera suficiente două rute chiar dacă una avea un abonament suspendat. _routes putea favoriza o rută suspendată în detrimentul celei funcționale. O citire necunoscută nu justifică invalidarea unui contact.
2. La încărcarea din stocare, verificarea după operațiile asincrone nu lega întotdeauna rezultatul de generația și identitatea de la început. _reserve putea păstra lista de servere de la o rută anterioară și putea negocia în timpul unei schimbări de rețea.
3. _review încetează verificările de confirmare după o oră, dar _nextBackground continua să planifice o trezire pentru termenul expirat. Fără flux nativ, cadența de rezervă și operațiile interactive trebuie tratate separat.
4. _recoverRemote cere o identitate verificată, o conexiune nativă corespunzătoare și un index principal absent. O rută încă prezentă în stocare dar absentă momentan din instantaneu nu justifică suprascrierea ei. Trebuie conservate istoricul și rutele existente.
5. Android semnalează schimbări de rețea și de adresare. Recuperarea trebuie asociată generației validate, fără a solicita identificatori SIM sau permisiuni telefonice. Schimbarea operatorului fără schimbarea rutei vizibile nu poate fi dedusă sigur.
6. Confirmările media măsoară latența, dar nu păstrau variația întârzierii. O probă izolată nu justifică reducerea permanentă a calității.

## Limite și verificări

Un dispozitiv fără rută comună, fără o asociere recuperabilă și fără vecin autentificat are nevoie de o invitație nouă. Tăcerea nu autorizează retrimiterea textului, schimbarea identității sau ieșirea din Tor. Confirmarea unui test de conexiune nu echivalează cu livrarea unui anumit mesaj.

Pentru validarea fizică, verificați cu două telefoane pe operatori diferiți asocierea și ambele sensuri de livrare, ecranul blocat, schimbarea rețelei în timpul apelului, rezerva Tor, sunetul și imaginile, apoi comparați bateria și memoria după 24 h. Testele accelerate nu măsoară autonomia dispozitivelor.
