# Apeluri audio și video în grupuri mici

Stare experimentală pe ramura ultra/group-calls, pornind de la 8d5c3e1. Fără schimbări de versiune, semnare, schemă a bazei de date sau migrare a conversațiilor.

## Utilizare în laborator

1. Instalează aceeași implementare pe trei sau patru dispozitive de test. Fiecare pereche trebuie să aibă contacte de încredere în Messenger și o legătură locală Wi-Fi disponibilă. Toți trebuie să aibă conversația de grup și aplicația deschisă. Grupurile de anunțuri sunt excluse.
2. În antetul grupului alege apelul audio sau video. Selectează doi sau trei invitați. Selecția tuturor apare atunci când întreaga listă eligibilă încape în apel. Un contact vizibil pentru inițiator poate fi inaccesibil celorlalți.
3. Acceptarea activează microfonul. Camera invitaților se pornește separat. În apelul video, inițiatorul solicită pornirea camerei la stabilirea legăturilor. Participanții pot opri microfonul, camera sau comuta camera. Inițiatorul poate deconecta o persoană după confirmare, fără a o elimina din grup.
4. Numai inițiatorul poate cere înregistrarea. Alege 1, 7, 14 sau 30 de zile, implicit 7. Acordul inițiatorului și al fiecărui invitat este necesar pentru fiecare cerere. După acordul tuturor, inițiatorul trebuie să apese „Pornește înregistrarea” în intervalul de 30 de secunde de la cerere. Acordul singur nu pornește capturarea. REC și oprirea rămân în antet. Un refuz, o retragere sau modificarea participanților oprește cererea sau înregistrarea. După o plecare, un nou apel este necesar pentru o nouă înregistrare.
5. În fila Apeluri, deschide lacătul și autentifică-te pe dispozitivul inițiatorului pentru redare sau ștergere. Nu se înregistrează apeluri individuale.

## Implementare și limite

- GroupCalls folosește semnalizare gc1 prin canalele Signal ale contactelor existente. Fiecare pereche primește chei noi, distincte pe direcții. Mesajele de comandă sunt verificate față de apel, grup, lista inițială și identitate. Cadrele folosesc sealFrame și openFrame, cu secvențe verificate per sursă și tip. Nu este o implementare MLS sau SFrame.
- GroupMedia și GroupPlayout folosesc Opus mono 48 kHz, decodoare independente și AudioTrack. Camera2 furnizează imagini JPEG de cel mult 640 × 480, cu interval solicitat de 165 ms. Rezultatul este video cu frecvență redusă, dependent de dispozitiv. Încărcarea crește cu numărul de legături directe.
- Media folosește pachete APP de tip 7 prin LAN, Wi-Fi Direct sau Aware, dacă există deja legături. Politica TURN exclusiv, modul numai radio și dezactivarea proximității blochează inițierea. Apelurile se închid la trecerea aplicației în pauză. Pragurile sunt 40 s la conectare, 12 s fără cadre după stabilire și verificări la interval de 2 s. Plecarea semnalizată permite celorlalți să continue. Pierderea completă a unui participant poate opri sesiunea.
- Fiecare solicitare de acord are un identificator nou. Un acord fără decizie expiră după 30 s. Un răspuns întârziat nu redeschide solicitarea. Mesajele de control și semnalele periodice propagă oprirea. Întreruperea rețelei poate întârzia oprirea la distanță. Vezi THREAT_MODEL.md.
- CallArchive scrie segmente autentificate cu o cheie aleatoare per înregistrare, protejată de Vault. Un marcaj final autentificat precedă publicarea locală a fișierului. Fișierele .part sunt ignorate și curățate la pornire. Limitele de protecție la scriere sunt aproximativ 512 MiB de conținut și 4 ore. Redarea verifică fiecare segment înainte de utilizare. Un antet ilizibil produce avertisment și este păstrat separat de lista redabilă.
- Fișierele rămân în directorul privat group-recordings. Expirarea se verifică la listare și în timpul redării. Curățarea are loc la pornire și orar cât timp aplicația rulează. Un antet imposibil de decriptat nu permite determinarea expirării.
- Rămân de implementat internetul pentru grupuri, adăugarea în timpul apelului, reintrarea, reconectarea, apelurile în fundal, integrarea în istoric, rolurile avansate, vorbitorul activ, focalizarea, PiP și chatul simultan. Nu există verificare fizică a mixării, ecoului, sincronizării, orientării camerei, consumului sau latenței.

## Reproducerea verificărilor

Cu Flutter 3.50.1 și libopus.so.0 pe Linux, din rădăcina proiectului

```sh
flutter pub get --enforce-lockfile
flutter analyze --no-pub
TZ=Europe/Warsaw flutter test --no-pub test/group_calls_test.dart test/views/group_call_test.dart tool/group_audio_test.dart
```

- SIMULATED. Trei și patru instanțe Core în același proces, rețea și captură simulate. Au fost testate audio și video, oprirea microfonului, cadrele JPEG identice la recepție și în arhivă, refuzul, unanimitatea, retragerea, plecarea și deconectarea. Verificarea camerei și a ieșirii Android pe hardware rămâne obligatorie.
- PASS pe gazdă. Fișiere temporare reale, verificări la modificarea conținutului, cheie greșită, fișier incomplet, antet deteriorat, expirare și ștergere. Testul separat cu libopus codifică, arhivează și decodează trei piste intercalate de 300, 500 și 700 Hz. Verifică numărul de eșantioane și separarea spectrală la limita canalului Android.
- FIXED în testul de interfață. Înainte de 63e8e86 un acord rămânea în așteptare dacă se pierdea decizia inițiatorului. După 31 s simulate, cererea expiră, apelul continuă și comanda întârziată este ignorată. Verificări în ambele teme.
- BLOCKED pe hardware. Vezi HW12–HW14 din ULTRA_DEVICE_MATRIX.md. Sunt necesare dispozitive Android reale și o revizuire independentă înainte de lansare.

## Repere vizuale și rezultate locale

În [invitație](../test/goldens/group-invite-dark.png), [cererea de acord](../test/goldens/group-consent-dark.png) și [înregistrarea activă](../test/goldens/group-recording-dark.png) apar date sintetice randate de Flutter. Există și referințe pentru tema luminoasă. După a2c07e1, textul REC apare numai pentru o înregistrare activă.

Înaintea ultimelor retușuri vizuale au trecut 223 de teste locale de regresie, inclusiv recuperarea apelurilor individuale. Pe a2c07e1 au trecut analiza și 19 teste locale pentru grupuri, interfață, traduceri și piste Opus. Suitele se suprapun. Testul libopus din tool se execută separat de suita Flutter implicită.

## Verificarea finală a codului a2c07e1

- [GitHub Actions, regresii](https://github.com/lwxifer10000/Messenger-/actions/runs/51034149339) a trecut cu analiza fără probleme, 1.279 de teste Flutter, 23 de teste de stres și 9 teste Python pentru SQLite și distribuție.
- [GitHub Actions, Android](https://github.com/lwxifer10000/Messenger-/actions/runs/51034149292) a compilat APK-ul full Release ARM64 de 87,4 MB fără credențiale de semnare și a trecut testele JVM. APK-ul de verificare nu este un pachet de actualizare. Nu există un release nou pentru această etapă.
