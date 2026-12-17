# Verificări tehnice pentru Messenger 0.66.44

## Apeluri între rețele diferite

Am identificat două puncte în care conversația oferea direct SIM. Primul apărea la apăsarea pictogramei dacă lipseau legătura locală și o rută de apel pregătită. Al doilea apărea la pierderea conexiunii sau la eșecul inițierii. Era posibil ca mesajele să funcționeze în timp ce opțiunile de apel erau dezactivate. Nu avem jurnalul telefonului care a raportat problema.

În prezența unei rețele, noul panou distinge asocierea SimpleX, acordul local pentru WebRTC, validarea accesului la internet de către Android, reconectarea și starea apelurilor MQTT. Panoul urmărește schimbările de stare. Pentru SimpleX se poate deschide configurarea direct din chat. Pentru MQTT se deschide profilul contactului. Comanda de apel verifică din nou disponibilitatea rutei. Alegerea SIM deschide un pas separat de confirmare, fără textul din ciornă.

- Testele de interfață acoperă trecerea de la mesagerie la apel, revenirea conexiunii, apelul prin MQTT cu SimpleX dezactivat și deschiderea explicită a aplicației Telefon. Sunt acoperite separat absența rețelei și refuzul unui apel.
- Testele de transport disting permisiunile pe cele două dispozitive MQTT, schimbarea rețelei și asocierea SimpleX fără acord pentru apel. Pentru SimpleX, disponibilitatea locală permite trimiterea invitației. Destinatarul trebuie să aibă funcția activată pentru a răspunde.
- În proba locală de integrare, primul client a primit evenimente Android simulate pentru date mobile și al doilea pentru Wi-Fi. Cele două instanțe au folosit Signal pe JVM, două motoare SimpleX Chat 7.1.7 pe Linux, un server SMP local și două capete WebRTC de test. Am verificat transmiterea în ambele sensuri a datelor audio și video sintetice criptate, fără MQTT.

## Transferuri

- Recuperarea se negociază prin invitație și confirmarea autentificată. Expeditorul păstrează pentru retransmisie cel mult 12 blocuri criptate de câte 60 KiB. La lipsa progresului timp de aproximativ 3,5 secunde, receptorul poate cere continuarea de la primul bloc lipsă. Cadrele duplicate sau sosite înaintea celor lipsă nu sunt scrise încă o dată.
- Termenul de aproximativ 65 de secunde fără progres se aplică unei sesiuni active, după acceptare. Aplicația nu salvează pe disc cheile de reluare pentru o pornire ulterioară. Trimiterea locală limitează rafalele și păstrează familia de transport aleasă la început.
- După închiderea cu succes a fluxului de ieșire, pierderea confirmării nu mai poate declanșa ștergerea documentului complet. Testele acoperă pierderi de date și confirmări, duplicate, modificarea cadrelor, lipsa progresului și compatibilitatea cu mecanismul anterior.
- Într-o probă locală separată cu SMP, Signal și WebRTC, două procese JVM au executat DirectFile și FilePipe. Am duplicat un bloc, am omis un alt bloc și am pierdut o confirmare finală. Ambele capete au indicat recuperarea, iar SHA-256 a coincis pentru toți cei 1.048.699 de octeți sintetici. Am verificat și afișarea progresului pe 320 dp în ambele teme.

## Limite

Aceste teste nu măsoară latența rețelelor operatorilor, calitatea microfonului sau a camerei, comportamentul Android în fundal, accesul prin NAT, un server TURN extern ori transferul fizic al unui document de peste 2 GB. Proba WebRTC locală folosește aiortc. Testarea pe două telefoane rămâne necesară. Pentru pași și opțiuni de confidențialitate consultă [ghidul](VERSIUNE-0.66.44.md).

## Rezultate și pachet Android

Au trecut 946 de teste Flutter și 209 teste JVM. Analiza Dart pentru lib, test și tool/simplex nu a raportat probleme. Sursele aplicației și testele din arhiva de publicare corespund spațiului de lucru.

APK-ul folosește certificatul de test al versiunii 0.66.43. Cele 24 de resurse ale pictogramei sunt identice. Verificarea manifestului nu a identificat permisiuni noi. Codul DEX a fost verificat pentru referințe la Google Play Services și Firebase. Aplicația folosește resurse și biblioteci precompilate din Ripplo 0.64.0, SimpleX Chat 7.1.7 și WebRTC SDK 144.7559.15.

SHA-256 pentru APK

```text
7f653f221fea7db39c99e0456ca7563015e1680aeb78aff4859c22a7d862dfc8
```
