# Messenger 0.66.51 · Testarea apelurilor între date mobile și Wi-Fi

## Cauza rezoluției reduse

În 0.66.50, MQTT și WebRTC blocau HD la un timp dus-întors mai mare de 120 ms. Un al doilea prag limita ritmul la cel mult 10 fps. Acest comportament apărea chiar dacă viteza de transmisie era suficientă și întârzierea stabilă. Pe MQTT, măsurarea include legătura fiecărui participant cu releul comun.

În 0.66.51 am păstrat timpul real în detaliile apelului. Pe fiecare rută, aplicația urmărește creșterea întârzierii față de minimul celor mai recente opt măsurători efectuate în timpul transmisiei video. Trei răspunsuri favorabile permit trecerea la HD, iar cinci permit ritmul maxim. Aplicația poate păstra HD până la 320 ms dus-întors când legătura este stabilă. O creștere persistentă, o măsurătoare expirată sau pierderile pot reduce calitatea mai devreme.

Când transmisia HD este deja stabilă, Messenger abandonează un cadru pe care nu îl poate trimite imediat. Dacă următorul refuz apare în mai puțin de 1,5 secunde, reduce și rezoluția. Refuzul unui pachet de voce anulează imediat treapta HD. Nu se retransmit cadre video vechi.

## Comparația pe aceleași conexiuni simulate

Am rulat două instanțe Messenger, una configurată pentru date mobile și cealaltă pentru Wi-Fi. Testele au folosit două surse video simulate, sunet Opus în ambele sensuri și cadre JPEG de 40.660 de octeți la 1280 × 720 pentru treapta HD. La treapta inferioară, camera simulată a returnat un JPEG de 4.187 de octeți. Rezoluția reală la această treaptă depinde de dispozitiv.

- Prin SimpleX, două instanțe SimpleX Chat 7.1.7 și un server SMP local au realizat semnalizarea. Am folosit aiortc pentru WebRTC, cu 100 ms adăugate la livrarea fiecărui mesaj în fiecare direcție.
- Pe MQTT, serverul local Mosquitto 2.0.21 a folosit TLS. Am introdus 40 ms pe fiecare segment unidirecțional dintre client și releu, cu o limită de 16 Mbps pe segment. Un răspuns complet parcurge patru segmente.

| Rută | 0.66.50 | 0.66.51 după stabilizare |
|---|---|---|
| MQTT | Treapta intermediară, 10 fps | 720p, până la 20 fps |
| SimpleX cu WebRTC | Treapta intermediară, 10 fps | 720p, aproximativ 23–24 fps |

În prima probă comparativă, ultimele opt citiri la o secundă au indicat 20 fps primite prin MQTT la 238–264 ms. WebRTC a indicat 23–24 fps la 206–215 ms. Ținta audio a fost 48 kbps pe ambele rute. Valorile descriu cadrele primite de aplicație. Ritmul de redare pe ecran poate fi diferit.

## Reducerea temporară a vitezei

Într-o probă MQTT separată am redus limita de la 16 la 4 Mbps timp de patru secunde, apoi am restabilit-o. O primă rulare a depășit limita de 30 de secunde a testului. Cu timp suficient pentru tot scenariul, am observat că o singură scriere refuzată putea anula creșterea calității, inclusiv după revenirea vitezei. Am corectat această reacție și am repetat proba.

În ultima probă de 32 de secunde, calitatea a variat și după revenirea vitezei. Ambele camere simulate au atins din nou treapta HD. În ultimele opt intervale, expeditorul a transmis 18–20 fps. Apelul a rămas activ, iar cele două instanțe au decodificat sunet. Testul nu exclude pauzele perceptibile sau întârzierile temporare.

## Cameră și fereastră flotantă

Corecția de 180° se aplică o dată în orientarea cadrului transmis. Testul Kotlin acoperă combinațiile dintre patru orientări ale senzorului, patru orientări ale ecranului și cele două camere. Oglindirea locală rămâne independentă. Pe telefoanele care aveau deja imaginea corectă fără această ajustare, rotația permanentă poate inversa imaginea.

Pe Android compatibil, Messenger pregătește modul Imagine în imagine în timpul apelului video activ. Sistemul alege colțul de afișare. Ascunderea ferestrei oprește camera și păstrează sunetul. Între clienți actualizați, o cerere criptată suspendă și trimiterea imaginii de la interlocutor. Cererea se reînnoiește la patru secunde și expiră după opt secunde fără reînnoire. Dacă interlocutorul folosește o versiune veche, traficul video primit poate continua.

Serviciul de voce păstrează notificarea și acțiunea de închidere. Dacă Android distruge activitatea după ascunderea ferestrei, Messenger poate păstra motorul Flutter pentru sesiunea de voce curentă și îl poate reutiliza la revenire. Eliminarea obișnuită a aplicației fără o sesiune PiP oprește serviciul. Am verificat separat comenzile asociate altei sesiuni, revenirea în aplicație, lipsa repornirii automate a camerei și încheierea explicită a apelului.

## Variații între rulări

În timpul compilării și al testelor paralele, cele două probe de transmisie au ratat ținta de 48 kbps pe unul dintre telefoanele simulate. Rata a scăzut la 20 kbps. Într-o repetare, WebRTC a trecut proba, iar pe MQTT o singură direcție a păstrat HD la sfârșitul celor 15 secunde. Aceste rezultate arată că viteza conexiunii, luată separat, nu poate garanta calitatea maximă.

În ultima rulare separată de compilare și de suita Flutter, ambele probe au ajuns la HD în ambele direcții și la ținta de 48 kbps pentru Opus. Ultima citire a arătat 24 fps primite prin WebRTC și 18 fps primite prin MQTT. MQTT a avut și intervale de 10 fps la rezoluție mai mică înainte să recupereze HD. Sacadările rămân posibile.

## Pachetul Android

Au trecut 1.002 teste Flutter și 215 teste JVM. Analiza Dart pentru lib, test și tool/simplex a trecut fără probleme. Probele de transmisie și de reducere a vitezei sunt separate de aceste suite.

Pachetul Android de test are codul 6651 și același certificat de test ca 0.66.50. Nu s-au adăugat permisiuni. Aplicația păstrează cele 24 de resurse ale pictogramei. Verificarea DEX nu a identificat referințe la Google Play Services, Google Play sau Firebase. Am verificat eliminarea butonului de rotație și prezența codului nativ pentru continuarea apelului audio.

D8 a avertizat că din biblioteca Android de referință lipsesc unele superclase Java. Fișierul classes6.dex din APK corespunde celui compilat. Pachetul păstrează resurse și biblioteci precompilate din Ripplo 0.64.0, SimpleX Chat 7.1.7 și WebRTC SDK 144.7559.15.

Testele nu includ instalarea pe două telefoane fizice, imaginea reală a camerelor, poziția ferestrei aleasă de Android, închiderea acesteia pe diferite implementări Android, rețele 4G sau 5G reale, TURN ori relee publice. Oprirea procesului de către sistem poate întrerupe apelul.

SHA-256 pentru APK

```text
72117e5053cfd522d2d9d05dcd867de6dae640e33a8d45056878a6f7f08403b2
```
