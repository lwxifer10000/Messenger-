# Rute Android după 0.66.114 · experimental

## Politica actuală de livrare

Session a fost eliminat. Referințele la Session din acest document sunt istorice sau privesc teste de laborator. În **Setări → Rețea**, SimpleX, Nostr, Briar și Tor Onion au comutatoare separate. SimpleX asigură asocierea automată între contactele Messenger verificate. Oprirea SimpleX suspendă și transporturile care depind de el. Opțiunea globală veche se aplică inițial atât pentru Nostr, cât și pentru Briar. Ulterior cele două preferințe sunt salvate separat. Oprirea Nostr retrage acordul pentru reluarea rezervei Nostr. Briar controlează ruta Bramble pentru Messenger. Asocierea cu aplicația oficială Briar are propriile comenzi. Activarea Tor Onion aplică Maximum Privacy cu acordul utilizatorului. Oprirea Onion păstrează Maximum Privacy și SimpleX prin Tor.

Cele două dispozitive schimbă datele de asociere prin SimpleX în mesaje criptate. Pentru Nostr se folosesc relay.damus.io și nos.lol, care pot vedea IP-ul și metadatele. Autentificarea NIP-42, grupurile și fișierele nu sunt activate prin asociere. Pentru Bramble, contactul poate primi adresa Wi-Fi privată. Se acceptă doar adrese din același /24 și din subrețeaua Wi-Fi verificată de Android. În Maximum Privacy se folosește exclusiv varianta Bramble prin Tor Onion când este disponibilă. Asocierea automată funcționează între două instalări Messenger compatibile.

Pentru un text individual, o rută locală cunoscută poate fi încercată prima în Performance. În Maximum Privacy se poate încerca un serviciu onion deja cunoscut înaintea SMP. La indisponibilitatea SMP, Messenger poate folosi o sesiune Bramble compatibilă asociată în prealabil. Conexiunile directe cer disponibilitate simultană. Rutele locale și radio depind de profil, rază, echipament și dimensiunea mesajului.

Când lipsesc toate căile permise, mesajul rămâne în coada locală. Închiderea forțată a aplicației poate amâna reîncercarea până la redeschidere. Acceptarea SMP menține mesajul în așteptarea confirmării de salvare. O eroare de citire la un contact păstrează avertismentul SMP și reîncercarea individuală, fără a invalida un proxy Tor verificat pe rețeaua curentă.

Verificarea automată a absenței unei asocieri Briar se repetă după 15 minute. Schimbarea identității sau asocierea manuală ocolesc această așteptare. Mesajele contactelor deja asociate își păstrează ritmul de verificare.

## Nostr Private Relay

Aplicația alege releele integrate și schimbă cheile automat. Configurațiile manuale vechi nu sunt reluate. După o nouă asociere automată, aplicația înlocuiește configurația anterioară a contactului.

După configurare, rezerva permite implicit text individual și confirmări. Pentru grupuri și fișiere sunt necesare opțiunile suplimentare de mai jos. Apelurile nu trec prin Nostr. Pentru text, ordinea rutelor urmează regulile cozii Messenger. Acceptarea la releu nu înseamnă livrare. Confirmarea vine din Messenger după salvare. Recepția depinde de ciclul existent de întreținere, cu intervale țintă de 15–60 secunde în prim-plan și 60–300 secunde în fundal. Intervalul crește după verificări goale. La revenirea în prim-plan, schimbarea rețelei sau expedierea prin Nostr, aplicația reia verificările rapide, respectând pauzele după erori. Recepția rămâne posibilă și când SimpleX funcționează local, deoarece la celălalt capăt acesta poate fi indisponibil. Android poate suspenda procesul.

Configurarea este salvată în baza privată și se poate reconecta după repornire dacă identitatea verificată și politica de rutare permit asta. Deconectarea nu șterge cheia locală. Nu există rutare Nostr în Maximum Privacy, cu Tor activ, în modul exclusiv radio, pentru conversații ascunse sau stocare nesigură. Nicio cerere deja ajunsă la releu nu poate fi retrasă garantat.

### Grupuri și fișiere în versiunea de dezvoltare

În profilul unui contact verificat, deschide Rute de rezervă după asocierea automată. Ambele persoane activează aceleași permisiuni. Versiunile mai vechi nu recunosc aceste mesaje.

| Opțiune | Ce permite |
| --- | --- |
| Activează rezerva pentru grupuri | Texte în grupurile comune deja sincronizate. Se verifică apartenența, dreptul de publicare și versiunea componenței grupului. |
| Activează fișierele prin Nostr | Fotografii, mesaje vocale, videoclipuri și documente de cel mult 20 MiB trimise ca atașamente Messenger. |
| Ambele | Aceleași atașamente în grupuri comune. Se verifică eligibilitatea fiecărui destinatar. |

Fișierele trimise explicit prin XFTP au flux propriu. Rezerva se aplică atașamentelor din coada Messenger când lipsește legătura directă sau după eșecul transferului local. Permisiunea se aplică și mesajelor aflate în așteptare. Dezactivarea oprește încercările viitoare. Traficul crește cu numărul de destinatari și de relee. Pentru fișiere mari, preferă o legătură directă sau XFTP când este disponibil.

Messenger folosește conținutul criptat al transferului existent. Pachetele nrFile1 conțin câte cel mult 6.144 de octeți de date din acest conținut și descriptorul, sigilate pentru un singur contact. Un lot conține cel mult patru fragmente. nrStored1 confirmă progresul pentru același mesaj, grup, destinatar și hash. Un lot neconfirmat se poate repeta după expirarea intervalului. Dacă fragmentele au expirat la receptor, acesta poate solicita reluarea de la început. Fotografiile și documentele sunt considerate livrate numai după confirmarea salvării fișierului și a mesajului. La restaurarea unei copii, vechile poziții din transfer și termenele sunt eliminate.

## Limite și dovezi

- Flutter transmite pachete deja sigilate prin messenger/nativeRoutes. NostrPlugin protejează cheia per conversație cu AES-GCM și Android Keystore în noBackupFilesDir. NostrTransport folosește rust-nostr 0.44.8 și JNA 5.17.0 în procesul aplicației. Nu necesită localhost, Python sau o aplicație externă.
- NIP-59 și NIP-44 învelesc pachete de maximum 14.000 de octeți. Se verifică semnătura, expeditorul sigiliului, autorul, destinatarul și timpul. Expirarea cerută este de 7 zile. Releul poate reține copii. Telefonul păstrează până la 4.096 de amprente în memorie și ultimele 512 pe disc și amână temporar pachetele neacceptate. ID-ul Messenger rămâne mecanismul de deduplicare între rute.
- Până la trei relee WSS per contact, separate prin punct și virgulă, cu progres separat și deduplicare înainte de livrare. Limitele sunt de 128 de evenimente per pagină și maximum 8 pachete per lot. Paginarea prin timp nu garantează recuperarea a peste 128 de evenimente în aceeași secundă sau de la relee cu limite mai mici. În proba JVM au fost recuperate 130 de pachete noi, fără duplicate în loturile consumate. Nu este verificată recuperarea unui istoric lung pe telefon.
- Rulează flutter test test/native_nostr_test.dart test/private_routes_test.dart pentru canal și politicile simulate. Pentru proba de rețea compilează NostrTransport.kt și tool/private_routes/NostrLoop.kt cu Kotlin JVM 17, nostr-sdk-jvm 0.44.8, JNA și kotlinx-coroutines-core-jvm. Rulează io.github.nahida4479.ripplo.bridge.NostrLoopKt. Proba folosește două chei plus un expeditor străin, relee locale SDK și pachete sintetice. Testează ambele sensuri, cu și fără NIP-42. Nu exercită certificate WSS reale, Android Keystore, livrarea în fundal sau două telefoane.
- Fișierele din tool/private_routes pentru vechiul conector sunt exclusiv probe de laborator. Nu sunt importate în aplicație.

## Session și Briar · rute experimentale în Messenger

Bramble LAN schimbă automat datele de conectare pe o rețea locală compatibilă. Nu necesită un proces auxiliar. O configurare reușită nu demonstrează conectivitatea.

- Cheile sunt separate după identitatea locală, contact și cheia de identitate verificată. Session folosește un seed protejat prin AES-GCM cu Android Keystore în noBackupFilesDir. Pentru Bramble, cheia EC este generată în Keystore. Identitățile nu sunt incluse în backup. Pierderea Keystore sau reinstalarea pot necesita o asociere nouă.
- Motorul existent încearcă rutele configurate pentru text sigilat după cele directe și SimpleX. Prima încercare preferă Bramble LAN, apoi Nostr. Reîncercările rotesc ordinea cu temporizare. Confirmarea se întoarce prioritar pe ruta de intrare. Pachetele sigilate intră într-o coadă privată limitată înainte de confirmarea BSP sau avansarea cursorului. Doar confirmarea autentificată Messenger marchează livrarea. Nu sunt incluse apeluri, fișiere sau grupuri.
- Session folosește directorul a trei servere oficiale HTTPS. Se cer două răspunsuri concordante per nod și corespondența cheilor Ed25519 și X25519. Aceste verificări nu autentifică certificatul HTTPS al primului nod. În implementarea oficială session-storage-server, server_certificates.cpp generează certificate autosemnate independente. Fără o legătură verificată între certificat și identitatea nodului, Android poate respinge toate rutele. Nu dezactiva validarea TLS. Datele de timp sunt ale telefonului. Transportul Session real, JNI și comportamentul după un pachet invalid rămân de validat.
- Pentru un prim nod autosemnat, câmpul opțional Session acceptă `ed25519:sha256_der`, câte 64 de cifre hexazecimale mici. Obțineți perechea direct de la operator printr-un canal autentificat independent. Nu copiați certificatul observat în prima conexiune. Ruta folosește doar nodul specificat ca prim salt, după verificarea directorului, a IP-ului, portului, perioadei de valabilitate, autosemnăturii și amprentei. La rotație, obțineți o nouă amprentă. Fără un pin, se aplică validarea obișnuită Android. Nu există un catalog verificat de amprente pentru rețeaua publică.
- Bramble LAN și Tor folosesc TLS 1.3 cu amprente reciproce și o adaptare a schimbului de înregistrări Bramble 0.1. Ambele capete verifică posesia cheilor statice X25519 și derivă chei direcționale noi per conexiune. Codul vechi de 64 de caractere trebuie înlocuit pe ambele telefoane prin schimbul codurilor publice noi. LAN necesită IPv4 privat accesibil reciproc. Reconfigurați după schimbarea IP-ului.
- În Maximum Privacy activați Tor pentru SimpleX și Tor Onion. După conectare, deschideți Bramble Tor în profilul contactului verificat. Se rezervă un serviciu onion separat. Schimbați codurile publice complete și activați ruta pe ambele telefoane în cinci minute. Un cod expirat necesită redeschiderea secțiunii. La oprirea serviciului, repetați asocierea cu noile adrese. Toate conexiunile Bramble în acest mod folosesc SOCKS5 cu destinația .onion pe portul 443. Rutele private directe sunt excluse. Nu sunt necesare alte aplicații.
- Formatul de asociere, stratul TLS și payload-ul aparțin Messenger. Lipsesc rendezvous-ul Briar, fluxurile de handshake cu taguri, schimbul oficial semnat al identităților și sincronizarea contactelor aplicației Briar. Folosiți linkuri briar:// exclusiv în testul separat. Compatibilitatea cu clientul Briar nu este implementată.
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

## Verificare după asocierea TLS și adăugarea transportului Tor

- `flutter analyze --no-pub` fără observații. `flutter test --no-pub test/native_nostr_test.dart test/private_routes_test.dart test/security_profiles_test.dart test/tor_native_test.dart test/delivery_recovery_test.dart tool/private_routes/paired_test.dart` a trecut 31 de teste. Sunt incluse 32 de combinații ale regulilor de profil, respingerea formatelor vechi și a combinației SOCKS cu rutare directă.
- `:app:testFullReleaseUnitTest` a trecut 282 de teste JVM în 52 de suite. PeerRoutesTest acoperă HTTPS local cu certificat autosemnat, asociere greșită cu nodul, respingerea altui certificat, respingerea versiunii 0.0, patru schimburi TLS pe loopback și un mesaj prin proxy SOCKS5 simulat cu două instanțe BrambleLan. Mai verifică refuzul negocierii fără autentificare și eliberarea serviciilor temporare.
- ADB fără dispozitive și KVM indisponibil. Nu s-au măsurat livrarea în rețeaua Session, publicarea și accesarea efectivă a unui serviciu Tor, restricțiile Android în fundal sau interoperabilitatea cu aplicația Briar. Aceste rezultate nu validează utilizarea în producție.
- Gradle assembleFullRelease ARM64, 0.66.114+6714, APK local nesemnat. SHA-256 a8dbb2b0ad24e790bae37b7bb9fb331bbcc889f9997dbeb52132a27f220d3294. Verificate sursele copiate, pachetul org.meshchat.messenger, ABI, zipalign 16 KB, CRC, ELF, amprente JNI și prezența SessionGuard, BrambleHandshake și BrambleOnion în DEX. Fără publicare.

## Testul separat de handshake Briar

În Maximum Privacy cu Tor și Tor Onion active, așteptați conectarea și deschideți profilul unui contact Messenger verificat. Alegeți **Test Briar prin Tor**. Nu este necesar să activați ruta Bramble TLS Messenger. Cheia temporară X25519 a testului nu este cheia contactului Messenger. Un link nefolosit expiră în cinci minute. Testul folosește portul virtual onion 80, fluxuri Bramble cu taguri, versiunea de transport 4 și handshake 0.1. Nu există reluare automată cu o versiune mai veche sau pe o conexiune directă.

- Pe două telefoane Messenger de test, generați câte un link și schimbați-le printr-un canal autentificat. Pe primul apăsați **Așteaptă conexiunea**. După propagarea serviciului onion, pe al doilea apăsați **Verifică linkul Briar**. Așteptarea acceptării durează cel mult 90 s. La eșec generați o pereche nouă de linkuri. Notați succesul separat pe fiecare telefon, versiunea OS și rețeaua, fără linkuri sau identificatori.
- Pentru verificarea cu Briar oficial folosiți profiluri de test. Introduceți linkul Messenger în Briar la adăugare la distanță, apoi linkul Briar în Messenger și alegeți verificarea. Briar poate rămâne cu o invitație nefinalizată. Nu se finalizează schimbul semnat de autori și proprietăți, instalarea cheilor persistente, negocierea clienților sau sincronizarea mesajelor Briar. Nu se pretinde compatibilitate deplină. Nu a fost rulat acest test pe telefon.
- Pentru livrarea efectivă între două instanțe Messenger, testați separat codurile complete Bramble Tor, după oprirea altor rute de test. Confirmați ruta efectivă și salvarea pe celălalt telefon. Succesul handshake-ului nu validează livrarea.

## Document TLS Session cu rotație automată

În câmpul Session pentru amprentă se poate introduce și `https://nume.domeniu/cale#cheia_ed25519_hex`. Cheia de 64 de cifre hexazecimale mici se verifică independent. Fragmentul nu este trimis serverului. Se folosește HTTPS pe portul 443 fără redirecționări, parametri de interogare sau autentificare în URL. Serverul trebuie să publice documentul de mai jos. Este un format opțional Messenger, fără sursă oficială Session preconfigurată. Nicio rută nu activează această descărcare implicit.

Operatorul folosește Python cu cryptography și certificatul public local. Comanda `python3 tool/session_tls_proof.py NODE CERT.pem START END` produce patru linii ASCII cu LF final. NODE este cheia publică Ed25519 în hex, iar START și END sunt secunde Unix la cel mult 86400 s distanță. Operatorul semnează exact acești octeți în mediul propriu cu Ed25519. Utilitarul nu primește chei private. Aceeași comandă cu `--signature semnatura.bin` verifică semnătura brută de 64 de octeți și produce documentul de publicat.

```text
Messenger-Session-TLS-v1
START
END
NODE:SHA256_DER
SIGNATURE_HEX
```

Actualizarea se face la cerere, înaintea operațiunilor Session, după cel mult 15 minute de cache sau la expirare. Documentul este limitat la 512 octeți. Un răspuns invalid oprește ruta și impune o pauză de reîncercare de un minut. Nodul trebuie să existe în directorul validat independent. Nu se trece automat la alt nod sau la acceptarea unui certificat neverificat. URL-ul trebuie reintrodus la reactivare. Ultima dovadă semnată se păstrează în directorul privat exclus din backup pentru a respinge versiuni anterioare.

### Dovezi pentru această etapă

- Flutter analyze fără observații, 32 de teste selectate trecute în aceleași șase fișiere. Gradle a rămas fără spațiu în prima încercare. După deduplicarea intermediarilor și izolarea rezultatelor incomplete, testFullReleaseUnitTest și assembleFullRelease au trecut. 285 teste JVM în 52 de suite, 0 erori, eșecuri sau omisiuni. Testele noi acoperă rotația semnată, expirarea, revenirea la o versiune veche, linkuri de unică folosință, două fluxuri cu taguri la limita dintre perioade și eliminarea serviciului simulat.
- Verificare independentă cu Python cryptography și libsodium. Compilați tool/private_routes/CheckRendezvous.java cu clasele JVM ale punții, Bramble, Kotlin și Bouncy Castle în classpath. Rulați `python3 tool/private_routes/check_rendezvous.py java -cp "$CP" CheckRendezvous` cu directorul clasei de test inclus în CP. 32 de schimburi sintetice și 64 de adrese onion concordante. Nicio conexiune la rețeaua Tor în acest test.
- Utilitarul Python pentru operator a fost probat cu certificat și cheie efemere. Semnătura validă a fost acceptată, iar conținutul modificat a fost respins. Nu s-a utilizat un furnizor real de documente.
- APK ARM64 local nesemnat org.meshchat.messenger 0.66.114+6714 SHA-256 `7936d2e68c5aaae2d0defcfcfdfc9984542e9eb7b7fa0606c64212c5891fb832`. Verificate sursele copiate, zipalign 16 KB, CRC, ELF, amprente JNI și clasele BramblePending și SessionPinSource din DEX. ADB fără telefoane, fără acces USB sau KVM. Nu a fost instalat sau publicat.

## Conversație Briar experimentală pe primul flux

Opțiunea **Conversație Briar · experimental** este distinctă de **Test Briar prin Tor**. În Maximum Privacy cu Tor și Tor Onion pregătite, din profilul unui contact Messenger verificat generați un link temporar, schimbați linkurile printr-un canal autentificat și alegeți asocierea sau așteptarea. Într-un test cu aplicația oficială, adăugați linkul prin funcția de contact la distanță din Briar și folosiți conectarea din Messenger. Aceasta este procedura propusă pentru testul fizic încă neexecutat. Folosiți identități de test. Operațiunea poate salva un contact pe telefonul celuilalt participant.

BrambleContact folosește un autor Ed25519 separat per contact, fără numele real și fără publicarea adreselor IP. Pentru reluare între două instanțe Messenger, partea Alice anunță serviciul onion3 specific asocierii. ContactExchange folosește fluxuri distincte după handshake și nonce-uri dependente de rol. Se verifică semnătura, formatul autorului și timpul. Autorul primit determină grupurile de versionare și mesagerie împreună cu autorul local. Nu se importă automat contacte sau istoric Messenger. Nu se acordă indicatori de securitate Messenger pe baza semnăturii Briar.

BrambleChat folosește BSP pe conexiunea curentă și anunță formatul de mesagerie 0.3. Bara de trimitere apare după negocierea suportului reciproc. Compatibilitatea pentru text 0.0 este păstrată. Atașamentele necesită formatul 0.1 sau ulterior, iar temporizatoarele necesită 0.3. Istoricul separat reține până la 256 de intrări per asociere în baza de date criptată. La atingerea limitei nu sunt șterse mesaje vechi. Verificarea identității la prima utilizare se bazează pe schimbul autentic al linkurilor. Dacă ulterior identificatorul Briar diferă de cel memorat, sincronizarea se oprește. Mesajele se deduplică după ID, iar confirmarea BSP a textului este amânată până după salvarea locală. Ieșirea din ecranul contactului nu oprește sincronizarea automată.

### Reluarea experimentală a conversației

1. În Maximum Privacy, cu Tor Onion activ, deschideți profilul contactului verificat și selectat. Pentru o asociere nouă folosiți Conversație Briar, nu testul temporar. Verificați linkurile separat. Așteptați negocierea pe ambele dispozitive.
2. După o asociere compatibilă, puteți scrie offline. Textul este păstrat în baza de date locală înainte de transmitere. „În așteptare” înseamnă că lipsește confirmarea BSP. BSP ACK indică o confirmare de protocol, fără dovadă de citire.
3. La redeschiderea Messenger, serviciul de sincronizare caută conversațiile locale eligibile și reia sesiunea prin Tor. Ambele aplicații trebuie să fie active simultan pentru transfer. Nu există o cutie poștală externă. Oprirea sincronizării din profil este persistentă. Mesajele în așteptare rămân salvate.
4. Istoricul vechi din Messenger rămâne accesibil local. Intrările vechi fără marcaj de așteptare nu sunt retrimise. Dacă asocierea precedă salvarea cheilor de reluare, opriți sincronizarea și refaceți o dată schimbul de linkuri cu același autor. O identitate diferită nu poate prelua conversația.

Limite experimentale. Maximum patru sesiuni native simultane. Pentru fiecare flux se acceptă o fereastră de 32 de numere în perioada curentă. Diferențele de ceas, pierderea stării locale sau prea multe întreruperi consecutive pot necesita reasocierea. Nu este implementat importul din baza de date a aplicației oficiale Briar. Suportul parțial pentru grupuri și extensia de fișiere sunt descrise mai jos. Nu s-au verificat interoperabilitatea cu clientul oficial, publicarea onion pe telefoane sau menținerea în Doze.

### Dovezi și limite

- PeerRoutesTest a folosit două instanțe ale implementării Messenger în aceeași JVM prin socket loopback. 12 runde în ambele sensuri, 24 texte comparate inclusiv Unicode și ID-uri. Au trecut și refuzul semnăturii modificate, al unei alte sesiuni și al rolului inversat, limitarea adâncimii BDF și refuzul textelor cu expirare. Nu s-au folosit telefoane sau rețeaua publică Tor.
- CheckBriarWire.java a fost compilat pe JDK 21 cu BdfReaderImpl, BdfWriterImpl, Types, BdfReader, BdfWriter, BdfList și BdfDictionary din arhiva Briar din BRAMBLE_NOTICE.md. Au fost omise adnotările de nullability și concurență din copia temporară. Citire canonică și reserializare identică pentru ambele roluri, verificare Ed25519 prin JDK, texte generate de scriitorul upstream cu Unicode și lungimi de 127, 128 și 30720 octeți. Această probă nu execută aplicația Briar.
- Flutter analyze fără observații. 33 de teste selectate și o reluare de 14 după ajustările Dart. Canalul nativ a fost simulat în testul de refuz al scrierii, deduplicare și schimbare de autor. Confirmarea nu a fost transmisă înainte de salvare.
- Session, cereri publice POST get_n_service_nodes la seed1, seed2 și seed3.getsession.org pe 4443, toate HTTP 503 din mediu. Repetarea primei cereri a arătat HTTP/2 503 prin Envoy. Cauza externă nu este stabilită. Nu există o sursă verificată pentru documentul Messenger-Session-TLS-v1 semnat de un operator real. Niciun certificat observat direct nu a fost transformat într-o ancoră de încredere. Distribuția reală rămâne BLOCKED.
- Gradle testFullReleaseUnitTest și assembleFullRelease au trecut. 287 teste JVM în 52 de suite, 0 erori, eșecuri sau omisiuni. APK ARM64 nesemnat org.meshchat.messenger 0.66.114+6714 cu SHA-256 294e876ec11b79f38766bf7ee06a40010d7a6c3292545d08fd2a56b8b5c9ede4. Copiile surselor au fost comparate cu repository-ul. Verificate CRC, zipalign 16 KB, ELF, amprente JNI și clasele noi în DEX. ADB fără dispozitive. Nu a fost instalat sau publicat.

### Verificări locale pentru reluare

- PeerRoutesTest.signedBriarContactAndDuplexText a rulat 12 schimburi bidirecționale, a întrerupt fluxul înainte de ACK pentru un text suplimentar și a reconstruit trei perechi de sesiuni din octeții serializați, inclusiv în perioada următoare. S-au verificat identificatorul identic, confirmarea și contoarele de flux. Un autor diferit a fost refuzat. S-au utilizat socketuri locale în aceeași JVM, fără Tor și fără Android Keystore.
- flutter analyze fără probleme. 34 de teste Flutter selectate au trecut. Rulare suplimentară a celor 7 teste native_nostr_test.dart inclusiv ACK la închidere. Canalul nativ și persistența sunt simulate în testul Flutter de repornire.
- După epuizarea spațiului temporar, s-au regenerat rezultatele cu un singur worker Gradle. testFullReleaseUnitTest a trecut cu 287 teste în 52 de suite, fără erori sau omisiuni. assembleFullRelease a produs local APK ARM64 nesemnat org.meshchat.messenger 0.66.114+6714. SHA-256 56a10e764a70664e4c955ea21e1cb559127df3fdc550eb44d1cdcfeb202e878d. Verificate CRC, alinierea ZIP și ELF, amprente JNI selectate și prezența claselor BrambleResume și BrambleChat în DEX. Fără instalare sau publicare.

### Resincronizare BSP cu acord explicit

După negociere, în profilul contactului, apăsați **Resincronizează textele mele** și confirmați. Opțiunea apare doar dacă există cel puțin un text Briar eligibil. Se oferă numai identificatorii textelor proprii deja confirmate, cu timestamp original. Conținutul este retrimis numai la cererea partenerului, după reconstruirea și verificarea locală a ID-ului. Contactul poate astfel recupera și mesaje șterse. Acordul expiră la închiderea fluxului. Pentru sensul opus, celălalt client trebuie să ofere sau să trimită textele.

Nu se citesc bazele de date private ale Briar, nu se copiază conversațiile Messenger și nu se reconstruiesc arbitrar timestampurile lipsă. Un contact nou sau un pseudonim nou nu are drept de acces la istoricul altui autor. Textele temporare și mesajele cu atașamente nu sunt incluse în oferta manuală de istoric. Formatele neacceptate sunt semnalate, fără ACK pentru conținutul omis. Limita locală rămâne 256 de intrări.

#### Probe reproductibile

- Pe JDK 21, rulați `bash tool/private_routes/check_briar_sync.sh "$BRIAR_SOURCE" "$MESSENGER_JVM_CP"`. Folosiți arhiva indicată în BRAMBLE_NOTICE.md și clasele JVM ale aplicației, cu Kotlin stdlib și Bouncy Castle. Scriptul compilează separat codec-urile upstream BDF și BSP. Testele folosesc fabrica de mesaje și stratul de recorduri din Messenger. Nu rulează un client complet Briar.
- CheckBriarSync a transmis o ofertă de 1536 ID-uri, a verificat un ACK și o cerere pentru exact cele 1535 lipsă. Testul actual validează durata unui mesaj temporar și reconstruirea unui atașament la limită. CheckBriarWire a verificat semnăturile sintetice în ambele roluri și patru dimensiuni de text.
- PeerRoutesTest a inclus o rafală de 40 de texte, trei reconectări locale, cererea textului lipsă, ACK fără copie pentru cel existent și respingerea unei oferte cu alt conținut. Testul Flutter cu MethodChannel simulat verifică filtrarea istoricului, confirmarea și expirarea acordului.
- BLOCKED pentru două telefoane. ADB nu listează dispozitive. Nu există emulator, imagini Android sau KVM. Nu există valori măsurate pentru timpii de reconectare Tor.

#### Verificare rămasă pe dispozitive

Folosiți identități de test și un contact verificat. Pe un telefon, Messenger în Maximum Privacy cu Tor Onion. Pe celălalt, Briar oficial cu Tor permis. Schimbați linkurile autentificat și comparați textele sintetice numerotate în ambele sensuri. Opriți temporar conexiunea, puneți texte în coadă, redeschideți Messenger și restabiliți internetul. Repetați cu celălalt telefon offline și după schimbarea Wi-Fi/date mobile. Notați versiunea fiecărui client, timpul până la primul text recepționat, lipsurile, duplicatele și confirmările. Verificați separat un mesaj cu expirare și unul normal ulterior. Nu exportați chei, adrese onion sau identificatori de contact. Oferirea repetată nu obligă aplicația oficială să restaureze mesaje pe care le-a șters sau pe care nu le mai partajează.

#### Validare locală după integrarea ofertelor BSP

Flutter analyze fără probleme, 35 teste Flutter selectate și 287 teste JVM Gradle în 52 de suite, fără erori sau omisiuni. Gradle assembleFullRelease a produs local APK ARM64 nesemnat org.meshchat.messenger 0.66.114+6714 cu SHA-256 `9bc8897a48848a9d092021514146086ebd685c1b0c6577aff80dccabd97f3f6e`. Verificate sursele copiate, CRC, alinierea ZIP și ELF, amprentele JNI selectate și prezența briarOffer în DEX. Nu a fost instalat sau publicat.

### Atașamente, fotografii și expirare în conversația Briar

În profilul contactului, după negociere, alegeți **Foto redusă** sau **Fișier mic**. Verificați dimensiunea, opțional adăugați un text și alegeți durata înainte de trimitere. O fotografie este convertită într-o copie JPEG redusă printr-o imagine RGB nouă. Fișierul generic se transmite fără modificarea octeților, sub tipul application/octet-stream, fără numele original. La primire poate fi exportat manual sub numele Briar.bin dacă mesajul nu este temporar. Nu se garantează deschiderea fișierelor generice în clientul oficial.

- La trimitere, limita locală pe atașament este 32.668 de octeți. La primire, corpul BSP poate avea până la 32 KiB cu tot cu descriptorul BDF efectiv. Expedierea acceptă o piesă pe mesaj. Recepția acceptă cel mult 10 piese pe mesaj. Mesajele se asamblează pe baza identificatorilor BSP și a tipurilor declarate, inclusiv când antetul sosește primul. Se verifică prin protocol identitatea octeților, nu siguranța conținutului. Fișierele fără antet nu primesc ACK. La limita de 64 de piese, o piesă necesară unui antet în așteptare poate înlocui cea mai veche piesă fără referință. Un antet care declară un tip incompatibil nu blochează alte antete valide pentru aceeași piesă. După deconectare este necesară retransmiterea pieselor incomplete.
- Istoricul separat este limitat la 256 de mesaje și 4 MiB de date Base64 ale atașamentelor per conversație. Nu se elimină automat istoricul permanent pentru a face loc. Fotografiile JPEG și PNG acceptate la previzualizare au cel mult 4 milioane de pixeli. Nu există salvare automată în galerie.
- Duratele din interfață sunt 1 minut, 1 oră și 24 de ore. Recepția acceptă intervalul Briar de la 1 minut la 365 de zile. În Messenger durata începe la recepția locală a mesajului complet sau la confirmarea BSP a expedierii. Mesajele încă neconfirmate rămân în coadă. La redeschidere, înainte de afișare, sunt eliminate intrările expirate. Identificatorii mesajelor temporare primite și eliminate se păstrează pentru deduplicare. Ceasul dispozitivului și suspendarea aplicației pot afecta momentul curățării. Nu se pretinde paritate cu politica de citire și expirare a clientului oficial.
- Starea nativă de reluare păstrează versiunea minoră negociată. O înregistrare veche fără această informație pornește cu suport pentru text. O schimbare de rețea resetează pauza de reîncercare și cere refacerea fluxului automat prin Tor. Nicio rută directă alternativă.

Teste de repetat pe dispozitive. Verificați ordinea antet și piesă, digestul fișierului binar salvat, vizualizarea JPEG în ambele aplicații, expirarea cu procesul oprit, pierderea Tor între cele două înregistrări și reconectarea Wi-Fi către date mobile. Utilizați exclusiv fișiere și identități de test.

#### Validarea locală a formatului 0.3

- Cititorul BDF oficial în mod canonic a respins inițial durata de 60.000 ms codificată pe 64 de biți. După corectarea lățimii întregilor, CheckBriarWire acceptă 1 minut, 1 oră, 24 de ore și 365 de zile. Testul canonicalBriarTimerWidths este inclus în Gradle.
- CheckBriarSync cu surse BDF și BSP upstream a verificat o descriere de mesaj temporar urmată de un atașament sintetic care umple exact corpul BSP de 32 KiB și egalitatea octeților. Testul Flutter verifică previzualizarea unui JPEG de 32.740 de octeți. PeerRoutesTest a testat și ordinea inversă, tipuri neconcordante, durate invalide, ACK amânat și două reluări printr-un proxy SOCKS local simulat. ADB fără dispozitive. Compatibilitatea cu clientul Android oficial și Tor public rămân neconfirmate.
- Flutter analyze fără probleme, 37 teste Flutter selectate și 289 teste JVM în 52 de suite, fără erori sau omisiuni. Testele Flutter de expirare, deduplicare și schimbare de rețea folosesc un canal nativ simulat. Reducerea efectivă a unei imagini PNG la JPEG a fost testată local.
- Gradle assembleFullRelease a produs local APK ARM64 nesemnat org.meshchat.messenger 0.66.114+6714 cu SHA-256 `bd285ffedc2e4a27e819e6c00d59287e1bb09b1a09993be74b7a5d36976d81ba`. Surse comparate, CRC, alinierea ZIP și ELF, amprente JNI selectate și clasele Bramble în DEX verificate. Gradle avertizează asupra migrării viitoare la Kotlin integrat. Fără instalare sau publicare.

### Grupuri private și transferuri reluabile prin Bramble

În panoul Briar al contactului asociat apar invitațiile creatorului. Acceptarea este explicită. Confirmarea creatorului permite trimiterea aderării semnate. Editorul se deschide după confirmarea BSP a aderării. Mesajele depind de aderarea sau mesajul anterior al aceluiași autor și eventual de mesajul părinte. Se verifică grupul, semnătura, anterioritatea și dovada invitației membrilor. Până la 32 de mesaje valide ca semnătură pot aștepta dependențe în memorie. La deconectare, cele nesalvate rămân neconfirmate și depind de retransmiterea partenerului. Evenimentele salvate se refolosesc la reconectare.

Din același panou poți crea un grup privat cu contactul asociat, inclusiv în timpul unei întreruperi dacă reluarea automată e activă. Numele are cel mult 100 de octeți UTF-8. Invitația păstrează valoarea aleatorie și momentul inițial în istoricul criptat pentru a reproduce același identificator la retransmitere. Creatorul trimite confirmarea doar după acceptare, apoi așteaptă confirmarea BSP înainte de a trimite aderarea. După aderare și confirmarea mesajelor în curs, oricare dintre cei doi poate părăsi grupul. LEAVE depinde de ultimul mesaj local al protocolului de invitație. Închiderea de la distanță oprește retrimiterea și păstrează mesajele în curs ca neconfirmate.

Grupurile cu mai mulți invitați folosesc creatorul pentru distribuție. Nu sunt disponibile sincronizarea directă între toți membrii, invitațiile temporare sau importul istoricului oficial. Conversația privată și grupul au editoare și istorice vizuale separate. Numele de afișare pot coincide.

Fișierele private de peste 32 668 octeți și până la 1 MiB necesită negocierea separată a clientului org.meshchat.messenger.chunks 0.0 la fiecare conexiune. Este o extensie Messenger. Briar oficial nu o oferă. Pentru documente mari folosește un mesaj fără text sau temporizator. Fiecare fragment conține ID aleator de 16 octeți, SHA-256 al întregului fișier, lungime u32 și index u16 big endian, apoi maximum 30 KiB. Patru fragmente simultan. Retrimiterea păstrează corpul și timestamp-ul BSP. Se salvează în istoricul criptat fragmentele primite înainte de ACK și indicii confirmați la expeditor. Ultimul fragment se acceptă doar la verificarea lungimii și digestului. Export manual ca Briar.bin, fără executare sau previzualizare automată. Limita comună per contact este 256 intrări și 4 MiB de conținut binar codificat Base64. Nu este streaming pentru fișiere de ordinul gigaocteților.

### Probe de repetat pe dispozitive

1. Asociază Messenger și Briar oficial prin Tor. Creează un grup din Messenger, întrerupe legătura înainte de confirmare și verifică după reconectare că invitația ajunge o singură dată. Verifică ieșirea din ambele roluri în grupuri separate. Invită din Briar, testează refuzul și apoi acceptarea într-un alt grup. Verifică mesajele în ambele sensuri și de la al treilea membru. Oprește și repornește Messenger, apoi verifică sincronizarea și închiderea de către creator.
2. Verifică pe acest contact că nu se expediază fișiere peste limita standard. Între două telefoane Messenger cu extensia negociată trimite 1 MiB, întrerupe Tor după primele confirmări, repornește fiecare proces și restabilește rețeaua. Compară SHA-256 la export, numărul de fișiere și indecșii retransmiși. Repetă cu ACK pierdut, stocare plină și conectare fără extensie.
3. Probele automate folosesc date sintetice și clase BDF/BSP upstream. Nu constituie verificare Android între aplicații.

### Rezultate locale pe 0.66.114+6714

- Gradle testFullReleaseUnitTest și assembleFullRelease pentru android-arm64. 290 teste JVM trecute în 52 suite, inclusiv PeerRoutesTest. APK nesemnat local, verificări CRC, zipalign 16 KiB, ELF, hash-uri native selectate și clase în DEX. SHA-256 `62cf1b8280cc2d54e3b16da57dd3fc6a42a647df815ae718ced144b32dc1f719`.
- tool/private_routes/check_briar_sync.sh cu sursele din BRAMBLE_NOTICE.md. Invitație BDF semnată cu JDK Ed25519, răspuns în formatul așteptat, recodare canonică JOIN și POST. Testul reutilizează derivarea identificatorilor Messenger. Nu rulează motorul complet al aplicației oficiale.
- flutter test pe native_nostr_test, private_routes_test, security_profiles_test, tor_native_test, delivery_recovery_test și tool/private_routes/paired_test. 39 teste trecute, apoi reluarea fișierului native_nostr_test cu un test suplimentar pentru grupuri. Simularea MethodChannel verifică persistența prin serializare JSON. Nu verifică oprirea reală a procesului Android.
- Fără dispozitive ADB. Nu s-au efectuat instalare, transfer între APK-uri sau conectare la un serviciu onion real.

## Chatul Messenger printr-o sesiune nativă Bramble

În Maximum Privacy, cu Tor Onion activ, asociați o conversație Briar cu un contact Messenger verificat. Când ambele instanțe Messenger anunță clientul BSP org.meshchat.messenger.sealed 0.0, panoul indică disponibilitatea rutei. Această extensie Messenger folosește sesiunea Bramble existentă, separat de ruta TLS proprie și de formatul de mesagerie al aplicației oficiale Briar. Nu trimite pachete Messenger în istoricul text Briar.

Dacă rutele prioritare nu au preluat mesajul, motorul poate folosi acest canal pentru text individual. Limita este de 14.000 de octeți pentru pachetul deja criptat. Se păstrează verificarea identității Signal, ID-ul și coada Messenger. Confirmarea BSP nu închide mesajul din coadă. Confirmarea Messenger se generează după salvare. Un pachet respins se scoate din coada de procesare nativă fără ACK. Nu se importă istoricul celuilalt profil.

Test fizic rămas pe două telefoane de test cu asociere validă și fără rută SMP utilizabilă. Trimiteți în ambele sensuri din chatul normal, verificați ruta după confirmare, întrerupeți Tor înainte de confirmare și verificați reluarea fără duplicate. Repetați cu versiunea veche, fără clientul BSP suplimentar, și verificați că textele Messenger rămân în coadă dacă nu există altă rută.

## Verificare locală după simplificare, fără publicare

- Candidat ARM64 nesemnat, org.meshchat.messenger 0.66.114+6714. 111 803 511 octeți față de 114 529 561 în compilarea locală anterioară. SHA-256 `30a90f36c0fd56f67fe75e822b18a19f0e217dce1b580175352cac7fadc4ba84`.
- Gradle 9.5.0 a finalizat testFullReleaseUnitTest (297 teste JVM), lintVitalFullRelease și assembleFullRelease. Verificate CRC, zipalign 16 KB, 15 biblioteci ELF și amprenta Nostr. Fișierele DEX includ NostrPlugin și PeerRoutesPlugin. Lipsesc libsession_util.so, SessionMailbox, SessionSwarm și clasele network/loki.
- Pentru testul pereche se folosesc dependențele din tool/private_routes/requirements.txt și comanda `flutter test --no-pub -j 1 tool/private_routes/paired_test.dart`. Releul Nostr rulează pe loopback. Canalul de laborator dintre Flutter și adaptorul de test folosește TLS. Două instanțe ale nucleului Messenger folosesc interfețe simulate pentru SimpleX și Signal. În fiecare rundă, primul text trece prin SMP simulat, apoi SMP refuză trimiterea și destinatarul primește o singură copie a celui de-al doilea text prin Nostr. Actualizarea stării de livrare necesită confirmarea Messenger. Ultima rundă configurează numai Nostr ca rezervă. Se verifică și revocarea accesului la schimbarea profilului.
- Testele programării verifică limitele de așteptare și revenirea după trafic. Intervalul de repaus maxim în fundal crește de la 60 la 300 de secunde pentru Nostr. Nu este o măsurătoare a consumului bateriei. Nu sunt validate două dispozitive fizice, Doze, GrapheneOS, operatori mobili, relee publice, instalarea sau actualizarea semnată.
- Flutter analyze fără probleme. 103 teste pentru rute, profiluri, recepție și laboratorul pereche, 55 suplimentare pentru cozi, confirmări, fundal și transferuri, plus un test nou de izolare a cheii în interfață, toate trecute. În patru serii simulate BLE și L2CAP, fiecare serie a recuperat 20 de confirmări după pierderi injectate, cu 20 de trimiteri inițiale și 20 de interogări.

### Răspunsuri în grupuri Briar

Butonul de răspuns apare la mesajele salvate sau confirmate dintr-un grup deschis după confirmarea aderării. Citatul se afișează local din istoricul grupului. Mesajul transmis include identificatorul părintelui în câmpul opțional POST și identificatorul mesajului anterior al autorului în câmpul separat. Ambele referințe sunt semnate. Istoricul vechi fără referință salvată rămâne lizibil fără citat.

Proba cu un creator și trei invitați folosește o identitate de creator comună în laborator. Implicit, Messenger păstrează chei de autor distincte pentru contactele asociate. Grupul creat din panoul unui contact nu este republicat automat sub cheia altui contact. Formatul POST analizat în GroupMessageValidator nu conține un câmp de atașament. Suportul pentru atașamentele conversațiilor private nu implică suport în grupurile oficiale.

Pentru regresia Onion, test/tor_native_test.dart necesită TEST_SIMPLEX_LIB și TEST_SMP_FILE cu server SMP pe loopback. Proxy-ul de test primește răspunsul Onion, îl întrerupe înainte să ajungă la expeditor și verifică reluarea prin SMP cu exact un mesaj în istoricul receptorului.

### Creare cu mai mulți invitați

1. La o asociere Briar nouă, înainte de conectare, activează „Folosește pseudonim comun pentru grupuri” pentru fiecare contact pe care vrei să îl inviți împreună cu alții. Acest lucru permite corelarea identității tale Briar între contactele alese. Cheia comună este locală profilului. Cheile de sesiune, adresele de transport și istoricul privat rămân separate. Asocierile vechi își păstrează identitatea.
2. Din panoul unui astfel de contact, selectează până la trei contacte suplimentare, completează numele și confirmă. Contactul din panou este inclus. Limita este dată de cele patru sesiuni native simultane. Destinatarii primesc invitații semnate separat pentru același grup. Acceptarea este individuală.
3. Panoul afișează starea invitațiilor. După aderare, un singur editor este activ pentru creator. Panourile secundare indică editorul. Fiecare asociere poate fi închisă separat. Creatorul redistribuie înregistrările originale semnate, inclusiv istoricul grupului către invitații care acceptă mai târziu. Nu se redistribuie dialogul privat. Distribuția dintre invitați necesită ca dispozitivul creatorului să poată sincroniza sesiunile. O cădere de proces în timpul scrierii invitațiilor în istorice separate poate lăsa o listă parțială. Verifică invitațiile înainte de a reîncerca.

### Fișiere de grup între instanțe Messenger

Clientul Bramble separat org.meshchat.messenger.groupfiles 0.0 necesită negociere. Un utilizator al aplicației oficiale Briar nu primește date binare în POST. Într-un grup mixt doar participanții Messenger compatibili primesc fișiere. Agrafa indică suportul negociat pe legătura respectivă.

Fișierele au între 1 octet și 1 MiB. Fiecare fragment de până la 30 KiB este semnat împreună cu numele, grupul de transport, autorul, momentul și referința aderării. Progresul indică fragmentele confirmate pe legătura curentă, fără a garanta livrarea tuturor membrilor. Fragmentele ocupă fiecare o intrare din limita de 256 per contact. Bugetul comun pentru atașamente este 4 MiB de conținut codificat. La export se verifică dimensiunea și SHA-256, se normalizează numele și se păstrează verificările de siguranță ale documentelor. Nu se deschid automat fișierele.

Verificări rămase pe dispozitive. Creează un grup cu două instanțe Messenger și un client Briar oficial ca invitați. Verifică refuzul primului contact, aderarea întârziată, retransmiterea după repornire și închiderea individuală. Compară SHA-256 la export după întreruperea Tor și verifică absența fragmentelor pe clientul oficial. Verifică separat consumul și comportamentul în Doze.

### Probe Onion P2P cu Tor izolat

La asocierea Briar și la revenirea pe o adresă salvată, publicarea serviciului Onion se poate încheia înainte ca descriptorul să fie disponibil în directoare. Un răspuns SOCKS temporar poate declanșa până la șapte reîncercări cu pauze de 3, 6, 10, 15, 18, 23 și 30 de secunde. Pornirea unei încercări și pauzele sunt limitate de aceeași fereastră de 120 de secunde. Ascultarea pentru asociere durează cel mult 150 de secunde înainte de acceptarea conexiunii. Fiecare încercare folosește un socket nou și verifică sesiunea și portul Tor. Verificarea identității începe o singură dată după conectare. Un refuz de autentificare nu declanșează acest mecanism. Testul separat de negociere folosește aceleași reguli de reîncercare înainte de conectare.

Invitațiile permit text opțional în câmpul standard al protocolului Briar. Dovada creatorului acoperă tokenul de invitație, conform protocolului. Nota este transmisă prin fluxul autentificat și nu este copiată în postări. Nu se declară suport integral pentru temporizatoarele protocolului de invitații 0.1. Atașamentele conversațiilor private și extensia Messenger pentru fișiere în grup sunt mecanisme separate.

#### Repetarea laboratorului

Sunt necesare Tor și tor-gencert, Dart, JDK 21, clasele JVM ale punții Bramble, TorPlugin, TorRemote, MessengerTorService, TorBridges, biblioteca de control net.freehaven din sursele Tor Android fixate de tool/simplex/tor.sh și dependențele lor (inclusiv android.jar și flutter.jar). Include aceste clase atât la compilare, cât și în LAB_CLASSPATH. Compilează tool/private_routes/BriarTorLab.kt în același modul Kotlin cu clasele Bramble sau cu opțiunea -Xfriend-paths către directorul compilat. Din rădăcina proiectului, cu variabilele de mediu pentru directorul binarelor și classpath-ul complet, rulează comanda de mai jos.

```sh
python3 -B tool/private_routes/tor_lab.py "$TOR_BIN_DIR" "$LAB_CLASSPATH"
```

Scriptul pornește opt relee, între care o autoritate, și doi clienți. Folosește exclusiv loopback, fără relee de ieșire. Porturile locale sunt 39100–39107, 39200–39207, 39308–39309 și 39408–39409. Probele verifică TestingTorNetwork înainte de a crea servicii. Materialul de test este efemer. Nu folosi date de producție.

- onion_lab.dart execută OnionLink cu SOCKS real, schimbă generația de rețea și revocă accesul. Mesajele sunt sintetice. Se verifică separat biblioteca nativă SimpleX cu SMP local prin tor_native_test.dart.
- BriarTorLab.kt folosește două instanțe ale punții Messenger, cu port virtual 80, asociere, confirmări în ambele sensuri, redeschiderea sesiunilor, atașament sintetic temporar, invitație cu notă, aderare, postare, răspuns și ieșire. Controlul Tor din laborator înlocuiește serviciul Android. Restaurarea utilizează starea serializată în memorie, fără a testa Android Keystore.
- check_briar_sync.sh folosește clasele oficiale BDF și BSP și verificări JDK. Aceste probe nu rulează aplicația oficială Briar. Înainte de lansare trebuie repetate schimburile cu Briar Android prin Tor public, inclusiv după repornirea procesului și schimbarea rețelei.

La rularea de la zero, ambele instanțe Tor au ajuns la 100%. Probele OnionLink și ambele sesiuni Bramble au trecut. Închiderea prematură a unui socket poate raporta separat o eroare asincronă de scriere pe IOSink.done. OnionLink tratează închiderea fără a considera pachetul livrat. Testul de regresie verifică lipsa confirmării și activarea pauzei dintre încercări.

### Pornirea Tor public și verificarea fluxurilor Bramble

În modul fără punți, dacă verificările nu obțin un port Tor valid timp de 180 de secunde pe același tip de rețea, Messenger cere oprirea serviciului. La următoarele cicluri de sincronizare reia pornirea după 30, 60, 120, 240 și apoi cel mult 480 de secunde de pauză. Un port valid sau schimbarea tipului de rețea resetează penalizarea. Acest interval măsoară absența unui circuit utilizabil, nu procentul de progres. O conexiune foarte lentă poate depăși limita. La utilizarea punților, verificarea finală are loc înaintea schimbării transportului la expirarea celor 90 de secunde. Nu se activează punți fără opțiunea utilizatorului și nu se trece la conexiune directă în afara Tor.

Proba cu Tor 0.4.9.15 în mediul de dezvoltare, fără adrese de contacte, a ajuns la 5% fără proxy și la 14% prin proxy-ul HTTPS al mediului. În primul caz conexiunile au fost refuzate. În al doilea caz conexiunile s-au închis în timpul negocierii cu releele. Aceste rezultate nu stabilesc comportamentul rețelei telefonului. Configurația proxy din laborator nu a fost introdusă în aplicație.

Scriptul check_briar_sync.sh compilează separat clasele de transport Bramble din arhiva oficială indicată în BRAMBLE_NOTICE.md. Pe fluxurile de test în ambele sensuri, un capăt folosește clasele oficiale și celălalt clasele Messenger. Sunt comparate datele după citirea tuturor cadrelor, inclusiv ultimul. Cheile sunt sintetice și generate pentru fiecare flux. Proba nu execută acordul inițial al cheilor cu un client Briar oficial.

Pentru validarea finală sunt necesare două dispozitive, unul cu Briar oficial. Testează schimbul reciproc de linkuri de asociere, confirmarea identității, mesaje în ambele sensuri, fotografii, invitații de grup și răspunsuri. Repetă după trecerea de la Wi-Fi la date mobile și după închiderea și repornirea proceselor. Verifică absența duplicatelor, a retrimiterilor după confirmare și a extensiilor Messenger pe clientul oficial.

### Punți și verificări de interoperabilitate

La termenul de 90 de secunde, dacă nu există port valid, Messenger verifică progresul raportat de Tor. Android transmite către Flutter doar procentul din status/bootstrap-phase. Pentru valori între 15 și 99 inclusiv, strict crescătoare față de verificarea precedentă a aceleiași încercări, sunt permise cel mult două prelungiri de câte 90 de secunde. Un procent nu constituie confirmarea unui circuit. Nu se modifică opțiunile utilizatorului privind punțile sau Snowflake. WebTunnel acceptă și prefixul Bridge, verifică IP-ul și porturile și nu păstrează adresa în preferințe.

Probele de conectare din mediul de dezvoltare au folosit Tor 0.4.9.15 și Lyrebird 0.10.0 pentru Linux din Tor Expert Bundle 16.0.4, verificat cu suma publicată de Tor Project. Cele șapte linii obfs4 și două Snowflake din resursa Orbot a aplicației coincid cu cele din pachet. După 140 de secunde obfs4 a rămas la 2% cu erori SOCKS, iar Snowflake la 10% cu refuz la conexiunea către broker. Pentru WebTunnel au fost verificate configurația cu adresă sintetică și inițializarea procesului local SOCKS5. Nu a fost disponibilă o linie WebTunnel reală. Aceste teste nu execută IPtProxy pe Android.

Proba de interoperabilitate folosește acum și RecordReaderImpl și RecordWriterImpl din arhiva oficială Briar pe partea upstream. Verificarea clientului Android oficial prin Tor public, inclusiv asocierea, reconectarea și grupurile cu mai mulți membri, rămâne deschisă.

### Sesiuni Briar fără trafic

În sursele Briar verificate, TorPluginFactory definește MAX_IDLE_TIME la 30 s, TorPlugin folosește un termen de citire dublu, iar DuplexOutgoingSession apelează recordWriter.flush() în perioadele fără date. Messenger verifică timpul monoton de la ultima scriere în timpul operațiunii briarPoll existente pe firul IO. La prima verificare după 30 s fără scrieri, trimite un cadru de transport criptat fără mesaj BSP. Confirmările și mesajele obișnuite repornesc termenul. Nu există un timer nou sau o trezire suplimentară a telefonului. Dacă Android suspendă procesul, intervalul nu este garantat. Eșecul scrierii închide sesiunea pentru a permite recuperarea normală.

În fundal, două verificări la interval de 8 s puteau face ca starea Tor să expire înainte de următorul control. Când starea e expirată, sincronizarea așteaptă reverificarea pe ruta curentă înainte de a decide dacă sesiunea Briar trebuie închisă. Condițiile privind verificarea identității, profilul de securitate, rețeaua și portul SOCKS rămân active.

Proba JVM check_briar_sync.sh introduce un cadru gol între două fragmente ale unei înregistrări în ambele sensuri și verifică egalitatea datelor după decodare. În laboratorul Tor, BriarTorLab.kt așteaptă 96 s după reluare fără a trimite mesaje, verifică lipsa unor înregistrări noi și apoi solicită schimburi bidirecționale cu confirmări pe aceleași conexiuni. Această probă nu simulează suspendarea Android.

### Verificarea ascultătorului SOCKS și negocierea clienților Briar

TorPlugin cere starea circuitului și lista ascultătorilor SOCKS în aceeași comandă GETINFO. Este acceptat un singur ascultător, pe 127.0.0.1, cu port între 1 și 65535 și circuit stabilit. Portul static memorat în TorService poate aparține unei instanțe anterioare după schimbarea punții. Atât verificarea pentru SimpleX cât și accesul Bramble folosesc informația de pe conexiunea curentă. Laboratorul folosește TorControlConnection pentru autentificarea locală, citirea portului și administrarea serviciilor Onion, în loc de comenzi construite separat pentru test.

La negocierea BSP, un contact care anunță doar clientul pentru mesaje private poate continua conversația individuală. Trimiterea pentru grupuri necesită ca partenerul să fi activat atât clientul pentru grupuri private cât și clientul de invitații cu versiunea majoră 0. Transferurile Messenger în grup necesită și anunțarea extensiei specifice. O revizie mai veche nu modifică starea curentă. Mesajele în așteptare dintr-un grup neacceptat rămân în coadă fără să împiedice trimiterea ulterioară a unui mesaj privat.

Starea locală de reluare stochează și disponibilitatea grupurilor. Înregistrările vechi fără acest câmp se pot citi. Expedierea către grupuri așteaptă o confirmare de capabilități din partea contactului. Un client vechi care nu repetă anunțul după reconectare poate necesita o nouă asociere. Nu s-a testat revenirea la un APK anterior.

Verificarea prin Tor public în directoare noi, cu aceleași linii oficiale, a durat 115 secunde. obfs4 a rămas la 2%, Snowflake la 10%. Nu a fost disponibilă o linie WebTunnel de producție. Aceste măsurători provin din mediul Linux, nu dintr-o sesiune cu telefonul utilizatorului.

### Reluarea negocierii și schimbarea punților

Versiunea anunțului de capabilități Briar se salvează în starea criptată a sesiunii, înainte de confirmarea BSP. Se salvează și o creștere de versiune care nu schimbă funcțiile disponibile. După reconectare, o versiune mai veche sau o declarație contradictorie cu același număr nu înlocuiește starea salvată. Extensiile Messenger necesită în continuare o declarație pe conexiunea curentă. La eroare de stocare, starea din memorie revine la valorile anterioare și nu se trimite confirmarea. Testul restoredCapabilitiesIgnoreDelayedUpdatesAndWaitForStorageBeforeAck verifică și citirea celor trei forme vechi ale stării de reluare.

Dacă Android semnalează tor_config înainte să pornească serviciul, BridgeCycle trece la următoarea configurație permisă cu pauza obișnuită. Nu așteaptă expirarea celor 90 de secunde și nu folosește un procent vechi pentru prelungire. O eroare temporară de control nu este tratată ca o configurație invalidă. La schimbarea tipului de rețea în timpul pornirii, se preferă transportul care a funcționat ultima dată pe acel tip de rețea. Un circuit deja activ rămâne supus verificării curente. Nu se persistă nume de rețele, adrese de punți sau URL-uri WebTunnel în această preferință.

### Confirmări după reluarea transferurilor private

Pentru fotografiile private noi, istoricul criptat păstrează ID-ul BSP al fiecărui atașament împreună cu mesajul. După reconectare, o ofertă mixtă primește confirmări pentru înregistrările deja salvate și o cerere doar pentru cele lipsă. La retransmiterea directă a unei părți cunoscute, sesiunea poate confirma partea independent de antet. Intrările vechi fără ID de atașament rămân lizibile. ID-urile lipsă nu sunt reconstruite. La expirare, din mesaj rămân numai identificatorii pentru deduplicare. Sesiunea nativă preia cel mult 256 de ID-uri expirate recente și până la 256 de mesaje cu maximum zece atașamente fiecare.

CheckBriarSync verifică oferta mixtă și retransmisia directă folosind implementarea Bramble din sursele Briar. Testele Flutter acoperă repornirea înaintea confirmării, expirarea, coliziunea cu ID-ul antetului și eșecul scrierii. Aceste verificări nu certifică interoperabilitatea cu aplicația instalată.

La expirarea ferestrei de pornire Tor, o eroare a canalului de control duce la rotația punții chiar dacă există o valoare veche de progres. O eroare tranzitorie înainte de termen permite reîncercarea pe aceeași punte.

### Anularea conexiunilor și izolarea SOCKS

BrambleLive preia socketul de ieșire înaintea conectării la proxy și socketul de intrare înaintea negocierii inițiale. Închiderea sesiunii întrerupe și citirea blocată la salutul SOCKS. Testul closingContactInterruptsPendingSocksNegotiation cere închiderea în două secunde cu proxy local care nu răspunde.

Messenger OnionLink cere metoda SOCKS5 cu utilizator și parolă pentru IsolateSOCKSAuth. Utilizatorul este aleator și rămâne în memorie pentru un singur contact și o singură ofertă pe rețeaua curentă. Se regenerează la schimbarea rețelei sau ofertei și se elimină la revocare. Negocierea anonimă nu este acceptată. Această separare nu garantează că releele folosite de două circuite sunt diferite.

La detașarea motorului Flutter, executorul Tor termină operațiile de curățare deja programate. O pornire eșuată declanșează ștergerea configurației parțiale. Ștergerea se încearcă inclusiv la eroarea de oprire a transportului. Terminarea forțată a procesului Android nu garantează executarea acestor operații.

Laboratorul Tor izolat a confirmat schimbul OnionLink, reconectarea și revocarea, precum și două runde Bramble cu confirmări în ambele sensuri, 96 de secunde de inactivitate, atașament temporar și fluxul de grup. Verificarea cu aplicația oficială instalată prin punți publice rămâne deschisă.

### Schimbarea rețelei în timpul asocierii

BriarWindow respinge rezultatele vechi și la prima asociere. Dacă se schimbă rețeaua în timpul încărcării istoricului, nu pornește negocierea cu invitația veche. Dacă pornirea nativă returnează târziu un identificator de sesiune, acesta este închis. Rezultatul întârziat al citirii unei identități nu activează reconectarea. Panoul cere linkuri noi pentru asocierea întreruptă. Asocierile persistente cu reluare activată folosesc în continuare reconectarea automată.

Verificarea portului SOCKS reține generația rutei înaintea citirii stării Tor. Un rezultat întârziat după schimbarea rețelei sau în timpul publicării serviciului Onion nu prelungește validitatea portului cu zece secunde. Testul tor_native_test.dart cu SimpleX nativ și o poartă Tor de test a reprodus lipsa celei de-a doua verificări și a trecut după remediere.

Proba Linux de 95 de secunde, cu directoare noi și configurațiile de punți incluse, a ajuns la 2% pentru obfs4 și 10% pentru Snowflake. Nu s-a stabilit un circuit public. Nu a fost disponibilă o punte WebTunnel reală.

### Asocierea Briar și întârzierea publicării Onion

Verificarea separată a linkului folosește aceeași așteptare a descriptorului Onion ca asocierea din conversație. La o adresă încă indisponibilă, se permite o nouă încercare numai înaintea negocierii Bramble, cu reverificarea portului Tor. Refuzul permanent oprește încercarea. Intervalul de 120 de secunde se împarte între pauze și conectare. Răspunsul local SOCKS la negocierea metodei are în continuare o limită de 18 secunde, iar stabilirea circuitului poate utiliza timpul rămas. Apelul Flutter de verificare are o limită de 185 de secunde pentru ambele roluri. Generarea unui link rămâne limitată la 60 de secunde.

Citirea ContactExchange urmează regulile ACCEPT și IGNORE din ContactExchangeManagerImpl pentru versiunea 1. Singura înregistrare de identitate necesară este CONTACT_INFO. Înregistrările de tip necunoscut din aceeași versiune pot preceda sau urma identitatea. Messenger limitează totalul lor la 16 pentru fiecare schimb. O a doua identitate, o versiune incompatibilă sau o înregistrare trunchiată întrerupe negocierea. Semnătura și asocierea cu identitatea salvată rămân obligatorii.

CheckBriarSync generează înregistrări cu RecordWriterImpl din sursele oficiale. BriarTorLab verifică separat negocierea fără salvarea unui contact înainte de asocierea persistentă. Ambele capete din laborator rulează codul Messenger. Acest test nu validează aplicația oficială instalată sau accesul la punțile Tor publice.

### Confirmarea punții și validarea mesajelor de către Briar

TorPlugin cere UseBridges și ClientTransportPlugin în aceeași comandă GETCONF. În modul cu punți, un răspuns incompatibil cu transportul și portul IPtProxy curente declanșează oprirea serviciului și rotația configurată. O eroare temporară de citire rămâne distinctă de un răspuns incompatibil. Pentru publicare Onion și accesul Briar, pluginul verifică portul și conexiunea de control ale aceleiași instanțe Tor. Verificarea offline a configurațiilor obfs4, Snowflake și WebTunnel folosește aceeași comandă.

Proba Linux de 120 de secunde a atins 2% pentru obfs4 cu 48 de erori SOCKS și 10% pentru Snowflake cu 19 refuzuri de conexiune. Rezultatele sunt locale acestui mediu. Nu s-a testat o punte WebTunnel publică și nu s-a executat IPtProxy pe Android.

Scriptul check_briar_sync.sh compilează și PrivateMessageValidator din sursele oficiale Briar, cu cititorul BDF și encoderul de metadate asociate. CheckBriarValidator trimite prin BrambleChat text UTF-8, text temporar și un atașament sintetic la MAX_IMAGE_SIZE cu antet temporar. Validatorul citește cele patru înregistrări și respinge o înregistrare invalidă de control. Limita imaginii emise de Briar este 32.668 de octeți. Proba separată de 32 KiB verifică limita corpului BSP, inclusiv descriptorul. Aceste teste nu acoperă aplicația oficială instalată, persistența pe telefon sau decodarea imaginii sintetice.

După restaurarea unui istoric neordonat, un POST de grup folosește ca predecesor cel mai recent JOIN sau POST anterior al aceluiași autor. Fragmentele de fișier nu sunt predecesori valizi. Extensia Messenger pentru fișiere de grup rezervă separat loc pentru cele 35 de fragmente ale unui fișier de 1 MiB sosit înainte de JOIN și pentru 32 de postări. Acest test nu atestă transferul fișierelor de grup cu aplicația oficială Briar.

### Izolarea motorului Tor pe Android

Serviciul intern MessengerTorService rulează în procesul privat `:tor`. Pluginul Flutter păstrează ciclul de viață al punților. Serviciul acceptă prin Binder doar cereri de la același UID pentru verificarea portului și a configurației, progres și administrarea adreselor Onion. Publicarea verifică din nou portul SOCKS înainte de ADD_ONION. La pierderea serviciului se invalidează conexiunea curentă.

În laborator, BriarTorLab folosește TorRemote.handle pentru comenzile transmise către cele două instanțe Tor. Proba nu exercită transportul Binder Android. Pe telefon, verificați separat oprirea după conectare, revenirea din fundal și repornirea după pierderea procesului Tor. Procesul principal trebuie să rămână activ, iar profilul privat să nu treacă pe transport direct. Repetați cu fiecare tip de punte și confirmați schimbul cu aplicația oficială Briar pe un al doilea dispozitiv. Nu atașați configurația punții sau jurnale brute la raport.

### Verificări locale după 0.66.177

BridgeCycle păstrează timpul scurs și progresul unei porniri în curs atunci când Android schimbă transportul de rețea, dacă instanța nativă rămâne aceeași. Astfel, alternarea Wi-Fi și date mobile nu poate amâna la infinit încercarea următoarei punți. La import, WebTunnel acceptă și ordinea `ver` înainte de `url`, cu aceeași validare a liniei unice și a URL-ului HTTPS.

Tor Linux a validat configurațiile celor trei transporturi cu rețeaua dezactivată, folosind o adresă fictivă pentru WebTunnel. În două probe publice separate de 130 s cu Lyrebird și lista inclusă, obfs4 a ajuns la 2% cu 49 de erori SOCKS, iar Snowflake la 10% cu 22 de conexiuni refuzate de pe calea către broker. Nu există confirmare de circuit public. Pe Android rămân de verificat IPtProxy și o punte WebTunnel reală furnizată de Tor Project. Nu include liniile de punte în rapoarte.

Pentru invitații de grup Briar, Messenger anunță suport pentru versiunea 0.1 și citește în continuare formatul 0.0. Reviziile de negociere 11 și 12 permit actualizarea capabilităților salvate anterior. La expirare, invitația fără răspuns dispare local și identificatorul se păstrează pentru deduplicare. Pentru o invitație acceptată, nota expiră, iar datele necesare verificării apartenenței rămân. Nu se emite automat un refuz. Un mesaj datat cu peste 24 de ore în viitor este ignorat fără confirmare, iar citirea fluxului continuă. Verificarea cu validatoare și componente Bramble compilate din surse nu acoperă aplicația oficială instalată pe un al doilea telefon.

## Verificarea asocierii automate pe Android

Se folosesc două profiluri de test Messenger cu identități verificate și o legătură SimpleX funcțională. Verificarea aplicației oficiale Briar se face separat, prin invitația Briar. Clientul oficial nu interpretează mesajele de asociere automată Messenger.

1. Activează asocierea pe un singur telefon. Nu trebuie să apară o rută automată nouă. Activeaz-o și pe al doilea telefon. Verifică apariția rezervelor fără introducerea vreunei adrese.
2. Pentru Nostr, folosește rețele separate, profilul echilibrat și dezactivează celelalte căi de livrare în rețeaua de test după asociere. Păstrează serviciul SimpleX activ în aplicație. Trimite un text unic în fiecare sens, verifică transportul efectiv și confirmarea după redeschidere. Repetă cu primul releu indisponibil. Mesajul trebuie să apară o singură dată inclusiv după revenirea SimpleX.
3. Pentru Onion, permite Tor și Onion în profilul maxim pe ambele dispozitive. Verifică livrarea în ambele sensuri după repornirea unui singur telefon. Repetă invers și după trecerea de pe Wi-Fi pe date mobile. Verifică transportul de livrare separat de starea de configurare. O livrare prin SMP nu confirmă Onion. Verifică absența conexiunilor directe Nostr și LAN.
4. Pentru Briar oficial, notează versiunea instalată. Verifică invitația în fiecare sens, mesajele temporare, o fotografie, un album, reluarea după pierderea conexiunii și intrarea și ieșirea dintr-un grup. Verifică fiecare confirmare pe ambele dispozitive. Extensiile de fișiere proprii Messenger nu sunt o funcție a clientului oficial.
5. Oprește asocierea și repornește telefonul. Rutele automate locale trebuie să rămână oprite. Evită includerea adreselor Onion, cheilor, invitațiilor sau conținutului conversațiilor în rapoarte.

### Probă de citire Nostr fără trimitere

Cu Python 3.11+ și websockets 15 sau 16, rulează `python3 tool/private_routes/check_public_nostr.py`. Proba folosește proxy-ul HTTPS al mediului dacă este configurat. Fiecare releu primește o interogare pentru un destinatar aleatoriu diferit și evenimente de tip 1059. La o eroare HTTP 502, 503 sau 504 fără Retry-After, proba reîncearcă negocierea o singură dată. Nu sunt necesare chei sau date din Messenger. Releele pot observa IP-ul conexiunii. EOSE indică terminarea citirii istoricului disponibil pentru acea cerere. Acceptarea scrierii și livrarea între telefoane trebuie verificate separat. Un mesaj AUTH în timpul probei nu autorizează autentificarea automată.

În laborator, testul NostrLoop întrerupe salvarea spre sfârșitul unei pagini de 128 de evenimente și verifică reapariția întregului lot neconfirmat. PeerRoutesTest verifică reîncercarea după erori temporare Tor de introducere și rendezvous, oprirea la revocare și refuzul imediat pentru adrese sau autorizări invalide. CheckBriarWire verifică și ordinea canonică BDF a proprietăților de transport cu cititorul oficial.

### Confirmarea livrării Nostr

Testul `automatic_routes_test.dart` simulează două telefoane și canalele native. După negocierea automată, ambele direcții SimpleX raportează erori de trimitere. Testul verifică salvarea în baza destinatarului, lipsa duplicatelor și marcarea livrării prin Nostr după întoarcerea confirmării. O probă separată deschide simultan rutele a două contacte diferite.

`NostrReceipt.kt` și `nostr_receipt.py` constituie o probă separată, cu efect extern. Nu se rulează automat. Numai cu autorizare explicită, compilează NostrReceipt împreună cu NostrTransport și SDK-ul JVM, apoi folosește Python 3.11+ cu websockets 15 sau 16 și comanda `python3 tool/private_routes/nostr_receipt.py --send-synthetic "$CLASSPATH"`. Proba încearcă relay.damus.io și poate trece la nos.lol numai înainte de generarea pachetului. Folosește două conexiuni verificate înainte de trimitere, identități temporare și două evenimente NIP-59 cu expirare solicitată după zece minute. Releul poate păstra copii și metadate. Pachetul conține date aleatorii, iar confirmarea conține amprenta acestora. Se verifică expeditorul și conținutul la fiecare capăt prin codul Kotlin al aplicației. Conexiunile WebSocket sunt gestionate de Python. Un răspuns OK de la releu, singur, nu dovedește primirea pe Android.


### Verificări publice și compatibilitate

Prima din două probe Nostr autorizate s-a oprit la HTTP 503 înainte de trimitere. A doua a trecut la nos.lol înainte de crearea identităților temporare. Pachetul și confirmarea au fost acceptate de releu, citite pe conexiuni separate și verificate cu implementarea Kotlin NIP-59. Această probă nu acoperă selecția automată a transportului pe telefon, care a fost testată separat prin simulare.

Verificarea JVM a capabilităților folosește ClientVersioningValidator, BdfMessageValidator și cititorul canonic din sursele Bramble. O interfață redusă ClientHelper furnizează numai decodarea listei. Testul verifică mesajul emis de Messenger, metadatele și respingerea unei revizii negative. Aplicația Android oficială nu a fost executată.
