# Verificări tehnice pentru Messenger 0.66.65

## Problema investigată

În 0.66.64, canalul de date inițial și serviciul video ignorau evenimentele individuale cu adrese ICE și se bazau pe descrierea locală WebRTC. O descriere fără candidați utilizabili putea opri negocierea chiar dacă existau adrese în evenimente. Mesajul despre STUN putea apărea și când descrierea sesiunii nu trecea verificările. Aceste constatări explică posibile căi de eșec. Fără o reproducere pe dispozitiv nu se poate determina cauza exactă a apelului raportat.

## Corecții

- Fiecare sesiune își păstrează candidații ICE primiți separat, îi asociază cu secțiunea media corectă și îi combină cu descrierea locală. Înregistrările duplicate sau retrase sunt eliminate.
- Finalizarea descoperirii lasă un interval pentru ultimele evenimente. Dacă nu există încă o adresă utilizabilă, sesiunea așteaptă până la limita de timp. WebRTC poate încerca și ruta implicită a sistemului.
- Regulile de validare sunt aplicate după combinare. O conexiune LAN exclude candidații publici și releele. Modul exclusiv TURN păstrează restricția și elimină adresele asociate.
- Testul STUN creează o sesiune izolată, fără ofertă către contact. Rezultatul pozitiv cere un candidat de tip `srflx`. Mesajele disting erorile de pornire, de negociere, de descoperire și de transport. Evenimentele de diagnostic transmit categorii, fără adrese, parole sau descrieri SDP.

## Rezultate

- Analiza statică Dart a trecut. Au trecut 979 de teste Flutter și 235 de teste JVM.
- [Testul local WebRTC](tool/webrtc/README.md) a folosit biblioteca WebRTC pentru Linux, doi participanți pe aceeași mașină și clasele Kotlin din compilarea aplicației. Au trecut trei conexiuni pe canalul de date și trei conexiuni cu sunet și video sintetic în ambele sensuri, cu descrieri complete și cu adrese primite separat. Testul verifică recepția cadrelor, fără măsurarea calității sau latenței pe telefoane.
- Un serviciu STUN local de test a returnat o adresă sintetică. Filtrul a păstrat adresa pentru politica de internet și a eliminat-o pentru LAN. Nicio conexiune media nu a fost inițiată spre adresa sintetică.
- APK-ul de test folosește Flutter AOT, DEX recompilat, resursele și bibliotecile pachetului 0.66.64. Semnătura a fost verificată cu același certificat de test. Codul este 6665, Android minimum 31, ABI exclusiv ARM64. Segmentele native au aliniere de cel puțin 16 KiB.

## Limite

Nu au fost testate camera fizică și serviciul media pe două telefoane Android, Pixel 10a, rețeaua operatorului, serviciul STUN public sau un cont TURN extern. Apelurile prin internet pot necesita un furnizor TURN, inclusiv după un test STUN reușit. Pentru validarea practică, verifică ambele direcții pe Wi-Fi local, între Wi-Fi și date mobile, apoi între două conexiuni mobile.
