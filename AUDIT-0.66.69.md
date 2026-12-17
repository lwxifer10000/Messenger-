# Verificări tehnice pentru Messenger 0.66.69

## Actualizare pe Android

- Pachetul `org.meshchat.messenger` are codul de versiune 6669, SDK minim 31 și SDK țintă 36. Furnizăm numai ARM64.
- Verificarea manuală revalidează lista GitHub inclusiv după amânarea unei oferte. Dacă versiunea instalată a ieșit din primele 30 de rezultate, aplicația verifică separat eticheta ei înainte să ofere o versiune de test. Dacă nu poate confirma canalul, păstrează filtrul pentru versiuni stabile.
- Verificarea programată Android se face pe o rețea necontorizată, în funcție de baterie și de programarea sistemului. Pentru versiunile de test, aplicația notifică utilizatorul și așteaptă alegerea lui.
- Sunt permise numai adresele HTTPS din depozitul proiectului pentru numele exact al fișierului și eticheta versiunii. APK-ul poate fi oferit ca fișier al versiunii sau prin ramura `downloads`. Verificarea SHA-256 detectează o descărcare incompletă ori modificată. Certificatul este comparat separat cu cel al aplicației instalate. Un pachet diferit, o semnătură străină sau un cod de versiune egal ori mai mic blochează instalarea.
- Android solicită confirmarea pentru actualizarea manuală. După revenirea din setările pentru instalare, aplicația verifică permisiunea reală. Dacă utilizatorul a refuzat, nu redeschide setările în buclă.
- [Testele actualizatorului](test/services/updater_test.dart) acoperă selecția versiunii, proveniența pachetului, arhitectura și integritatea. [Testele interfeței](test/views/settings_update_row_test.dart) verifică butonul, progresul și etapa de confirmare la 320, 360 și 412 dp.

## Pictograme de livrare

[Semnele originale](https://github.com/signalapp/Signal-Android/tree/a5642218c72b961f98ebc60be5b2255c04f171cb/app/src/main/res/drawable) din Signal Android, publicate de Signal Messenger, LLC și colaboratori sub GNU AGPLv3, au fost convertite în [trasee Flutter](lib/ui/components/signal_receipt_paths.dart). Fișierele folosite sunt `symbol_messagestatus_sending_24.xml`, `symbol_messagestatus_sent_24.xml` și `symbol_messagestatus_delivered_24.xml`.

[DeliveryStatusView](https://github.com/signalapp/Signal-Android/blob/a5642218c72b961f98ebc60be5b2255c04f171cb/app/src/main/java/org/thoughtcrime/securesms/components/DeliveryStatusView.java) folosește un spațiu fix de 20 dp. În Messenger, simbolul de 12 × 12 dp și perechea de 18 × 12 dp se aliniază la capătul aceluiași spațiu. În timpul trimiterii active, cercul punctat se rotește în 1,5 secunde. La schimbarea stării, tranziția durează 100 ms. Setarea Android de reducere a animațiilor este respectată.

[Testele](test/message_receipt_test.dart) verifică alinierea, dimensiunile, atingerea bifei și separarea între preluarea de către releu și confirmarea destinației. Simbolurile folosesc culorile temei Messenger. Nu am introdus telemetrie sau confirmări de citire. [Captura de interfață](test/goldens/messenger-bife69-dark.png) provine dintr-un test Flutter cu mesaje simulate.

## Rezultate și limite

Analiza statică Dart a trecut. Au trecut **1 007 teste Flutter și 249 de teste JVM**.

Am verificat arhiva APK, manifestul și semnătura cu Android apksigner. Certificatul de test coincide cu cel din 0.66.68. Față de versiunea anterioară, fișierele schimbate sunt manifestul, codul Android recompilat, biblioteca Flutter a aplicației și metadatele de semnare. APK-ul nu adaugă servicii Google Play sau Firebase.

- SHA-256 al certificatului de test `9fec8def5509917e6a1abb0a018e56691df9f3e034ae832ffd2204306fb532d6`
- SHA-256 al APK-ului `a53f880da4a93654c2f9b41934de78baa1ab33065f4d5a749b47fdb3e2cbb02a`

Testele folosesc un instalator simulat pentru apelurile Flutter. Nu am avut un telefon fizic sau un emulator Android ARM64 pentru a verifica dialogul sistemului, acordarea permisiunii, instalarea efectivă și păstrarea conversațiilor după repornire. Raportul de livrare SMS depinde de operator.
