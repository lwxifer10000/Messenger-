# Verificări tehnice pentru Messenger 0.66.70

## Conversații și atașamente

[Panoul](lib/ui/components/composer_panel.dart) se deschide sub câmpul de scriere. Cele patru acțiuni sunt Galerie, Fișier, Contact și Locație. În modul orizontal, când spațiul este redus, previzualizările atașamentelor deja pregătite reapar după închiderea panoului. În acest caz, butonul pentru trimitere reapare odată cu ele.

[Interfața Android](android/app/src/main/java/io/github/nahida4479/ripplo/bridge/ComposerMedia.kt) citește lista de fotografii și clipuri recente numai când este deschis panoul și există acces. Android 12 folosește permisiunea de citire a stocării limitată la SDK 32. Pe Android 13 și mai nou se folosesc permisiunile pentru imagini și clipuri, inclusiv selecția parțială din Android 14. Lista este limitată la 24 de elemente. Miniaturile se încarcă pe măsură ce intră în zona vizibilă sau în apropierea ei. Deschiderea panoului nu declanșează o cerere de permisiune. Selectorul Android funcționează și după refuz.

Pentru fotografiere sau filmare, Messenger deschide aplicația de cameră Android cu acces temporar la un fișier din memoria cache. Fișierul urmează calea de transfer folosită de galerie. Capturile abandonate rămase în memoria cache după întreruperea procesului pot fi curățate la o nouă captură după 24 de ore.

[Contactul](lib/ui/components/shared_phone.dart) se trimite după confirmare ca nume și număr în textul mesajului. La primire, doar un mesaj complet care respectă formatul și conține un număr valid oferă acțiunea de salvare. Numele afișat provine de la expeditor. Salvarea în agenda Android trebuie confirmată de utilizator.

[Pictogramele](lib/ui/components/signal_composer_paths.dart) sunt adaptate din [Signal Android](https://github.com/signalapp/Signal-Android/tree/a5642218c72b961f98ebc60be5b2255c04f171cb), Signal Messenger, LLC și colaboratori, sub licența GNU AGPLv3. Fișierul indică sursa și numele resurselor vectoriale folosite.

## Rezultate și limite

Analiza statică Dart a trecut. Au trecut **1 017 teste Flutter și 250 de teste JVM**.

- [Testele barei](test/composer_panel_test.dart) acoperă cele două teme, ecrane înguste, orizontale și de tabletă, selectarea unui clip recent, comanda camerei foto și video, anularea distribuirii unui contact, fișierele în grup și refuzul accesului la miniaturi.
- [Testele pentru locație](test/chat_location_test.dart) verifică accesul din chat, coordonatele, anularea și confirmarea explicită.
- [Captura barei](test/goldens/messenger-compose70-dark.png) și [captura panoului](test/goldens/messenger-panel70-dark.png) au fost generate din interfața Flutter cu date de test. Selectoarele Android au fost simulate. Nu a fost disponibil un telefon sau un emulator ARM64 pentru a verifica dialogurile sistemului, capturarea efectivă a imaginii și sunetului, gesturile de înregistrare ori instalarea pe dispozitiv.

## APK de test

Pachetul `org.meshchat.messenger` are codul 6670, SDK minim 31, SDK țintă 36 și biblioteci exclusiv ARM64. Am recompilat codul Flutter și Android și am păstrat resursele și bibliotecile terțe din 0.66.69. Am comparat conținutul arhivelor. S-au schimbat manifestul, `classes6.dex`, `libapp.so` și metadatele de semnare. Am verificat semnătura cu Android apksigner, certificatul față de 0.66.69 și alinierea bibliotecilor native. Verificarea codului DEX nu a identificat referințe la Google Play Services sau Firebase.

- SHA-256 al certificatului de test `9fec8def5509917e6a1abb0a018e56691df9f3e034ae832ffd2204306fb532d6`
- SHA-256 al APK-ului `7f98dc6e9d4069e53525569ce14c9f7ebb6ceb3d17b1c4f2c4090a98d64ba214`
