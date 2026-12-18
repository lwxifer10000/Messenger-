# Messenger 0.66.86 · Verificări și limite

Versiune de test pentru Android 12+ ARM64. Am verificat codul, interfața Flutter și APK-ul semnat. Valorile de semnal, coordonatele și unghiurile din teste sunt simulate. Nu am instalat pachetul pe telefoane fizice.

## Radar Bluetooth

- Am reprodus un salt de la 1 m la 10 m după o singură citire anormală în perechea inițială de valori de −59 și −103 dBm. După corecție, prima estimare rămâne la 1 m. Două citiri consecutive de −81 dBm după un semnal constant de −59 dBm duc estimarea la 10 m.
- [Clientul Android](android/app/src/main/java/io/github/nahida4479/ripplo/bridge/BluetoothProximity.kt) acceptă o singură cerere RSSI simultană pe conexiune și măsoară vechimea de la cerere. [Radarul](lib/ui/components/bluetooth_radar.dart) cere date la aproximativ 1,1 secunde când există utilizatori vizibili, filtrează până la cinci valori recente și elimină semnalul expirat la 4,8 secunde.
- La [calibrare](docs/messenger-0.66.86-bluetoothCalibrate.png), mediana a cinci măsurători devine referința la un metru dacă minimum patru sunt la cel mult 4 dB de mediană și mediana este între −90 și −25 dBm. Oprirea măsurătorilor sau pierderea semnalului șterge calibrarea din memorie. Nu se scriu valori pe disc și nu se transmite calibrarea contactului.
- În [testele cu date simulate](test/proximity_test.dart), o diferență constantă de 11 dB între telefoane a mutat estimarea inițială de la 1 m la 3,16 m. Calibrarea a compensat această diferență în modelul de test. Aceasta nu este o măsurătoare a preciziei în teren. Obstacolele, poziția telefonului și puterea de emisie afectează în continuare distanța. RSSI nu oferă direcția persoanei.

## GPS și orientare

- [Modulul Android](android/app/src/main/java/io/github/nahida4479/ripplo/ChatLocationPlugin.java) elimină pozițiile anterioare cererii și cele fără o precizie validă. La o rază raportată de cel mult 6 m, răspunde imediat. În caz contrar, compară citirile timp de cel mult 3,5 secunde de la prima poziție validă, în limita totală de 45 de secunde.
- În [Caută persoane](lib/ui/views/find_friend_view.dart) o nouă cerere GPS pornește la 5 secunde după primirea răspunsului anterior. Dacă răspunsul următor întârzie, poziția locală expiră la 15 secunde. [Testele](test/find_friend_test.dart) acoperă inclusiv oprirea la schimbarea modului și retragerea unui punct. Poziția destinatarului este punctul din mesaj, cu data trimiterii acestuia.
- [Filtrul pentru busolă](android/app/src/main/java/io/github/nahida4479/ripplo/NavigationReadings.java) atenuează oscilațiile mici pe arcul cel mai scurt, inclusiv la trecerea prin nord. Respinge orientarea când partea de sus a telefonului este aproape verticală sau când Android raportează o eroare mai mare de 30°. După două secunde fără date, cadranul se fixează cu nordul în sus. Acul indică nordul magnetic în modul Bluetooth. Cu GPS și un punct selectat, direcția se calculează folosind nordul geografic.

## Pachetul Android

Analiza Dart nu a găsit probleme. Au trecut **1.051 teste Flutter** și **13 teste JVM** din [NavigationReadingsTest](android/app/src/test/java/io/github/nahida4479/ripplo/NavigationReadingsTest.java) și [DocumentIOTest](android/app/src/test/java/io/github/nahida4479/ripplo/bridge/DocumentIOTest.kt). Am recompilat codul Flutter AOT pentru ARM64 și modulul Java/Kotlin, apoi am refolosit resursele și bibliotecile din [pachetul de bază](README.md#apk-de-test). Compilarea Android a emis avertismente pentru API-uri depreciate și pentru clase de bază din bibliotecile folosite de D8. Am verificat semnătura, arhitectura, versiunile, lipsa componentelor de telefonie și egalitatea permisiunilor cu 0.66.85.

- APK de 72.958.052 octeți
- SHA-256 al APK-ului `15247e1e9113aaec0313b65a552763d82e7e4792bc3c9b367c6a7666d5f7077b`
- SHA-256 al certificatului `9fec8def5509917e6a1abb0a018e56691df9f3e034ae832ffd2204306fb532d6`
