# Rute Android după 0.66.114 · experimental

## Nostr Private Relay

Din profilul fiecărui contact verificat, cu SimpleX permis, deschide Nostr Private Relay. Ambele telefoane trebuie să folosească implementarea nouă. Verificați reciproc, printr-un canal autentificat, cheile publice hexazecimale generate pentru acea conversație. Introduceți fiecare cheia celuilalt și adresa aceluiași releu autorizat WSS. Nu introduceți parole, chei private sau tokenuri. Activați NIP-42 doar dacă acceptați să vă autentificați la releu. Nu se configurează un releu implicit.

Ruta este opțională pentru text individual și confirmări. Nu include apeluri, grupuri sau fișiere. Se încearcă după rutele directe și SimpleX, conform regulilor cozii Messenger. Acceptarea la releu nu înseamnă livrare. Confirmarea vine din Messenger după salvare. Recepția depinde de ciclul existent de întreținere, la minimum 15 secunde în prim-plan și 60 în fundal, cu temporizare suplimentară la eșec. Android poate suspenda procesul.

Configurarea este pentru sesiunea curentă. Reconectarea necesită reintroducerea adresei și a cheii publice a contactului. Deconectarea nu șterge cheia locală. Nu există rutare Nostr în Maximum Privacy, cu Tor activ, în modul exclusiv radio, pentru conversații ascunse sau stocare nesigură. Nicio cerere deja ajunsă la releu nu poate fi retrasă garantat.

## Limite și dovezi

- Flutter transmite pachete deja sigilate prin messenger/nativeRoutes. NostrPlugin protejează cheia per conversație cu AES-GCM și Android Keystore în noBackupFilesDir. NostrTransport folosește rust-nostr 0.44.8 și JNA 5.17.0 în procesul aplicației. Nu necesită localhost, Python sau o aplicație externă.
- NIP-59 și NIP-44 învelesc pachete de maximum 14.000 de octeți. Se verifică semnătura, expeditorul sigiliului, autorul, destinatarul și timpul. Expirarea cerută este de 7 zile. Releul poate reține copii. Telefonul păstrează ultimele 512 amprente consumate și amână temporar pachetele neacceptate. ID-ul Messenger rămâne mecanismul de deduplicare între rute.
- Un releu per contact, 128 de evenimente per pagină și maximum 8 pachete per lot. Paginarea prin timp nu garantează recuperarea a peste 128 de evenimente în aceeași secundă sau de la relee cu limite mai mici. În proba JVM au fost recuperate 130 de pachete noi, fără duplicate în loturile consumate. Nu este verificată recuperarea unui istoric lung pe telefon.
- Rulează flutter test test/native_nostr_test.dart test/private_routes_test.dart pentru canal și politicile simulate. Pentru proba de rețea compilează NostrTransport.kt și tool/private_routes/NostrLoop.kt cu Kotlin JVM 17, nostr-sdk-jvm 0.44.8, JNA și kotlinx-coroutines-core-jvm. Rulează io.github.nahida4479.ripplo.bridge.NostrLoopKt. Proba folosește două chei plus un expeditor străin, un releu local SDK și pachete sintetice. Testează ambele sensuri, cu și fără NIP-42. Nu exercită certificate WSS reale, Android Keystore, livrarea în fundal sau două telefoane.
- Fișierele din tool/private_routes pentru vechiul conector sunt exclusiv probe de laborator. Nu sunt importate în aplicație.

## Session și Briar · indisponibile în aplicație

[libsession-util-android](https://github.com/session-foundation/libsession-util-android) 1.3.0 conține libsession_util.so ARM64 și operațiile SessionProtocol. În [Session Android](https://github.com/session-foundation/session-android), OnionSessionApiExecutor, SwarmSnodeSelector, StoreMessageApi și RetrieveMessageApi sunt implementate separat. Sunt necesare rutarea onion, administrarea nodurilor, persistența cursorului, asocierea și teste interop înainte de activare. Nu includem o bibliotecă inutilizată.

[Proiectul Android Briar](https://code.briarproject.org/briar/briar/-/blob/master/briar-android/build.gradle) construiește bramble-api, bramble-core, bramble-android și briar-core din surse. Sunt necesare integrarea ciclului de viață, a bazei de date și a contului, asocierea reciprocă, arbitrarea resurselor Tor și radio, verificarea licențelor și testarea pe două dispozitive. Nu folosim Briar Headless sau un client extern drept substitut.

## Verificare locală, fără distribuție

- flutter analyze fără probleme. 29 de teste Flutter selectate au trecut, inclusiv probe cu transporturi simulate. 3 teste ale verificatorului de actualizare au trecut.
- Gradle 9.5.0, JDK 21, assembleFullRelease ARM64 și lintVitalFullRelease au trecut. APK nesemnat org.meshchat.messenger 0.66.114+6714, SHA-256 local 6fdcc70c9e70ec739f1e82926d3ed96426286e0e4130b9c394a3a739441b7439. Verificate CRC, zipalign 16 KB, ELF ARM64, amprente Nostr și JNA, prezența NostrPlugin în DEX.
- APK-ul depășește 100 MiB. Înainte de publicare trebuie verificată compatibilitatea cu limita de fișier a oglinzii Git și cu actualizatorul. Nu s-au testat semnarea, instalarea sau actualizarea. Versiunea rămâne neschimbată.
