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

## Session și Briar · componente native în curs de integrare

Nu sunt rute selectabile. Niciuna nu poate confirma livrarea în Messenger. Nu sunt necesare procese externe. Pentru compilare se rulează scriptul existent tool/simplex/android.sh, care pregătește acum și SDK-ul Session. Vezi BRAMBLE_NOTICE.md.

- SessionSwarm construiește RPC v3 prin trei noduri distincte și un nod destinație. Acceptă membrii unui swarm numai dacă datele lor corespund directorului furnizat. Pentru HTTPS păstrează verificarea certificatului și interzice redirecționarea. Nu încearcă o conexiune directă la destinație după eșec. Proba JVM a folosit noduri sintetice cu decriptare independentă JCA și a verificat 20 de interogări, respingerea unei adrese străine și a unui răspuns alterat.
- SessionMailbox apelează JNI pentru codificarea și decodificarea pachetelor individuale și semnarea cererilor de preluare. Codul pentru store și retrieve nu a fost verificat pe rețeaua Session. Lipsesc inițializarea și actualizarea autentică a directorului, politica de încredere pentru certificatele nodurilor, timpul rețelei, identitățile persistente, asocierea, avansarea durabilă a cursorului, recuperarea după erori și testele JNI. Un element invalid poate opri citirea lotului. Nu se acceptă un certificat neverificat.
- BrambleExchange folosește fluxuri XSalsa20-Poly1305, numere de flux și chei distincte pe direcții, negociere BSP, ofertă, cerere, mesaj și ACK după salvare. Testele JVM folosesc fluxuri în memorie, chei de test, o eroare de salvare, retransmitere, deduplicare și alterarea datelor. Lipsesc handshake-ul Briar, derivarea și rotația cheilor, etichetele de transport, baza de date, gestionarea conexiunilor Tor și locale și interoperabilitatea cu alte dispozitive.
- Conectarea celor două componente la motorul Flutter, notificările și testele end-to-end rămân deschise. Nu se transmit date reale prin aceste componente.

## Verificare Nostr anterioară, fără distribuție

- flutter analyze fără probleme. 29 de teste Flutter selectate au trecut, inclusiv probe cu transporturi simulate. 3 teste ale verificatorului de actualizare au trecut.
- Gradle 9.5.0, JDK 21, assembleFullRelease ARM64 și lintVitalFullRelease au trecut. APK nesemnat org.meshchat.messenger 0.66.114+6714, SHA-256 local 6fdcc70c9e70ec739f1e82926d3ed96426286e0e4130b9c394a3a739441b7439. Verificate CRC, zipalign 16 KB, ELF ARM64, amprente Nostr și JNA, prezența NostrPlugin în DEX.
- APK-ul depășește 100 MiB. Înainte de publicare trebuie verificată compatibilitatea cu limita de fișier a oglinzii Git și cu actualizatorul. Nu s-au testat semnarea, instalarea sau actualizarea. Versiunea rămâne neschimbată.

## Verificare locală Session și Bramble

- Gradle assembleFullRelease și lintVitalFullRelease au trecut. Android ARM64, org.meshchat.messenger 0.66.114+6714, APK local nesemnat de 114305561 octeți. SHA-256 5d1993bd2cb85257274da26934b9cd19aa26e8dae02ae5c8c2b14ccc19ac4439.
- Verificate CRC, zipalign 16 KB, segmentele ELF, clasele BrambleExchange, StreamEncrypterImpl, SessionMailbox, SessionSwarm, SessionProtocol în DEX și libsession_util.so în APK. Amprenta bibliotecii după strip în acest build este 9633cb044cac4f1ccf3aab32a1bec04832295de840f64c370197c749662174f8.
- Gradle :app:testFullReleaseUnitTest a rulat 277 de teste în 51 de suite, fără erori, eșecuri sau teste omise. Prima rulare a epuizat spațiul temporar și a avut 33 de eșecuri. Reluarea integrală a folosit java.io.tmpdir pe volumul RAM. Testele noi sunt SessionSwarmTest și BrambleExchangeTest. Probele nu acoperă încă JNI pe telefon sau servicii publice. ADB fără dispozitive, KVM indisponibil. Fără publicare.
