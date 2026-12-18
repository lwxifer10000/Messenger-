# Messenger 0.66.87 · Verificări și limite

Versiune de test pentru Android 12+ ARM64. Am verificat codul, interfața Flutter și APK-ul semnat. Valorile de semnal, coordonatele și unghiurile din teste sunt simulate. Nu am instalat pachetul pe telefoane fizice.

## Reacții

- [Catalogul comun](lib/core/reactions.dart) cuprinde 144 de simboluri. Toate cele șase reacții rapide se află în el. Marcajul intern care retrage o reacție rămâne valid pentru protocol și este exclus din interfață.
- [Galeria](lib/ui/components/chat_tools.dart) reutilizează aceleași categorii și [animații](lib/ui/components/animated_symbol.dart) pentru mesaje și reacții. Simbolurile rapide sunt desenate în Flutter. Opțiunea Android de reducere a animațiilor este respectată.
- [Testele meniului](test/message_actions_test.dart) verifică selectarea, schimbarea categoriei, păstrarea ciornei, înlocuirea unei reacții și eliminarea ei. [Testele interfeței](test/proximity_test.dart) acoperă mesaje de grup pe un ecran îngust, cu font mărit.

## Bluetooth

- [Android](android/app/src/main/java/io/github/nahida4479/ripplo/bridge/PeerRanging.kt) solicită măsurători Wi-Fi RTT numai printr-o conexiune Wi-Fi Aware existentă la un contact care are și Bluetooth activ. Funcția depinde de echipamente, conexiuni și permisiunile acordate anterior. Calibrarea nu cere coordonatele GPS.
- Pentru calibrare se folosesc distanțe de la 1,5 la 15 m, cu precizia verificată și măsurători ale semnalului la cel mult 900 ms distanță în timp. [Radarul](lib/ui/components/bluetooth_radar.dart) cere trei probe coerente. Dacă măsurarea lipsește, estimarea standard poate avea erori mari, mai ales prin pereți. Ajustarea manuală folosește cinci probe.
- [Referința locală](lib/data/bluetooth_references.dart) este asociată profilului și contactului recunoscut. Se păstrează valoarea de referință și metoda de calibrare. Datele de calibrare sunt excluse din export și restaurare. [Testele](test/bluetooth_references_test.dart) verifică și resetarea, reîncărcarea și izolarea identităților.

## Busola și LoRa

- [Cadranul](lib/ui/components/friend_dial.dart) separă nordul de destinație și calculează virajul scurt peste 0°. Un semnal radio, singur, nu oferă un unghi. Fără o orientare validă, acul dispare. Fără o poziție locală, busola se poate orienta după nordul magnetic. Cu poziție locală, Android corectează declinația magnetică.
- [Caută persoane](lib/ui/views/find_friend_view.dart) folosește ultimul punct explicit trimis de contactul ales prin scurtătura Bluetooth. Am verificat că un punct trimis ulterior de pe propriul telefon nu îl înlocuiește.
- [Harta Meshtastic](lib/ui/components/radio_atlas.dart) actualizează ținta la primirea coordonatelor unui nod. [Testele](test/radio_atlas_test.dart) simulează deplasarea nodului, dispariția coordonatelor și deconectarea stației. Mesajele radio cu coordonate rămân puncte fixe. Pozițiile fără oră sau mai vechi de două ore sunt semnalate. După activarea GPS-ului local, [busola LoRa](lib/ui/components/radar.dart) solicită următoarea poziție după cinci secunde și înlătură poziția nereînnoită după 15 secunde. Trecerea în fundal oprește solicitările.
- Verificările cu date simulate nu măsoară precizia pe teren a telefonului, a distanței Bluetooth sau a unei stații LoRa.

## Pachetul Android

Analiza Dart nu a găsit probleme. Au trecut **1.096 teste Flutter** și **19 teste JVM** din [PeerRangingTest](android/app/src/test/java/io/github/nahida4479/ripplo/bridge/PeerRangingTest.kt), [RestorePolicyTest](android/app/src/test/java/io/github/nahida4479/ripplo/data/RestorePolicyTest.kt), [NavigationReadingsTest](android/app/src/test/java/io/github/nahida4479/ripplo/NavigationReadingsTest.java) și [DocumentIOTest](android/app/src/test/java/io/github/nahida4479/ripplo/bridge/DocumentIOTest.kt). Am recompilat codul Flutter AOT pentru ARM64 și modulul Java/Kotlin, apoi am refolosit resursele și bibliotecile din [pachetul de bază](README.md#apk-de-test). Compilarea Android a emis avertismente pentru API-uri depreciate și pentru clase de bază din bibliotecile folosite de D8. Am verificat semnătura, arhitectura, versiunile, lipsa componentelor de telefonie și egalitatea permisiunilor cu 0.66.86.

- APK de 72.978.533 octeți
- SHA-256 al APK-ului `9498f7b34065d40dae5e680a2ceae83780a0959184aaac8823973ec2c5c12253`
- SHA-256 al certificatului `9fec8def5509917e6a1abb0a018e56691df9f3e034ae832ffd2204306fb532d6`
