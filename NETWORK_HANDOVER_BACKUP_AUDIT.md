# Messenger 0.66.104+6704 · Schimbarea rețelei, apeluri și copii

Baza locală este 9422807, cu cele cinci corecții precedente peste 0a16ba8, HEAD public verificat. Ramura de lucru este repair-network-backup-104. Versiunea, pachetul și cheia rămân neschimbate.

## Rezultat final în mediul disponibil

**PARTIAL pentru validarea pe telefoane.** Nu s-a schimbat versiunea și nu s-a publicat nimic. Ambele APK-uri ARM64 sunt verificate local. Cele 1.209 teste din rularea finală Flutter au trecut în 3 min 29 s (suite.log, flutter test --no-pub -j 3 -r expanded), inclusiv toate testele întrerupte anterior. Au trecut și cele 26 de teste separate, cele 268 de teste JVM în fiecare variantă și cele nouă teste Python. Aceste cifre reprezintă execuții, nu funcționalități unice.

**Rezultate la retestare.** În recheck/smp-switch.log cele 40 de texte au primit ambele tipuri de confirmări. Al doilea test WebRTC, wrtc2.log, a măsurat 212–890 ms audio și 373–1.009 ms video între decodări la înlocuirea canalelor locale cu surse sintetice. Mediane 337 și 467,5 ms. În simularea Managerului de apeluri din suita finală, 20 de reluări au durat 703–1.459 ms. Nu sunt estimări pentru un operator mobil.

## Jurnal inițial
- PASS · Rezolvarea offline a dependențelor cu lockfile impus.
- BLOCKED · ADB fără telefon, fără KVM sau AVD. Fără Logcat de pe cele două dispozitive, nu se poate determina care incident a avut loc acolo.
- PARTIAL · Am urmărit NetworkCallback → networkRoute → MobileFallback → SimpleX și confirmarea după salvare. Investigarea include cursa în timpul signalOpen și încărcările blocate pe o singură rută.
- PARTIAL · Semnalizarea acceptării poate pierde oferta dacă legătura nu este disponibilă. Se verifică păstrarea stării în timpul unei negocieri.
- PARTIAL · Alegerea folderului nu declanșează prima copie. Exportul manual nu recitește fișierul. Se investighează consistența citirii și restaurarea.

## Reproduceri înainte de intervenție
- FAIL · Testele izolate în red.log, 6 eșecuri din 6. După deschidere și căderea conexiunii, rândul recepționat lipsește. O trimitere sndNew nu se recuperează în 2,6 s la termenul de test de 240 ms. Un rebind refuzat declanșează 9 încercări în 950 ms cu intervalul de test de 120 ms.
- FAIL · Acceptarea unui apel în golul fără rețea nu pornește ICE după revenire. Alegerea folderului nu creează fișier. Răspunsul simulat ok=false, size=0 anunță succes.
- După corecții, net1.log acoperă 44 teste SimpleX și rtc1.log cuprinde 89 teste de apel și recuperare. Simulările includ acceptarea offline, schimbarea în timpul ICE și verificarea fluxurilor cu date de test. Nu sunt teste de modem.
- Prima verificare JVM Release plus lint reușită. Fluxul BackupArchive a comparat SHA-256 pe conținut pentru 0 și 3.000 de mesaje, contacte, grup, setări și atașament. Probele native SimpleX în laborator local pentru invitație, absență și XFTP au trecut.

## Trecerea de stres
- FAIL → FIXED în laborator pentru resetări SMP în rafală. În smp-slow.log runda 18/20 expiră după 15 s. Creșterea observată a ajuns la 14.068 ms în runda 16. Fiecare eveniment declanșa și /reconnect. Am păstrat raportarea stării și am grupat resetările explicite într-o fereastră de 5 s cu o ultimă reconectare. În smp-switch.log ultima probă a terminat toate cele 20 de runde, 40 texte salvate și 40 confirmări de livrare și citire. Mesajele inițiale de asociere hi și hello se verifică separat în istoricul final. Acesta este un test al motorului real pe loopback cu evenimente Android injectate, stocare în memorie și Signal de test.
- SIMULATED · Schimbarea spre BLE când un singur telefon pierde internetul a arătat și un timeout al confirmărilor de citire. Am adăugat prioritate pentru ruta locală directă la citiri și solicitare locală autentificată pentru un mesaj încă absent când destinatarul e offline. Matricea repetată include revenirea SMP.
- PASS în laborator · 20 înlocuiri WebRTC cu media sintetică decodificată în ambele direcții. În wrtc.log intervalele locale sunt 211–471 ms audio și 415–581 ms video. SIMULATED · rtc20.log 899–1.199 ms până la reluarea datelor prin legăturile aplicației simulate.

## Trecerea de regresie
- FIXED · În lib/core/messenger_rtc.dart, _receive verifica disponibilitatea socketului chiar și la primirea unui end deja deschis și autentificat. Testul „handover after opening a remote end stops ringing even offline” expiră în end-red.log, apoi trece în end-green.log după verificarea identității asociate și a politicii independent de ruta curentă. Verificarea sesiunii, a orei și a ID-ului rămâne obligatorie. Trimiterea necesită în continuare o rută.
- FAIL la prima rulare · 1.207 teste Flutter reușite din 1.208 înainte de extinderea verificării traducerilor. Inventarul fix de traduceri a dat eroare la adăugarea a 8 mesaje noi. test/i18n_test.dart verifică și prezența și traducerea fiecăruia. Rerularea separată a trecut. O altă rulare întreruptă de epuizarea discului la compilarea Debug a fost reluată complet. Prima asamblare Release și verificările au trecut înaintea ultimei corecții RTC. Am refăcut ambele variante pentru codul final.
- PASS · test_history_sql.py execută pe SQLite local instrucțiunile din NativeStore. A doua conexiune WAL poate modifica un BLOB și adăuga un mesaj în timpul citirii fără a amesteca versiunile. Am testat și blocarea scriitorului în tranzacția IMMEDIATE, reluarea după commit și rollback la întreruperea înlocuirii. PRAGMA integrity_check = ok. Nu exercită SQLiteOpenHelper pe Android.

## Mesaj și rețea

- În bridge/DefaultRouteWatch.kt, Android semnala doar schimbarea de rețea sau capabilități. Acum urmărește și schimbarea rutei, adresei, DNS și blocarea accesului, inclusiv pe același handle. Recitește starea curentă după 180 ms, fără amânări nelimitate. Adresele rămân pe telefon. Fără bindProcessToNetwork și fără solicitarea unei a doua rețele.
- Core.sendText → persistarea mesajului și a cozii → _sendSavedText → _routeMessage → _post → Signal → SimpleX. Pentru perechi autorizate, motorul preferă SMP. O rută indisponibilă permite livrarea locală conform politicii. În lib/core/messenger_mobile.dart, sync recitește lista conexiunilor native după schimbare. Un slot absent nu devine utilizabil pe baza validării Android. Clientul folosește un ceas monoton și pauze între 500 ms și aproximativ 40 s cu variație aleatorie la eșec. Generația nouă poate trezi coada. Reconfirmarea nu dovedește că serverul este accesibil.
- Pe o singură rută, un upload început înainte de schimbare putea aștepta termenul obișnuit de 120 s. _review oferă o singură reîncercare accelerată per destinatar la sndNew sau sndError, după fereastra smpHandoff. Nu retrimite astfel un sndSent, sndRcvd sau un rezultat necunoscut. Păstrează ID-ul aplicației și coada persistentă. Pot exista mai multe pachete pe fir. Deduplicarea vizează mesajul vizibil.
- La destinație, packets → _relayInput → signalOpen → verificarea cheii și a contactului → processOpened → citire din DB → _ack. Înainte, schimbarea rețelei după decriptare putea arunca mesajul după consumarea cheii Signal. Acum salvarea continuă după verificarea identității, a consimțământului și a sesiunii locale. Confirmarea durabilă poate aștepta revenirea. Acceptarea la releu rămâne distinctă de livrare. readV1 cere opțiunea activă și vizibilitatea mesajului.
- În messenger_contacts.dart și messenger_mobile.dart, telefonul fără internet poate răspunde la smpLocalCheck cu smpLocalNeeded pentru o înregistrare absentă. Expeditorul deservește doar o solicitare autentificată per verificare pentru același contact, mesaj direct încă în coadă și legătură locală activă. Nu este suficient un ACK de rețea. Clienții anteriori pot ignora cererea și aștepta SMP. În messenger_reads.dart, confirmarea încearcă legătura directă când există. Trimiterea respectă opțiunile pentru proximitate, rutare și citire.
- Un contact creat local necesită încă schimbul smpRoute sau invitația SimpleX autentificată și autorizarea ambelor capete. Dacă nu s-a stabilit o rută înainte de separare și nu mai există niciun canal autentificat, simpla conexiune la internet nu permite construirea unei rute. Nu am adăugat ocoliri sau relee alternative.

## Apeluri

În messenger_rtc.dart, _post putea raporta reușita chiar dacă ruta se schimba înaintea trimiterii. Se confirmă doar introducerea efectivă în client. La acceptare, _negotiate așteaptă cel mult 12 s în limita termenului existent, verifică sesiunea și revizia, închide legătura veche și regenerează o dată SDP nesemnalizat dacă generația s-a schimbat. Pentru un apel activ se păstrează recuperarea prin înlocuirea controlată a legăturii și renegocierea ICE cu revizii, nu se apelează restartIce pe același obiect. Nu se înlocuiește canalul pe care circulă media doar fiindcă s-a schimbat rețeaua. Semnalizarea folosește Signal peste SMP. Politicile TURN/TLS și acordul pentru trecerea de la Wi-Fi rămân valabile. Modul exclusiv TURN nu activează conectare directă. Bluetooth pentru text nu garantează suport media.

| Probă | Stare | Ce demonstrează |
|---|---|---|
| Acceptarea fără rețea, schimbarea în timpul ICE, închidere după decriptare | FIXED | Teste Dart de stare și semnalizare, fără telefon |
| 20 recuperări consecutive ale unui apel | SIMULATED | Același ID, o singură sonerie, audio pe ambele sensuri, cadre video criptate trimise bilateral, o singură pornire a camerelor, conexiunile vechi închise |
| Wi-Fi local către internet, acord refuzat, microfon oprit, cameră oprită, TURN exclusiv | SIMULATED | internet_calls_test.dart, inclusiv pierdere simultană și semnalizare întârziată |
| WebRTC local și STUN local | PASS | local.cjs și filtrul SDP pe JVM. Trafic de control și media sintetică recepționate în ambele sensuri, 21 perechi succesive, 40 intervale per tip. Mediana 368 ms audio și 513 ms video |
| Apel Android complet pe două telefoane, schimbare dispozitiv audio, căști, cameră frontală/spate, TURN/TLS extern | BLOCKED | Fără pereche de dispozitive și fără releu TURN de test configurat. Nicio măsurare fizică a continuității |

## Matricea mesajelor

SIMULATED pentru fiecare rând. tool/network_handover_test.dart folosește trei perechi independente și câte 20 de tranziții consecutive pe pereche. În ordine, se mută expeditorul, destinatarul, apoi ambele capete. Testul verifică ID-ul salvat, golirea cozii, ordinea, citirea explicită și absența duplicatelor, inclusiv după revenirea la SMP. Pentru offline, mesajul pornește în pauza de rețea. Timpul măsurat pornește la activarea destinației și se încheie la confirmare. Temporizările sunt accelerate. Generațiile mobile sunt evenimente de rută, fără emulare de bandă, latență sau semnal RF.

| Tranziție | Expeditor / destinatar / ambele | Min / mediană / max în ms | Pierdute / duplicate |
|---|---|---|---|
| Wi-Fi → date | 20 / 20 / 20 | 21 / 33 / 166 | 0 / 0 |
| BLE → date | 20 / 20 / 20 | 21 / 32 / 206 | 0 / 0 |
| Wi-Fi+BLE → date | 20 / 20 / 20 | 21 / 32 / 165 | 0 / 0 |
| date → Wi-Fi | 20 / 20 / 20 | 32 / 33 / 93 | 0 / 0 |
| date → BLE | 20 / 20 / 20 | 21 / 31 / 199 | 0 / 0 |
| Wi-Fi → BLE | 20 / 20 / 20 | 21 / 26 / 251 | 0 / 0 |
| BLE → Wi-Fi | 20 / 20 / 20 | 23 / 39.5 / 221 | 0 / 0 |
| Wi-Fi → offline → date | 20 / 20 / 20 | 10 / 22 / 37 | 0 / 0 |
| BLE → offline → date | 20 / 20 / 20 | 10 / 23.5 / 103 | 0 / 0 |
| date → offline → date | 20 / 20 / 20 | 10 / 23 / 89 | 0 / 0 |
| 2G → 3G | 20 / 20 / 20 | 32 / 49 / 88 | 0 / 0 |
| 3G → 4G | 20 / 20 / 20 | 36 / 55 / 111 | 0 / 0 |
| 4G → 5G | 20 / 20 / 20 | 32 / 53 / 184 | 0 / 0 |
| 5G → 4G | 20 / 20 / 20 | 26 / 46.5 / 116 | 0 / 0 |
| Wi-FiA → Wi-FiB | 20 / 20 / 20 | 32 / 48 / 77 | 0 / 0 |
| dateA → dateB | 20 / 20 / 20 | 31 / 35 / 68 | 0 / 0 |
| Wi-Fi → schimbări rapide | 20 / 20 / 20 | 21 / 33 / 76 | 0 / 0 |

Rezumat mat3.log, 1.020 mesaje cu 0 pierdute și 0 duplicate observate. Mediana 34 ms și P95 115 ms sunt măsurători ale simulării. În proba separată cu SMP nativ pe loopback timpul de la eveniment până la ambele confirmări de livrare a fost 255–2.195 ms, mediana 291,5 ms. Nu este măsurarea duratei unei schimbări de rețea la operator.

| Dimensiune suplimentară | Stare | Acoperire |
|---|---|---|
| Expeditor, destinatar și schimbare simultană | SIMULATED | Fiecare tranziție de mai sus, toate cu verificarea livrării și a citirii |
| Coada la pierderea rețelei și revenire | SIMULATED | Cele trei variante prin offline și încă 81 de cicluri în 12,1 s. La final, coadă goală |
| Indisponibilitate SMP, ACK pierdut, rută secundară, client oprit, opt-out și oră dată înapoi | SIMULATED | Mailbox, DualMailbox și _Unavailable în simplex_test.dart. Nu s-au întrerupt servere publice |
| Fișier prin patru schimbări locale | SIMULATED | transfer_stress_test, 20.971.520 octeți, 641 părți distincte, 470 reutilizate. SHA-256 d55e576ec0af25bda24ba6edb25b9a17631b592342205a861c30baeb3df9ea76 |
| Invitație, revenire online, XFTP | PASS în laborator | Motor SimpleX Linux, servere private SMP și XFTP, două baze native distincte. Mesageria folosește instanțe Core de test, fără Android |
| Arhivă locală cu 20.000 mesaje | PASS în laborator | 120 accesări, maximum 80 rânduri în fereastră, 3.157 ms în proba mat3 |
| Apeluri, transferuri și indicatori pentru fiecare combinație din tabel | PARTIAL | Subseturile descrise separat. Nu s-a rulat produsul cartezian cu toate tipurile de media |
| Restricții de date, schimbare SIM, rețele diferite, CGNAT, IP/DNS, mobil slab, latență și pierderi radio, server TURN indisponibil | UNTESTED pe rețele reale | Nu există dovezi că DNS, NAT, serviciile Android sau o anumită generație mobilă au cauzat incidentul raportat |
| Fundal, ecran blocat, Doze, GrapheneOS și Android standard | BLOCKED pe telefon | Există teste ale notificărilor interne și revenirii, fără modem, Android activ sau Logcat de la incident |

## Copii de siguranță și restaurare

1. În backup_card.dart, _folder salva permisiunea. Reluarea activității putea avea loc înainte de finalizarea salvării și nu exista o cerere explicită pentru prima copie. Acum selectarea lansează o cerere cu verificarea termenului zilnic în interiorul operației serializate. În backup_metadata.dart, succesul cere ok și o dimensiune pozitivă. Cardul arată scrierea, apoi verificarea și eventualele erori, în română sau engleză. Nu estimează procente.
2. În RipploMeshPlugin.kt, exportul separat prin ACTION_CREATE_DOCUMENT recitește URI-ul final și verifică SHA-256 înainte să raporteze succes. Pentru folderul ales prin SAF, aplicația scrie o destinație temporară și încearcă redenumirea. În lipsa suportului folosește o copie într-un document unic. Ștergerea copiei precedente este condiționată de verificare și publicarea metadatelor. O copie individuală aleasă de utilizator poate rămâne incompletă după o eroare a furnizorului. Nu este declarată validă și nu este ștearsă automat.
3. NativeStore.forEachRow folosește o singură tranzacție SQLite. Pe API 35+ este read-only. Pe 31–34, fluxul criptat trece printr-un fișier privat cu numele eliminat imediat după deschiderea descriptorilor. Tranzacția se termină înainte de copierea către furnizor. Aceasta poate necesita spațiu local suplimentar și poate întârzia scrierile în timpul pregătirii. Tranzacția descrie rândurile deja confirmate în SQLite. Nu extinde atomicitatea asupra unor operații logice cu mai multe scrieri independente.
4. BackupArchive.write, BackupFormat.Writer și RestorePolicy verifică identitatea și datele înainte de înlocuire. Un eșec la sursă nu mai finalizează criptografic un prefix incomplet. Rămâne formatul v1, codul de 30 cifre, PBKDF2-HMAC-SHA256 cu 600.000 de iterații pentru copiile noi și AES-GCM în cadre autentificate. Un rând este încă materializat în memorie, cu limita de format de 256 MiB pe înregistrare. Sunt eligibile atașamentele stocate în baza de date. Nu s-au adăugat fișiere externe, fișiere mari originale XFTP sau parole TURN în arhivă.
5. BackupEngine.stage verifică într-o bază de pregătire. Shared.installRestore, RestorePolicy.finish și markerul needsSessionReset coordonează înlocuirea tranzacțională și recuperarea. Exportul și instalarea restaurării sunt serializate. Dosarul anterior nu mai este refolosit automat la schimbarea identității. După restaurare trebuie ales din nou. Se păstrează identitatea eligibilă, fără chei Keystore de pe alt telefon sau sesiuni ratchet active. Resetarea unei sesiuni eșuate blochează sigilarea până la reconstrucție. Asocierile locale SMP nu sunt portabile. Restabilirea uneia poate necesita un nou schimb autorizat. Apelurile configurate anterior rămân dezactivate până la reconfigurare.

| Scenariu | Stare | Dovadă și limită |
|---|---|---|
| Activare, confirmarea codului, folder și export explicit | FIXED în widget | backup_card_test.dart, inclusiv refuzul succesului pentru un răspuns incomplet. Bridge simulat |
| Fără conversații și cu 3.000 mesaje, contact, grup, setări, atașament 6 MiB + 19 octeți | PASS pe JVM | BackupArchiveTest folosește serializerul de producție și cititorul v1. Compară identitatea, cheia bazei și hash-ul fiecărui rând eligibil decriptat, cu excluderile de confidențialitate |
| Cod incorect, arhivă alterată, trunchiată sau cu cadre reordonate, identitate amestecată, citire fără progres | PASS pe JVM | BackupFormatTest, BackupArchiveTest, RestorePolicyTest |
| Eroare la sursă, întrerupere export, eșec la citirea sau înregistrarea copiei noi | PASS pe JVM | BackupArchiveTest, BackupRotationTest. Nicio retragere a ultimei copii verificate la un eșec de validare |
| Mesaj primit în timpul citirii, BLOB modificat, restaurare întreruptă | PARTIAL | SQLite WAL pe gazdă și scenarii de jurnal JVM. Interfața Android și căderea procesului pe dispozitiv nu au fost exercitate |
| Fără internet | PASS pentru format | Testul JVM nu folosește internet. Un provider cloud poate necesita rețea |
| Wi-Fi, date mobile, în apel, memorie insuficientă, document anulat, permisiuni refuzate, provider fără rename | BLOCKED pe Android | Ramuri de eroare și verificarea copiei în cod. Fără furnizor de documente Android real |
| Același telefon, telefon diferit, reinstalare, actualizare, restaurare repetată, fișier vechi de utilizator | UNTESTED integral | Compatibilitate cu formatul v1 la nivel de codec. Nu am deschis arhive personale |
| Reluarea mesageriei după restaurare | PARTIAL | RestorePolicyTest cu libsignal verifică o sesiune nouă și schimb de mesaje. privacy_restore_test verifică refuzul trimiterii când resetarea eșuează |
| Apeluri audio/video și fișiere după restaurare | BLOCKED integral | rtc_restore_policy_test verifică politica de conexiune, fără un apel sau transfer fizic după restaurare |

## Reproducere, construcție și continuitate

- Codul de rețea este în commitul 6778b15, apelurile în fd82a02, iar backup-ul în 9eb25ea. Corecțiile anterioare de pe ramura locală au rămas incluse. Identificatorul este org.meshchat.messenger, versiunea 0.66.104+6704, minSdk 31, targetSdk 36, ARM64.
- PASS · flutter pub get --offline --enforce-lockfile, dart format --output=none --set-exit-if-changed pentru cele 15 fișiere Dart modificate și flutter analyze --no-pub fără probleme. Cele nouă teste Python trec cu python3 -B -m unittest discover -s tool -p 'test_*.py'.
- PASS · flutter test --no-pub -j 1 -r expanded tool/network_handover_test.dart test/i18n_test.dart tool/transfer_stress_test.dart tool/reliability_soak_test.dart, 26 de teste în mat3.log. Testele de stres sunt separate de suita standard.
- PASS · Din android, Gradle 9.5.0 cu JDK 21, --offline --console=plain -Ptarget-platform=android-arm64. Pentru Release s-au rulat :app:testFullReleaseUnitTest :app:lintFullRelease :app:assembleFullRelease, pentru Debug :app:testFullDebugUnitTest :app:assembleFullDebug. În jvm.tsv sunt 268 teste pe variantă, zero eșecuri, erori sau omisiuni. Sunt aceleași scenarii. Lint a raportat 0 erori, 62 avertismente și 3 sugestii. Rămân de urmărit migrarea pluginului Kotlin și opțiunile Gradle depreciate.
- PASS · Release recompilat după corecția RTC, semnat local cu cheia de test existentă. tool/verify_signed_update.py a verificat semnatarul față de 0.66.103, permisiunile, manifestul, DEX, integritatea ZIP, ELF ARM64, alinierea 16 KiB și hash-ul SimpleX. Verificarea separată față de 0.66.104 public confirmă același certificat, pachet, permisiuni și versionCode. Nu este o versiune superioară pentru actualizarea automată. SHA-256 APK 9b939c0d1b40a16443791490ef7d77d4fa63caaf030e28c7fa62fe94eb9b28ca.
- PASS · Debug, tool/verify_debug_apk.py a verificat semnătura și egalitatea cu app.dill de 125.218.936 octeți. Certificatul standard Debug este diferit de certificatul Release. SHA-256 APK d1dc3ea0dd9341a1cda0ad5c8d2bdcef53a1619dad16947ecc756e514e835b95.
- PASS · Pentru SMP nativ se folosește flutter test --no-pub -r expanded test/simplex_test.dart --plain-name 'Messenger through native SimpleX' cu TEST_SIMPLEX_LIB și TEST_SMP_FILE indicând biblioteca Linux și adresa unui server de test pe loopback. Se repetă separat cu TEST_HANDOVER=1, TEST_REMOTE_INVITE=1 sau TEST_XFTP_FILE și TEST_XFTP_CLASSPATH pentru XftpLoopback. În recheck/ toate patru au trecut. Rerularea a măsurat 319–2.225 ms, mediana 447 ms pentru 20 perechi de livrări, 0 mesaje pierdute sau duplicate observate. Nu se includ adrese, chei sau baze private.
- BLOCKED · adb devices nu a listat dispozitive, fără AVD, KVM sau surse de teste instrumentate Android în proiect. Compilarea și verificarea statică a APK-urilor nu acoperă instalarea, pornirea, Keystore, providerul de documente, senzorii, execuția în fundal sau Logcat. Cauzele demonstrate sunt defecte reproductibile în cod. Nu se poate identifica de la distanță care dintre ele a apărut pe telefoanele raportate.
- Mediul a epuizat spațiul la prima asamblare Debug. Cinci teste Flutter dintr-o rulare intermediară au întâmpinat ENOSPC. Am separat fișierele temporare între disc și memoria partajată, am îndepărtat copii regenerabile Gradle și am deduplicat pe disc aproximativ 549 MiB din APK și ZIP publicate anterior, între Messenger-downloads și shared. Copiile identice verificate prin SHA-256 au acum legături fizice. O modificare în loc a unui astfel de fișier afectează ambele căi. Conținutul publicat și căile au rămas intacte. Nu s-a făcut push, tag sau release.

### Validare necesară pe telefoane

Testați pe două dispozitive de laborator cu identități de test, versiunea Release și asociere SMP confirmată. Pentru fiecare rând și fiecare capăt, înregistrați separat ora la schimbarea rețelei, acceptarea la releu, rândul vizibil după repornire și citirea. Verificați apelurile în ambele sensuri, inclusiv anularea în timpul comutării, cu microfonul și camera oprite, căști și TURN exclusiv. Repetați cu ecran blocat și Doze. Pentru restaurare folosiți profiluri izolate, verificați SHA-256 al exportului și comparați identitatea, numărul și conținutul mesajelor și atașamentelor înainte și după. Restaurarea confirmată înlocuiește profilul curent. Nu folosiți un profil real ca destinație de test.

## Continuitate după import · ultra/restore-continuity

| ID | Înainte | Modificare | Verificare |
|---|---|---|---|
| U-B01 | Un link de unică folosință putea redeveni disponibil dintr-o copie veche. O scriere întreruptă la grup putea lăsa migrarea fără marcaj de reluare. | 15fa092 mută curățarea acțiunilor istorice înainte de ștergerea marcajului în messenger_core.dart. | FIXED în Core. Testele inițiale au reprodus tokenul păstrat și marcajul absent. |
| U-B02 | Primul ecran de import nu solicita protecția folosită în Setări. | 9a2610d introduce RecoveryWindow comun. Cod mascat, golire la trecerea în fundal, blocare la refuzul protecției. | SIMULATED cu widgeturi și punte de test, inclusiv suprapunerea ecranelor. |
| U-B03 | Fără motor nativ, datele vechi de transport puteau fi omise la curățare dacă ajungeau în baza importată. Android filtrează deja arhivele curente. | c7e58c5 separă curățarea de disponibilitatea SimpleX și WebRTC. | SIMULATED cu date reziduale în memorie. |
| U-B04 | Trebuie diferențiate repornirea obișnuită și recuperarea unui istoric. | Test de regresie cu doi clienți SimpleX nativi și refuz temporar al confirmării. | PARTIAL pe Linux. |

Rulare locală cu `flutter test --no-pub test/restore_continuity_test.dart test/components/backup_card_test.dart test/views/onboarding_recovery_test.dart`. Cele 12 cazuri din restore_continuity includ repornire, import pe motor nou și pe aceeași instanță, apoi întreruperi la mesaj, link, contact, citiri, grup, apeluri, confirmări, asociere și marcaj. După două deschideri verificăm contactul, membrii, mesajul restant păstrat pentru retrimitere manuală, contorul și ID-ul necitit. Importul este simulat în stocarea de test.

Pentru proba nativă, porniți un releu SMP izolat pe 127.0.0.1. Configurați TEST_SMP_FILE cu calea fișierului care conține adresa SMP locală și TEST_SIMPLEX_LIB cu biblioteca Linux compatibilă, inclusiv dependențele în LD_LIBRARY_PATH. Rulați `flutter test --no-pub -r expanded tool/simplex/receipt_restart_test.dart`. Primirea este verificată în depozitul destinatarului înaintea opririi Core. La repornire se verifică livrarea prin SMP și golirea cozii. La importul simulat se verifică păstrarea mesajului necitit fără redeschiderea rutei importate. Clientul nativ rămâne în proces. Mesh și stocarea locală sunt de test.

BLOCKED pe dispozitive. Mai trebuie verificate SAF, Android Keystore, capturile în aplicații recente, oprirea procesului Android, migrarea între două telefoane, reasocierea și traficul ulterior, inclusiv apelurile pe Android și GrapheneOS. Aceste rezultate nu stabilesc cauza incidentelor Bluetooth de pe telefoanele utilizatorilor.

În testele finale încercăm și folosirea invitației vechi, apoi generăm una nouă și verificăm consumarea ei după redeschidere. Cele trei fișiere Flutter de mai sus au trecut împreună 22 de teste. Proba SMP a trecut de trei ori consecutiv, fiecare rulare cu câte un mesaj pentru fiecare scenariu. Toate cele șase mesaje au fost găsite după redeschidere. Trei confirmări recuperate la repornire, trei rute de import rămase închise. Nu am măsurat latența pe rețele mobile sau numărul de duplicate în această probă.
