# Verificări tehnice pentru Messenger 0.66.43

Am urmărit traseul unui fișier de la alegerea lui până la confirmarea închiderii fluxului de ieșire. Pentru auditul mai larg al aplicației consultă și [raportul 0.66.42](AUDIT-0.66.42.md).

## Ce s-a verificat

- **Autorizarea contactului.** Semnalizarea prin internet trece prin asocierea SimpleX existentă. Identitatea Signal este verificată înainte de interpretarea invitației. Sunt respinse cererile expirate, identificatorii incorecți, contactele neautorizate și mesajele de oprire de la alt contact. O invitație finalizată recent nu redeschide transferul în aceeași sesiune.
- **Acordul destinatarului.** Invitația inițială nu include descrierea WebRTC. Pe telefonul destinatarului, inițierea conexiunii așteaptă alegerea destinației Android. Tokenul de selectare a fișierului rămâne local. La anulare, cererea Android rămâne rezervată până la întoarcerea rezultatului pentru a preveni reutilizarea unei adrese vechi.
- **Separarea apelurilor.** Canalul ordonat pentru fișier are o sesiune distinctă. Canalul de voce și video își păstrează politica pentru timp real. În modul TURN exclusiv nu există revenire automată la o conexiune directă.
- **Memorie și integritate.** Blocurile de 60 KiB trec direct între motorul nativ și WebRTC. Fluxul verifică poziția și dimensiunea în AES-GCM. Ultima confirmare se produce după închiderea fișierului. Un transfer început local nu este convertit în transfer prin internet când legătura dispare.
- **Interfață.** Pe ecran de 320 dp, în ambele teme, am verificat nume lungi, indicarea conexiunii prin internet, avertismentul privind IP-ul sau TURN și progresul de 50%. Datele de autentificare TURN nu apar în card.
- **Compatibilitate.** Pachetul Android este semnat cu certificatul de test folosit pentru 0.66.42. Nu s-au adăugat permisiuni. Versiunea folosește resurse și biblioteci precompilate din Ripplo 0.64.0, SimpleX Chat 7.1.7 și WebRTC SDK 144.7559.15 pentru ARM64. Verificarea APK-ului include absența dependențelor Google Play Services și Firebase în codul DEX.

## Rezultate

Au trecut toate cele 938 de teste Flutter și 201 teste JVM. Analiza Dart nu a găsit probleme. Toate cele 24 de resurse ale pictogramei sunt identice cu versiunea 0.66.42.

În proba de integrare locală, două instanțe Messenger au utilizat criptarea Signal pe JVM, un releu SMP local, două motoare SimpleX pe Linux și două capete WebRTC de test. Transferul a utilizat codul nativ DirectFile și FilePipe în două procese JVM. SHA-256 a coincis pentru 1.048.699 de octeți sintetici. Testul a verificat și că nu pornește un apel și că nu se deschide o conexiune MQTT.

Testele de limită verifică separat acceptarea a 2.000.000.000 de octeți și refuzul valorii imediat superioare pe ruta prin internet. Proba de volum în memorie limitată a folosit 2.147.483.719 octeți sintetici pentru motorul de transfer local. Nu s-a transferat un fișier de 2 GB prin rețeaua unui operator.

## Ce necesită încă dispozitive reale

1. Verifică întâi un PDF mic folosind două rețele mobile, apoi o înregistrare video mai mare. Compară dimensiunea și suma SHA-256. Verifică funcționarea pe dispozitive cu adrese partajate de operator, cu și fără un server TURN configurat.
2. Anulează în selectorul de destinație și în timpul transferului. Repetă cu puțin spațiu liber și la pierderea rețelei. Furnizorii de fișiere pot lăsa o copie incompletă.
3. Verifică pe telefoanele proprii un apel în paralel, blocarea ecranului și revenirea din fundal. Android poate suspenda aplicația. Transferurile nu au reluare automată.
4. Pe Wi-Fi local verifică un transfer de peste 2 GB. Confirmă că pierderea legăturii nu mută transferul pe date mobile.

Testele automate nu înlocuiesc o evaluare independentă a securității, măsurătorile pe rețele mobile și validarea bibliotecii WebRTC pe dispozitivele țintă.
