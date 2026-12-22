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

## Session și Briar · rute experimentale în Messenger

În profilul unui contact verificat cu SimpleX permis, deschide Session sau Briar · Bramble LAN. Schimbați și verificați reciproc identificatorii printr-un canal autentificat. Pentru Bramble, introduceți fiecare adresa IPv4 privată a celuilalt telefon. Activați ruta pe ambele telefoane. Nu este necesar un proces auxiliar. O configurare reușită nu demonstrează conectivitatea. După o repornire sau schimbare de profil, reintroduceți datele publice pentru activare. Deconectarea oprește toate rutele private ale contactului.

- Cheile sunt separate după identitatea locală, contact și cheia de identitate verificată. Session folosește un seed protejat prin AES-GCM cu Android Keystore în noBackupFilesDir. Pentru Bramble, cheia EC este generată în Keystore. Identitățile nu sunt incluse în backup. Pierderea Keystore sau reinstalarea pot necesita o asociere nouă.
- Motorul existent încearcă rutele configurate pentru text sigilat după cele directe și SimpleX. Prima încercare preferă Bramble LAN, apoi Session, apoi Nostr. Reîncercările rotesc ordinea cu temporizare. Confirmarea se întoarce prioritar pe ruta de intrare. Pachetele sigilate intră într-o coadă privată limitată înainte de confirmarea BSP sau avansarea cursorului. Doar confirmarea autentificată Messenger marchează livrarea. Nu sunt incluse apeluri, fișiere sau grupuri.
- Session folosește directorul a trei servere oficiale HTTPS. Se cer două răspunsuri concordante per nod și corespondența cheilor Ed25519 și X25519. Aceste verificări nu autentifică certificatul HTTPS al primului nod. În implementarea oficială session-storage-server, server_certificates.cpp generează certificate autosemnate independente. Fără o legătură verificată între certificat și identitatea nodului, Android poate respinge toate rutele. Nu dezactiva validarea TLS. Datele de timp sunt ale telefonului. Transportul Session real, JNI și comportamentul după un pachet invalid rămân de validat.
- Bramble LAN între instanțe Messenger folosește un port TCP derivat din amprenta publică și TLS 1.3 cu amprente reciproce. Fluxurile Bramble au chei separate nou generate pentru fiecare conexiune, transmise în canalul autentificat. Nu implementează handshake-ul oficial Briar, descoperirea Tor sau interoperabilitatea cu aplicația Briar. Necesită o adresă privată accesibilă în ambele sensuri. Schimbarea IP-ului necesită reconfigurare.
- Verificări JVM pentru două capete TLS pe loopback, patru schimburi bidirecționale cu chei temporare, certificat greșit, filtrarea adreselor și consensul directorului. Testul Flutter simulează canalul nativ pentru a verifica fallback-ul și revocarea. Nicio probă pe două telefoane, în Doze sau pe noduri publice.

## Verificare Nostr anterioară, fără distribuție

- flutter analyze fără probleme. 29 de teste Flutter selectate au trecut, inclusiv probe cu transporturi simulate. 3 teste ale verificatorului de actualizare au trecut.
- Gradle 9.5.0, JDK 21, assembleFullRelease ARM64 și lintVitalFullRelease au trecut. APK nesemnat org.meshchat.messenger 0.66.114+6714, SHA-256 local 6fdcc70c9e70ec739f1e82926d3ed96426286e0e4130b9c394a3a739441b7439. Verificate CRC, zipalign 16 KB, ELF ARM64, amprente Nostr și JNA, prezența NostrPlugin în DEX.
- APK-ul depășește 100 MiB. Înainte de publicare trebuie verificată compatibilitatea cu limita de fișier a oglinzii Git și cu actualizatorul. Nu s-au testat semnarea, instalarea sau actualizarea. Versiunea rămâne neschimbată.

## Verificare locală Session și Bramble

- Gradle assembleFullRelease și lintVitalFullRelease au trecut. Android ARM64, org.meshchat.messenger 0.66.114+6714, APK local nesemnat de 114305561 octeți. SHA-256 5d1993bd2cb85257274da26934b9cd19aa26e8dae02ae5c8c2b14ccc19ac4439.
- Verificate CRC, zipalign 16 KB, segmentele ELF, clasele BrambleExchange, StreamEncrypterImpl, SessionMailbox, SessionSwarm, SessionProtocol în DEX și libsession_util.so în APK. Amprenta bibliotecii după strip în acest build este 9633cb044cac4f1ccf3aab32a1bec04832295de840f64c370197c749662174f8.
- Gradle :app:testFullReleaseUnitTest a rulat 277 de teste în 51 de suite, fără erori, eșecuri sau teste omise. Prima rulare a epuizat spațiul temporar și a avut 33 de eșecuri. Reluarea integrală a folosit java.io.tmpdir pe volumul RAM. Testele noi sunt SessionSwarmTest și BrambleExchangeTest. Probele nu acoperă încă JNI pe telefon sau servicii publice. ADB fără dispozitive, KVM indisponibil. Fără publicare.

## Verificarea rutelor din profilul contactului

După adăugarea PeerRoutesPlugin, analiza Flutter a trecut. 30 de teste Flutter selectate și 279 de teste unitare Android din 52 de suite au trecut, inclusiv testele de asociere, consens și selecție a rutei. Cele patru schimburi TLS pe loopback au folosit două instanțe JVM ale clasei BrambleLan în același proces. Testele Flutter au simulat canalul pentru selecția rutei. Nu au fost folosite relee publice, telefoane sau emulator. ADB nu a găsit dispozitive și KVM lipsește.

Gradle assembleFullRelease ARM64, versiunea 0.66.114+6714, APK nesemnat cu SHA-256 41f4f5a39a5e5b76d7e8c9f431ef321ad3af395adce6eaa458153aa4ea516b10. Verificate zipalign 16 KB, CRC, ELF, amprentele bibliotecilor și clasele noi în DEX. Nu a fost publicat.
