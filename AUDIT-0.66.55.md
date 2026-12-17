# Verificarea pornirii video în Messenger 0.66.55

## Defect reprodus

În versiunea 0.66.54, o estimare Wi-Fi de sub 600 kbps, o întârziere de cel puțin 350 ms sau pierderile de pachete puteau bloca pornirea camerei. Apăsarea era respinsă înainte ca aplicația să solicite acces la cameră. O măsurătoare inițială lentă putea rămâne valabilă aproximativ două minute, deoarece probele mai dese depindeau de trimiterea de cadre video.

Am rulat aceeași simulare cu logica de apel din cele două versiuni. După 20 de secunde de voce cu pachete autentificate, am apăsat camera o singură dată. Estimarea inițială a fost de 87 kbps și 1.500 ms. Apoi am simulat revenirea la 9.000 kbps și 20 ms, păstrând apelul activ. Aceste valori sunt date de test. Din captura unui apel se poate identifica rata audio aleasă de aplicație, dar nu se pot deduce viteza locală, întârzierea exactă sau transportul selectat în versiunea veche.

| Observație | 0.66.54 | 0.66.55 |
|---|---|---|
| Rata audio la apăsare | 12 kbps | 12 kbps |
| Răspuns la prima apăsare | Refuz din cauza rețelei | Verificare în curs |
| Porniri ale camerei după revenire | 0 | 1 |
| Rata audio după revenire | 32 kbps | 32 kbps |
| Loturi audio redate după 24 de secunde simulate | 24 | 24 |

## Ce s-a schimbat

- Android poate măsura din nou legăturile Wi-Fi către nodul interlocutorului înainte de activarea camerei. Solicitările trimit o probă de 16 KiB pe fiecare legătură eligibilă. Nu trimit conținut de la cameră. Intervalul minim între probele solicitate pe aceeași legătură este de două secunde. Un răspuns întârziat cu identificator nepotrivit este ignorat.
- Când video este blocat, verificarea periodică poate rula la 12 secunde și pe telefonul care doar primește. O cerere explicită poate aștepta până la nouă secunde, cu verificări la interval de trei secunde și timp rezervat pentru ultimul răspuns. Dacă singura legătură este Bluetooth, cererea poate relansa descoperirea LAN cel mult o dată la 20 de secunde. O configurație care impune manual un anumit transport este respectată.
- Apelul poate porni cu imagini mici pe o legătură Wi-Fi marginală, de la 180 kbps și sub 650 ms, dacă a primit voce autentificată în ultimele 1,5 secunde. Frecvența și dimensiunea cadrelor sunt limitate. Două intervale consecutive cu cel puțin două pachete pierdute și pierderi de minimum 30% opresc video pe această rută. O legătură întreruptă nu este tratată ca o rută video.
- Butonul permite anularea verificării. Anularea, expirarea, închiderea apelului și trecerea la modul exclusiv audio invalidează cererea. Nu se deschide automat camera interlocutorului. Permisiunea Android rămâne obligatorie.
- Lângă durata apelului apare legătura locală folosită. O trecere confirmată pe internet are prioritate în interfață, inclusiv în timpul recuperării prin MQTT. Nu se transferă cadre video prin Bluetooth sau LoRa.

## Verificări și limite

Testele din `test/call_recovery_test.dart` acoperă apăsarea butonului în interfața de apel, anularea, expirarea, permisiunile, pachetele neautentice, pierderile, redarea la celălalt capăt și trecerea de pe Bluetooth pe Wi-Fi. Testele JVM din `VideoProbeTest.kt` verifică selecția transporturilor și intervalele dintre probe.

Într-o verificare separată cu un server SMP local și două conexiuni WebRTC prin aiortc, am simulat o măsurătoare slabă pe ambele telefoane, o singură apăsare pe cameră, revenirea și pierderea ulterioară a rețelei locale. Apelul a continuat cu același identificator și același moment de început. Ambele instanțe au primit imagine prin WebRTC după activarea separată a camerelor.

Au trecut 1.032 de teste Flutter și 225 de teste JVM. Analiza Dart pentru lib, test, tool/simplex și verificarea H.264 nu a semnalat probleme.

Am verificat pachetul Android de test pe cele trei arhitecturi. Certificatul este cel de test folosit pentru 0.66.54, iar permisiunile și resursele pictogramei au rămas neschimbate. Verificarea DEX nu a identificat referințe la Google Play Services, Google Play sau Firebase. D8 a avertizat că din biblioteca Android de referință lipsesc unele superclase Java. Pachetul păstrează resurse și biblioteci precompilate din Ripplo 0.64.0, SimpleX Chat 7.1.7 și WebRTC SDK 144.7559.15.

Camerele și conexiunea LAN au fost simulate. Verificarea pe două telefoane fizice, descoperirea Android pe un router real și comportamentul pe o rețea care izolează clienții rămân de confirmat.

SHA-256 pentru APK

```text
dbd1b10c6efd8bf65a04cb5aa2a680a5b4bdc294725231bd22f1a654e0a9c462
```
