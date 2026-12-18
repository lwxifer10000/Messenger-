# Messenger 0.66.104+6704 · Audit funcțional

**Verdict parțial.** În cele trei treceri am separat 105 comportamente și trasee de utilizare. 43 au fost verificate direct la nivelul indicat, dintre care 38 au trecut fără intervenție și 5 au necesitat remedieri. Încă 43 au fost exercitate numai prin simulare. 5 au dovezi parțiale, 12 sunt blocate și 2 nu au fost testate. Nu există un eșec reproductibil deschis în cele cinci regresii corectate. Acesta nu este un certificat de funcționare integrală.

| PASS | FIXED | SIMULATED | PARTIAL | BLOCKED | UNTESTED | FAIL | Total |
|---:|---:|---:|---:|---:|---:|---:|---:|
| 38 | 5 | 43 | 5 | 12 | 2 | 0 | 105 |

Un rând evaluează un rezultat observabil la un nivel precizat. O funcție exercitată de un test widget poate avea PASS pentru afișare și o probă BLOCKED distinctă pentru hardware. Cele 105 trasee sunt o grupare de audit. Inventarul tehnic acoperă separat declarațiile și interacțiunile din cod. Numărul total de combinații, gesturi și ramuri posibile nu este cunoscut.

- [Registrul probelor](docs/functional/cases.tsv) leagă ID-urile de fișierul și numele exact al testului. B indică baza, D suita Flutter cu acoperire, V retestarea integrală, T testele suplimentare, Release și Debug testele Gradle. Numerele identifică această execuție. La o nouă rulare se folosesc numele, deoarece ordinea paralelă poate varia.
- [Metode și rezultate](FUNCTIONAL_TEST_MATRIX.md) descrie mediul, comenzile, execuțiile locale și probele fizice restante. [Fișele F01–F05](FUNCTIONAL_FIXES.md) documentează cauzele și retestările. [Jurnalul](FUNCTIONAL_PROGRESS.md) permite reluarea fără publicare.
- La PASS și SIMULATED proba de referință a trecut în mediul indicat și nu a necesitat modificări în acel scenariu. Pentru FIXED se aplică retestarea din fișa F. La PARTIAL, BLOCKED și UNTESTED observația precizează ce lipsește. Dovezile din fișierele .log și capturile provin din pachetul local de audit.
- Fișierele Dart sunt în lib, în principal core, ui/views, ui/components, data, crypto, services și simplex. Sursele Kotlin și Java sunt sub android/app/src/main/java/io/github/nahida4479/ripplo. Fișierele fără cale completă pot fi găsite după nume în inventarul surselor.
- Nu am identificat comenzi dedicate pentru editarea unui mesaj deja transmis sau blocarea și deblocarea explicită a contactelor. Retragerea, ștergerea, refuzul și silențierea sunt fluxuri distincte. Nu am adăugat funcții noi. Nu am identificat un transport de mesaje Bluetooth Classic separat de BLE. Nu am reintrodus protocoale retrase.

## Pornire, acces și interfață

| ID | Stare | Funcție și sursă | Rezultat așteptat | Observație și limită | Probe |
|---|---|---|---|---|---|
| M001 | **PASS** | Navigare · `app_shell.dart` | Deschide lista și schimbă fila | Taburile au schimbat ecranul în testul widget | D-795 D-805 |
| M002 | **PASS** | Blocare · `lock_overlay.dart` | Izolează conversațiile și poziționează identitatea în limba aleasă | Stratul de blocare a împiedicat citirea și atingerea conversației | D-124 D-802 |
| M003 | **SIMULATED** | Autentificare · `app_lock.dart` | Refuză autentificarea veche, absentă sau cu ceas întors | Răspunsurile simulate nu au deblocat profilul restaurat | D-195 D-196 D-201 D-203 |
| M004 | **PASS** | Teme și accesibilitate · `settings_view.dart` | Păstrează ordinea rețelei pe 320 dp la 140% în ambele limbi | Randări deschise și închise, rândurile au încăput în proba țintită | D-1162 D-1164 D-1402 D-1404 |
| M005 | **PASS** | Traduceri · `translations.dart` | Sincronizează cheile, variabilele și preferința RO sau EN | Cheile și parametrii au trecut comparația, inclusiv erorile video | D-385 D-816 D-820 D-822 |
| M006 | **PASS** | Emoji și mișcare · `animated_symbol.dart` | Pornește la atingere și respectă reducerea mișcării | Animația se oprește și poate fi reluată | D-757 D-763 D-764 |
| M007 | **SIMULATED** | Identitate și setări · `messenger_core.dart` | Respinge numele gol, persistă profilul și opțiunile | Datele au fost recitite din magazinul de test | D-405 D-406 |
| M008 | **SIMULATED** | Poza de profil · `messenger_contacts.dart` | Verifică imaginea și distribuie în contextul mesajului | Profilul a ajuns la perechea de test | D-413 D-414 |
| M009 | **SIMULATED** | Permisiuni · `runtime_permissions.dart` | Cere capabilitățile necesare prin puntea nativă | Delegarea și schimbarea permisiunii au fost exercitate cu adaptor de test | D-183 D-185 D-257 |
| M010 | **SIMULATED** | Partajare externă · `incoming_share_check.dart` · `find_friend_view.dart` | Permite examinarea și anularea înainte de trimitere | Un link TikTok a putut fi anulat fără expediere în test | D-1458 |
| M011 | **PARTIAL** | Redare externă · `PlayerPage.kt` · `EmbeddedPlayer.kt` | Redă numai după acțiune și tratează sunetul | Chromium local cu pagini de probă a primit play și unMute. Volumul Android și site-urile reale rămân neverificate | player.log |
| M012 | **UNTESTED** | Acțiuni Android din alte aplicații · `AndroidManifest.xml` · `MainActivity.kt` | Selectarea efectivă din meniul TikTok deschide Messenger cu conținutul corect | Interfața terță și selectarea efectivă nu au fost operate | Android real |

## Contacte, grupuri și mesaje

| ID | Stare | Funcție și sursă | Rezultat așteptat | Observație și limită | Probe |
|---|---|---|---|---|---|
| M013 | **PASS** | Link de contact · `contact_card_codec.dart` | Acceptă reîmpachetarea și refuză un card alterat | Transformarea inversă și validările au trecut | D-844 D-845 |
| M014 | **PASS** | Cadre QR · `qr_code_encoder.dart` · `add_contact_sheet.dart` | Reasamblează și verifică secvența inclusiv în dezordine | Cadrele repetate și suma greșită au fost tratate explicit | D-1460 D-1461 D-1462 |
| M015 | **BLOCKED** | Scanare optică · `qr_scanner.dart` | Focalizare și citire cu camera în lumină variabilă | Lipsesc camera Android și al doilea ecran fizic | Două dispozitive |
| M016 | **SIMULATED** | Acceptare în radar · `nearby_people_view.dart` · `messenger_contacts.dart` | Păstrează deschisă lista în timpul acceptării și primește primul mesaj | Acceptarea simultană cu livrarea și ecranul expeditorului au trecut cu și fără radar | D-341 D-444 D-463 D-490 |
| M017 | **SIMULATED** | Invitații întârziate · `messenger_invites.dart` | Nu reînvie cererea după ștergere, înlocuire sau ascunderea profilului | Răspunsurile vechi au fost respinse, acceptarea offline s-a reluat | D-352 D-366 D-388 D-439 |
| M018 | **SIMULATED** | Ștergere contact · `messenger_contacts.dart` | Elimină conversația și sesiunea, împiedică salvarea tardivă | După eliminare contactul nu a reapărut | D-432 D-433 D-1432 |
| M019 | **PASS** | Meniu conversație · `chat_list_view.dart` | Gestionează marcaje, fixare, silențiere și arhivă | Meniul a funcționat în widget, fără foldere | D-632 D-1393 |
| M020 | **PASS** | Ciornă și căutare · `conversation_view.dart` · `chat_tools.dart` | Conservă textul la revenire și gestionează căutarea | Redeschiderea panoului și opțiunile locale au păstrat ciorna de test | D-889 D-1494 |
| M021 | **PASS** | Meniu mesaj · `message_actions.dart` | Permite selectarea, fixarea și răspunsul pe ambele părți | Widget verificat în ambele teme | D-647 D-650 |
| M022 | **PARTIAL** | Redirecționare multiplă · `message_actions.dart` | Arată doar destinații eligibile, cere acordul și trimite către ținta selectată | Apăsarea lungă a exclus cererile, conflictele și grupul doar pentru anunțuri. Alegerea a cerut confirmare și a permis anularea. Trimiterea mixtă până la destinatar rămâne neprobată | V-583 extraUI.log test/message_actions_test.dart |
| M023 | **PARTIAL** | Copiere și expirarea clipboardului · `message_actions.dart` · `private_clipboard.dart` | Copiază numai textul și semnalează eșecul | Apăsarea a transmis doar textul către copySensitive și a afișat eroarea la refuz simulat. Expirarea între aplicații nu a fost verificată fizic | V-585 extraUI.log Release-2468 |
| M024 | **SIMULATED** | Text bidirecțional · `messenger_messages.dart` | Trimite între doi utilizatori, respinge text invalid | Două nuclee de test au făcut schimb de mesaje cu transport de test | D-520 D-521 |
| M025 | **SIMULATED** | Citat și legendă · `messenger_messages.dart` · `conversation_view.dart` | Afișează originalul local | Citatul fabricat nu a fost afișat | D-548 D-593 |
| M026 | **PASS** | Reacții în interfață · `message_actions.dart` | Folosește colecția animată și nu deplasează lectura | Poziția și numărul pe autor au fost verificate inclusiv la actualizări întârziate | D-602 D-613 D-638 D-642 |
| M027 | **SIMULATED** | Reacții offline · `messenger_messages.dart` | Sincronizează doar alegerea finală | Retragerea, înlocuirea în timpul criptării și ceasurile inversate au trecut | D-680 D-689 D-690 D-691 |
| M028 | **SIMULATED** | Retragere în grup · `messenger_messages.dart` | Livrează retragerea inclusiv unui membru revenit online | Au primit retragerea atât participantul anterior, cât și cel offline | D-692 |
| M029 | **SIMULATED** | Creare grup și permisiuni · `messenger_messages.dart` | Distribuie lista și limitează anunțurile la proprietar | Invitația de înlocuire a fost ignorată, distribuția s-a reluat după restart | D-534 D-1310 D-1342 |
| M030 | **SIMULATED** | Confirmări de grup · `messenger_saved.dart` · `message_receipt.dart` | Separă livrarea parțială și reîncearcă pentru membrul lipsă | Grupul parțial nu a primit două bife | D-533 D-883 D-927 D-1656 |
| M031 | **PASS** | Autori și detalii de grup · `conversation_view.dart` · `chat_tools.dart` | Afișează autori diferențiați și filtrează la alegere | Culorile și păstrarea ciornei în detalii au trecut testele | D-621 D-1468 |
| M032 | **PARTIAL** | Modificare ulterioară a componenței · `messenger_messages.dart` · `chat_tools.dart` | Separă rolurile și istoricul la schimbarea listei | Crearea și verificarea proprietarului există. Nu am identificat un flux complet de administrare dinamică și ieșire în această versiune | D-534 createGroup |
| M033 | **PASS** | Bife și releu · `message_receipt.dart` | Separă acceptarea de releu, livrarea și progresul | O bifă la acceptare, două după confirmarea telefonului, verificate și vizual | D-882 D-883 D-884 relayWaiting.png relayConfirmed.png |
| M034 | **FIXED** | F01 Citire automată · `conversation_view.dart` · `messenger_reads.dart` | Confirmă numai rândurile vizibile după afișare | p20 nu mai primește confirmare înainte de derulare, p0 rămâne eligibil când utilizatorul revine | D-585 D-590 D-516 |
| M035 | **PASS** | Conversație acoperită · `conversation_view.dart` | Amână citirea în fundal, sub apel, blocare și rută suprapusă | Confirmarea a așteptat reapariția conversației în widget | D-603 D-604 D-607 D-611 |
| M036 | **SIMULATED** | Recuperare inbox · `messenger_core.dart` · `Inbox.kt` | Confirmă după scriere, reia după eroare fără dubluri | Întreruperea după commit nu a dublat mesajul, contorul sau notificarea | D-685 D-686 D-687 D-688 |
| M037 | **SIMULATED** | Coada de ieșire · `messenger_messages.dart` | Păstrează ordinea, oprește la ștergere și revine după refuzul scrierii | Textul și imaginea au revenit la starea anterioară, o singură expediere după semnale repetate | D-1597 D-1598 D-1653 D-1662 |
| M038 | **PASS** | Scrieri concurente · `history_cursor.dart` · `app_database.dart` | Aplică operațiile mai recente peste istoricul deja citit | Ștergere, inserare și înlocuire verificate pe ambele căi de citire în memorie | D-1583 D-1584 |
| M039 | **PASS** | Paginare și stres · `history_cursor.dart` · `HistoryPage.kt` | Limitează memoria și validează cursoarele | 20.000 de mesaje sintetice, 120 salturi, maxim 80 de rânduri în fereastra măsurată | D-1585 T-92 Release-2540 Release-2541 |
| M040 | **FIXED** | F02 Imagine deteriorată · `messenger_messages.dart` · `database_vault.dart` | Deschide istoricul valid fără a accepta datele alterate | Textul reapare și citirea explicită a imaginii continuă să eșueze la autentificare | D-509 D-511 |
| M041 | **FIXED** | F03 Imagine în memorie · `messenger_messages.dart` | Asociază previzualizarea numai cu atașamentul corespunzător | Imaginea curentă primește octeții, cea înlocuită nu primește datele vechi | D-507 D-510 |

## Transport, rutare și apeluri

| ID | Stare | Funcție și sursă | Rezultat așteptat | Observație și limită | Probe |
|---|---|---|---|---|---|
| M042 | **PASS** | SMP local · `simplex/chat.dart` · `simplex/native.dart` | Asociază, trimite Unicode și recuperează offline | Două instanțe SimpleX native Linux au folosit serverul local. Destinatarul a preluat textul după oprirea expeditorului | smp.log tool/simplex/integration.dart |
| M043 | **PASS** | Motor Messenger și asociere SMP · `messenger_mobile.dart` · `messenger_invites.dart` | Schimbă invitația și primește după deconectare | După asociere pe două relee locale am oprit primul proces. Mesajul a ajuns o singură dată, starea a devenit delivered prin SMP. Adaptorul de telefon este simulat | offline.log invite.log dual-test.log dual-marker.log test/simplex_test.dart |
| M044 | **SIMULATED** | Recuperare confirmare · `messenger_internet.dart` · `messenger_mobile.dart` | Nu retransmite textul pentru a afla starea | După pierderea confirmării s-a recuperat starea fără al doilea mesaj | D-140 D-266 D-269 D-321 D-345 D-349 |
| M045 | **SIMULATED** | Rutare între transporturi · `Router.kt` · `LinkSelection.kt` | Evită inundarea, invalidatează doar ruta căzută, respectă politica radio | Probe de rețea controlată cu mesaje duplicate, trasee vechi și confirmări străine | Release-2577 Release-2581 Release-2584 Release-2586 Release-2597 |
| M046 | **SIMULATED** | Pierderea legăturii și revenirea · `messenger_handover.dart` · `messenger_mobile.dart` | Păstrează pachetul și elimină din coadă după succes | 294 cicluri în 42,124 s cu transport de test. Niciun element rămas | D-528 D-531 T-66 |
| M047 | **FIXED** | F04 Acceptarea clienților · `SocketAdmission.kt` · `LanTransport.kt` · `WifiAwareTransport.kt` · `WifiDirectTransport.kt` | După o conexiune eșuată acceptă următorul client | Două conexiuni TCP de buclă locală. A doua a primit octetul 42. Pauza și întreruperea au fost injectate | Release-2617 Release-2619 |
| M048 | **FIXED** | F05 Închidere la eșec · `SocketAdmission.kt` · `BleL2cap.kt` | Închide la eșec, nu închide la transferul reușit al resursei | Proba JVM confirmă închiderea o singură dată și refuzul clientului tardiv | Release-2616 Release-2618 |
| M049 | **SIMULATED** | Scanare BLE și schimbarea profilului · `BleScanPlan.kt` · `BleTransport.kt` | Limitează scanările și resetează după recuperare | Modelul de timp a aplicat temporizarea și noul profil | Release-2620 Release-2622 Release-2623 |
| M050 | **BLOCKED** | LAN și descoperire NSD pe Android · `LanTransport.kt` | Descoperire, reconectare și date între două telefoane | TCP local validat separat. NSD și schimbarea punctului de acces rămân neprobate | Două telefoane și router |
| M051 | **BLOCKED** | Wi-Fi Direct și Aware · `WifiDirectTransport.kt` · `WifiAwareTransport.kt` | Formează grupul sau calea Aware, transferă și reface legătura | Fără adaptoare Android în acest mediu | Două telefoane compatibile |
| M052 | **BLOCKED** | BLE GATT, Coded și L2CAP · `BleTransport.kt` · `BleL2cap.kt` | Negociază, fragmentează și reconectează la MTU real | Programarea este testată separat. Emisia și MTU fizic nu au fost măsurate | Două telefoane BLE |
| M053 | **BLOCKED** | Rețele mobile reale · `DefaultRouteWatch.kt` · `messenger_mobile.dart` | Tranziții bidirecționale în IPv4, IPv6 și NAT | Laboratorul nu reproduce operatorii, CGNAT și politica bateriei | Wi-Fi și date mobile |
| M054 | **PASS** | Audio și video WebRTC local · `DirectIce.kt` · `tool/webrtc/local.cjs` | Transferă date și decodează audio și video în ambele sensuri | Două capete native WebRTC pe gazdă. În ultima probă HD 313 și 303 cadre video, 540 și 552 cadre audio din surse sintetice | rtc.log rtcHD.log |
| M055 | **PASS** | Filtre ICE și TURN TLS · `DirectIce.kt` · `rtc_settings.dart` | Respinge candidații nepermiși, păstrează TLS și separă rețeaua locală | Testele Kotlin au filtrat candidații și adresele. Politica UI a refuzat revenirea directă | Release-2473 Release-2474 Release-2476 Release-2480 D-1529 |
| M056 | **PARTIAL** | Traversarea NAT · `DirectIce.kt` · `RtcBridge.kt` | Menține exclusiv releul în modul TURN și verifică STUN | Răspuns STUN local și probe de politică. Nu s-a stabilit un apel real cu TURN prin TLS și CGNAT | D-16 D-17 D-20 rtc.log |
| M057 | **SIMULATED** | Invitații de apel · `messenger_rtc.dart` · `call_manager.dart` | Acceptă, refuză sau anulează fără fantome | Refuzul nu a pornit captură. Mesajele târzii nu au declanșat o nouă sonerie | D-88 D-1683 D-1685 D-1692 |
| M058 | **SIMULATED** | Recuperare WebRTC · `messenger_rtc.dart` · `direct_call.dart` | Păstrează apelul, starea camerei și sunetul la schimbarea rețelei | Testul cu transport controlat a refăcut legătura. Pierderea în negociere a așteptat validarea | D-1571 D-1678 D-1680 D-1689 |
| M059 | **SIMULATED** | Microfon și redare audio · `call_audio_engine.dart` · `VoiceSession.kt` | Oprire reală a codării vocii, revenire după golirea tamponului | Backendul de probă a primit mute și encoderul a produs liniște | D-51 D-52 D-55 Release-2507 |
| M060 | **SIMULATED** | Fereastră flotantă și închidere · `VoiceSession.kt` · `call_overlay.dart` | Predă controlul la revenire și nu închide de două ori | Tranzițiile, notificarea veche și închiderea au trecut | D-1587 D-1588 Release-2505 Release-2508 Release-2510 |
| M061 | **BLOCKED** | Calitatea apelurilor Android · `DirectMedia.kt` · `CallAudio.kt` · `VideoCamera.kt` | Voce, cameră, schimbarea obiectivului, sincronizare și rutare căști | Lipsesc microfoanele, camerele, Bluetooth audio și două telefoane | Probă audiovizuală fizică |

## Documente, galerie și fișiere

| ID | Stare | Funcție și sursă | Rezultat așteptat | Observație și limită | Probe |
|---|---|---|---|---|---|
| M062 | **PASS** | XFTP offline în laborator · `messenger_xftp.dart` · `XftpFile.kt` | Transferă fără destinatar conectat la încărcare, verifică și apoi confirmă | 8.389.579 octeți comparați integral prin XFTP local și cifrul Kotlin. Selectorul Android este înlocuit în test | xftp.log test/simplex_test.dart XftpLoopback.java |
| M063 | **PASS** | Limita criptării XFTP · `XftpFile.kt` | Procesează în flux și păstrează SHA-256 | 999.900.000 de octeți în clar, 999.961.040 criptați, amprente egale. Probă JVM locală, fără transport la această dimensiune | max.log XftpBoundary.java |
| M064 | **PASS** | Integritate XFTP · `XftpFile.kt` | Respinge conținut corupt, trunchiat, reordonat sau cale invalidă | Verificările JVM au refuzat datele modificate | Release-2469 Release-2470 Release-2471 |
| M065 | **SIMULATED** | Fișier direct · `messenger_transfers.dart` · `FilePipe.kt` | Salvează înainte de confirmare și reia doar părțile lipsă | După întrerupere s-a completat fișierul, iar cel corupt nu a primit confirmare | D-10 D-19 D-27 D-31 D-56 D-63 |
| M066 | **SIMULATED** | Schimbare în timpul transferului · `messenger_transfers.dart` | Evită duplicarea fragmentelor și păstrează conținutul | 20 MiB, patru tranziții, 641 părți distincte și 470 reutilizate, SHA-256 identic | D-904 D-905 D-911 T-91 |
| M067 | **SIMULATED** | Transfer mare și concurență · `DirectFile.kt` · `FilePipe.kt` · `direct_document.dart` | Folosește numărători mari și anulează fără a afecta un alt transfer | Flux logic peste limita Int, fără alocarea acelui fișier. Modelul de canal a respins scrieri expirate | D-942 Release-2564 Release-2565 Release-2567 Release-2570 |
| M068 | **BLOCKED** | Stocare reală și fișiere peste 2 GB · `ChatDocuments.kt` · `PrivateMedia.kt` | Rezistă la destinație plină, provider întrerupt și fișier foarte mare | Niciun provider SAF Android și spațiu local insuficient pentru copia fizică mare | Dispozitiv de test cu stocare controlată |
| M069 | **SIMULATED** | Galerie privată · `composer_panel.dart` · `ComposerMedia.kt` | Nu încarcă miniaturi fără acord și nu trimite originalul dacă filtrarea eșuează | Probele de refuz au păstrat originalul local. EXIF din camere reale rămâne de testat | D-644 D-874 D-941 D-948 |
| M070 | **SIMULATED** | Note vocale · `conversation_view.dart` · `messenger_messages.dart` | Limitează durata și forma de undă, oprește înregistrarea o dată | Întreruperile în fundal și de apel au trecut cu recorder de test | D-538 D-539 D-605 D-606 |
| M071 | **SIMULATED** | Video primit și trimis · `chat_video.dart` | Respectă poziția, pauza, rotația și întoarcerea în aplicație | Ambele sensuri și finalizarea tardivă au trecut cu player de test | D-918 D-926 D-928 D-985 D-1002 |
| M072 | **PASS** | Copii temporare · `attachment_file_cache.dart` | Elimină doar fișierele proprii, refuză scrierile tardive | La blocare, pornire și scriere întreruptă curățarea a respectat proprietatea | D-1324 D-1325 D-1326 |

## Identitate criptografică, backup și confidențialitate

| ID | Stare | Funcție și sursă | Rezultat așteptat | Observație și limită | Probe |
|---|---|---|---|---|---|
| M073 | **PASS** | Signal și verificare identitate · `SignalCore.kt` | Conservă sesiunea, respinge mesaje alterate și semnături schimbate | Libsignal pe JVM a schimbat mesaje și a respins datele modificate | Release-2512 Release-2516 Release-2518 Release-2520 Release-2521 |
| M074 | **PASS** | Precheie postcuantică · `SignalPreKeys.kt` · `SignalCore.kt` | Consumă cheia o singură dată și leagă invitația de identitate | Cheia expirată, reutilizarea și semnătura greșită au fost respinse | Release-2524 Release-2525 Release-2528 |
| M075 | **PASS** | Ratchet și repornire · `SignalCore.kt` · `SignalFileStore.kt` | Reia sesiunea și refuză duplicate sau reveniri la starea veche | Probe cu date bidirecționale și întârziate, înainte și după reîncărcare | Release-2526 Release-2529 Release-2530 Release-2531 |
| M076 | **SIMULATED** | Cheie verde și scut · `session_key_badge.dart` · `messenger_session_upgrade.dart` | Cere dovezi locale pentru fiecare pereche și ambele sensuri | Widgetul a respins starea incompletă, inclusiv într-un grup cu 19 interlocutori. Nu evaluează legăturile dintre ei | D-806 D-812 D-813 D-833 |
| M077 | **PASS** | Stocare criptată · `database_vault.dart` · `app_database.dart` | Leagă înregistrarea de cheie și tabel | Înregistrările sintetice criptate au trecut probele de legare și indexare în memorie | D-596 D-597 Release-2552 |
| M078 | **PASS** | Jurnal de intrare · `Inbox.kt` | Reia după coadă trunchiată și înlocuire eșuată | Reîncărcarea a recuperat numai mesajele neconfirmate în ordinea testată | Release-2544 Release-2545 Release-2547 Release-2550 |
| M079 | **PASS** | Format backup · `BackupFormat.kt` | Verifică cifrul, antetul, codul și ultima secvență | Restaurarea formatului și probele negative au trecut în JVM | Release-2532 Release-2533 Release-2534 Release-2536 Release-2537 Release-2538 |
| M080 | **SIMULATED** | Rotație backup și programare · `BackupRotation.kt` · `backup_metadata.dart` | Nu șterge copia bună când scrierea e întreruptă | Providerul simulat a eșuat înainte de confirmare. Copia bună a rămas | D-273 Release-2539 |
| M081 | **SIMULATED** | Restaurare sigură · `RestorePolicy.kt` · `messenger_core.dart` | Reface sesiuni și împiedică expedierea după resetare eșuată | Politicile, reluarea jurnalului și refuzul au fost testate separat | D-1524 D-1525 Release-2554 Release-2555 Release-2556 |
| M082 | **PASS** | Protejarea codului de recuperare · `backup_card.dart` | Ascunde codul la schimbarea vizibilității și nu folosește autofill automat | Widgetul a protejat cifrele și a refuzat generarea fără blocare | D-144 D-148 D-149 |
| M083 | **BLOCKED** | Android Keystore și migrare între telefoane · `BackupEngine.kt` · `NativeStore.kt` | Export și restaurare reală cu acreditări, istoric și contacte | Fără Keystore hardware și selector de fișiere real | Două dispozitive |
| M084 | **PASS** | Protecția ferestrei și clipboardului · `WindowPrivacy.kt` | Izolează cererile simultane și nu șterge conținutul înlocuit | Politica JVM a validat suprapunerile și expirarea | Release-2467 Release-2468 |
| M085 | **SIMULATED** | Notificări și revenire · `local_notifications.dart` · `notification_open_intent.dart` | Respectă chatul vizibil, permisiunea și blocarea | În cursul verificării s-au simulat deschiderea chatului și blocarea. Previzualizarea a fost ascunsă | D-253 D-254 D-256 D-258 D-259 D-261 |
| M086 | **SIMULATED** | Confidențialitate și diagnostic · `diagnostic_log.dart` · `settings_view.dart` | Nu exportă identificatori sau adrese, aplică vizibilitatea aleasă | Implicit protejat în probă. Pauza a eliminat vizibilitatea temporară | D-799 D-800 D-801 |
| M087 | **BLOCKED** | Fundal real și baterie · `MeshService.kt` · `UpdatedReceiver.kt` | Recepție și confirmări când sistemul permite execuția | Doze, ecran blocat, repornire și închiderea de sistem nu au fost reproduse pe Android | Android standard și GrapheneOS |

## Radar, busolă, hărți și Meshtastic

| ID | Stare | Funcție și sursă | Rezultat așteptat | Observație și limită | Probe |
|---|---|---|---|---|---|
| M088 | **SIMULATED** | Radar și calibrare BLE · `bluetooth_radar.dart` · `bluetooth_references.dart` | Respinge semnalul vechi și salturile, separă profilurile | Eșantioane sintetice, calibrare și revenire la automat verificate | D-393 D-394 D-395 D-704 D-705 D-706 D-710 |
| M089 | **SIMULATED** | Poziție și acul busolei · `friend_dial.dart` · `NavigationReadings.java` | Traversează nordul pe drumul scurt și respinge pozițiile expirate | Serii numerice pe gazdă și activare GPS prin atingere | D-1471 D-1473 D-1476 Release-2451 Release-2452 Release-2454 |
| M090 | **SIMULATED** | Trimiterea unei poziții · `location_sheet.dart` · `ChatLocationPlugin.java` | Validează coordonatele și așteaptă confirmarea | La ascunderea aplicației, poziția neconfirmată a fost eliminată | D-1375 D-1376 D-1379 |
| M091 | **PASS** | Hartă offline · `offline_atlas.dart` · `radio_atlas.dart` | Încarcă harta și traseele locale, refuză datele invalide | Proiecția, trecerea meridianului de 180° și validarea GeoJSON au trecut | D-1186 D-1187 D-1188 |
| M092 | **SIMULATED** | Stații, hartă și telemetrie · `radio_atlas.dart` · `radio_survey.dart` | Oprește GPS la ascundere și elimină pozițiile dispărute | Serii simulate cu date lipsă și selecție de nod fără a cere GPS | D-662 D-673 D-1191 D-1205 D-1210 D-1249 |
| M093 | **PASS** | Interoperabilitate Meshtastic · `LoraProto.kt` · `RadioInbox.kt` | Respectă formatul oficial pentru canale, noduri, date și imagini | 23 vectori validați cu protobuf din Meshtastic 2.7.11 și inspecția DEX a pachetului | vectors.log radio-check.log |
| M094 | **SIMULATED** | Revenire radio · `LoraSession.kt` · `RadioRecovery.kt` | Previne reconectarea agresivă și invalidează încercările vechi | Stație de buclă locală, defecte de timp și schimbări simulate | Release-2697 Release-2698 Release-2701 Release-2702 Release-2704 |
| M095 | **PASS** | Istoricul radio local · `RadioHistory.kt` | Separă canalele și păstrează arhiva deteriorată | Recitirea, izolarea și refuzul suprascrierii au trecut pe JVM | Release-2664 Release-2666 Release-2667 Release-2668 |
| M096 | **SIMULATED** | Alerte radio · `RadioAlerts.kt` · `radio_alerts.dart` | Respectă intervalul peste noapte și destinația notificării | Rutarea apăsării și preferința au trecut cu date de test | D-1156 D-1157 D-1158 |
| M097 | **SIMULATED** | Imagine radio · `RadioPhotos.kt` · `radio_photo_card.dart` | Limitează rezoluția, pachetele și formatul | S-au testat codarea, formatele refuzate și cadrele oficiale | D-908 D-912 D-913 vectors.log |
| M098 | **BLOCKED** | Semnal, direcție și distanță reale · `PeerRanging.kt` · `BluetoothProximity.kt` | Calibrare pe teren la distanță măsurată, cu și fără GPS | Fără referințe fizice. RSSI singur nu oferă azimut sau distanță exactă | Două dispozitive și repere |
| M099 | **BLOCKED** | Stații radio și transmisie fizică · `LoraBle.kt` · `LoraUsb.kt` · `LoraTcp.kt` · `ChannelEditor.kt` | Configurare, alerte și livrare pe radio în limite regionale | Nu au fost emise cadre RF. Debitul, canalele, limitele regionale și duty cycle rămân nevalidate | Două stații configurate legal |

## Actualizare, compatibilitate și distribuție

| ID | Stare | Funcție și sursă | Rezultat așteptat | Observație și limită | Probe |
|---|---|---|---|---|---|
| M100 | **SIMULATED** | Actualizare în aplicație · `app_updater.dart` | Respectă opțiunea, canalul, modul offline și versiunea | Testul cu răspunsuri controlate a exclus proiecte străine, versiuni greșite și cereri dezactivate | D-228 D-233 D-238 D-241 D-244 D-245 |
| M101 | **PASS** | Surse și redirecționări APK · `ReleaseSource.java` | Acceptă numai identificatorii și destinațiile permise | Regulile Java au refuzat variantele nepermise și au verificat versiunea | Release-2706 Release-2707 Release-2708 Release-2709 |
| M102 | **PASS** | APK Release ARM64 · `android/app/build.gradle` · `AndroidManifest.xml` | Produce artefactul semnat cu identificator, certificat și biblioteci corecte | Semnătură v3, SHA-256, verificări ELF, manifest și comparație cu 103 și 104 | release.log verify.log signature.log compare104.log |
| M103 | **PASS** | APK Debug ARM64 · `android/app/build.gradle` | Include kernelul compilat și este semnat pentru depanare | Potrivire binară cu app.dill și arhivă validă după reluare | debug2.log debug-verify.log |
| M104 | **BLOCKED** | Instalare, actualizare și păstrarea datelor · `UpdateEngine.kt` · `InstallReceiver.kt` | Instalează o versiune superioară fără pierdere de date | Niciun Android conectat. Candidatul local are același versionCode ca 104, deci nu testează un upgrade de la 104 | Android 12–17 și GrapheneOS |
| M105 | **UNTESTED** | Funcționare de lungă durată · `MeshService.kt` · `MainActivity.kt` | Evaluează autonomia și consumul pe parcursul unei zile | Proba de 42 s nu oferă măsurători la 24 de ore | Telefoane cu profilare |
