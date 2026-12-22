# Auditul livrării Messenger 0.66.108

Bază de comparație [0.66.107](https://github.com/lwxifer10000/Messenger-/tree/v0.66.107). [Codul testat](https://github.com/lwxifer10000/Messenger-/tree/77fb1a9c36062e8ddec197c3f5bdea465b440fc9) include remedierile din 9b32749 și diagnosticarea din 77fb1a9. Versiunea Android este 0.66.108+6708.

## Concluzie pentru telefoanele afectate

**PARTIAL**. Simptomul raportat pe Bluetooth este compatibil cu pierderea confirmării pe sensul de întoarcere. Un destinatar poate avea mesajul în istoric în timp ce expeditorul încă îl are în coada de expediere. Același aspect la expeditor poate însemna și că textul nu a ajuns deloc. Pentru telefoanele afectate nu avem o captură simultană a ambelor stări, deci nu putem atribui tuturor incidentelor aceeași cauză.

Am identificat situații concrete care afectează selectiv conexiunile cu pierderi pe retur, clienții cu abonamente de recepție inactive, perechile cu mai multe rute și telefoanele care nu pot salva un mesaj la prima încercare. Nu avem dovezi că modelul telefonului, DNS, operatorul sau o anumită versiune Android explică incidentul. Un mesaj deja vizibil pe celălalt telefon nu necesită resetarea identității.

## Traseu și semnificația confirmărilor

1. În `lib/core/messenger_messages.dart`, trimiterea produce un identificator, o listă de destinatari și un rând local. Mesajele în așteptare se păstrează în baza criptată și sunt încărcate la pornire. `fanout` ține evidența fiecărui membru.
2. `messenger_handover.dart` folosește politica de rutare a contactului și conexiunile existente. `buildPacket` folosește sesiunea contactului. O adresă de internet disponibilă nu constituie o asociere SimpleX. Alegerea datelor mobile nu poate inventa o asociere lipsă.
3. Bluetooth transportă pachete locale. Pe contactele cu `savedV1`, un ACK de transport eliberează încercarea de transmisie. Bifa de livrare așteaptă confirmarea autentificată a stocării. Pe internet, `sndSent` ține mesajul în așteptare după acceptarea de releu. `smpReceipt` confirmă salvarea la destinatar.
4. La recepție, `messenger_contacts.dart` preia pachetul local sau intrarea deschisă de Android. Pentru SimpleX, `messenger_mobile.dart` citește paginile, iar `messenger_internet.dart` verifică asocierea, deschide pachetul și validează identitatea și conversația. `onAppMessage` salvează mesajul, actualizează conversația și poate genera o notificare. O notificare oprită sau mascată este independentă de livrare.
5. Confirmările se aplică numai destinatarului în așteptare. `messenger_reads.dart` tratează citirea separat, în funcție de consimțământ și vizibilitate. O citire autentificată poate ajunge înaintea confirmării de salvare.

## Defecte reproduse și remedieri

Fiecare caz din tabel are un test în [delivery_recovery_test.dart](test/delivery_recovery_test.dart). **FIXED** se referă strict la regresia executată. Mediul de testare pentru defectele injectate este **SIMULATED**, cu două instanțe Core și transporturi în memorie.

| ID | Cauză, fișier și scenariu | Înainte | Remediere și retestare |
|---|---|---|---|
| D1 · P1 | `messenger_saved.dart`, `messenger_contacts.dart`. Prima confirmare a salvării se pierde după ce destinatarul stochează textul. | Când se pierde o singură confirmare se retransmitea și textul. Când răspunsul era posibil numai după o interogare separată, testele BLE și L2CAP expirau. | **FIXED**. `_confirmSaved` preferă ruta directă și revalidează identitatea la reîncercare. `_withSaved` poate trimite două cereri scurte `savedCheckV1` înainte de o nouă încercare completă. Răspunsul necesită contact acceptat, identitate fixată, rută locală și rând primit, verificat pe disc. 20/20 BLE și 20/20 L2CAP, o singură trimitere a fiecărui text, zero citiri false. |
| D2 · P1 | `lib/simplex/chat.dart`, `messenger_mobile.dart`. Contact pregătit în lista locală, dar coada de primire nu este abonată. | Testul fără eveniment de rețea expira. În laboratorul nativ, contactul rămânea vizibil inclusiv în starea pending a abonamentului. | **FIXED**. `subscription` verifică asocierea și starea cozilor prin `/_info`. `_health` sondează local cel mult patru rute pe tură, la intervale de minimum 15 s. Două observații negative separate pot declanșa reconectarea. Pauza crește de la 60 s până la 16 minute plus variație aleatorie. Valorile necunoscute nu declanșează reconectarea. Un test separat confirmă limitarea și oprirea la dezactivare. |
| D3 · P1 | `messenger_mobile.dart`, `sync`. O eroare la citirea primei rute întrerupea întreaga trecere. | Mesajul rămânea blocat chiar dacă era disponibil pe a doua rută. | **FIXED**. Citirea și întârzierile după eroare sunt separate pe conexiuni. Cursorul rutei eșuate rămâne disponibil. Un mesaj salvat o singură dată pe ruta alternativă. |
| D4 · P1 | `messenger_internet.dart`, `_relayInput`. Deschiderea consumă cheia mesajului, iar scrierea în istoric poate eșua ulterior. | Rând absent după revenirea stocării. | **FIXED**. Copia intermediară autentificată este protejată de baza criptată și exclusă din backup prin `RestorePolicy`. `_loadInbox` și `_resumeInbox` reiau local, inclusiv după reconstruirea instanței Core. Ambele teste verifică rândul, confirmarea și o singură notificare. Testul de repornire a detectat și eliminat dublarea separatorului din prefixul căutării. Dacă nu se poate scrie nici copia intermediară, recuperarea depinde de expeditor. |
| D5 · P1 | `messenger_mobile.dart`, `messenger_internet.dart`. Releul acceptă trimiterea, însă destinatarul nu are rândul. Cererea veche nu putea distinge lipsa rândului de lipsa răspunsului. | Testul expira fără confirmare. | **FIXED**. Două dintre cele cinci verificări pot include o provocare de unică folosință. `smpMissingV1` validează răspunsul autentificat, destinatarul, permisiunile grupului și starea cozii. Textul păstrează ID-ul. O simplă lipsă a confirmării nu autorizează acest mecanism. Ștergerile locale individuale intră în evidența limitată a retragerilor. Un rând, o notificare și coada expeditorului golită numai după confirmare. |

Actualizează ambele telefoane pentru noile interogări. Versiunile care nu le recunosc pot folosi în continuare confirmările anterioare. Nu am schimbat algoritmii, cheile, verificările de identitate, politica TURN, limita LoRa sau opțiunile de consimțământ. Mesajele și fișierele retrase ori indisponibile după restaurare nu sunt refăcute printr-o resetare automată a sesiunii.

## Dovezi și limite de măsurare

| Mediu | Probe și rezultate | Stare |
|---|---|---|
| Flutter, `flutter test --no-pub -j 2` | 1.231 teste trecute, inclusiv grupuri, contact neacceptat, expeditor greșit, confirmare târzie, reacții, coadă după restart, permisiuni, traduceri, diagnosticare și interfață. | PASS |
| Android, `:app:testFullReleaseUnitTest --rerun` și `:app:lintFullRelease` | 268 teste JVM, 0 erori, 0 eșecuri, 0 omise. Acoperă inclusiv Signal, inbox Android, notificări și politica de restaurare. Lint are 0 erori, 62 avertismente și 3 sugestii. | PASS pentru testele JVM |
| Două instanțe Core, baze SimpleX separate, `libsimplex.so` Linux, server SMP privat | 20 schimbări de rută, câte un mesaj în fiecare direcție pe tură, 40/40 salvate, 40 confirmări de livrare și 40 de citire. Zero lipsă sau duplicate. Verificări în baza locală și în lista conversației. | PASS SMP local, SIMULATED evenimente de rețea |
| SimpleX nativ, alte teste separate | Primire după repornirea motorului offline, confirmare după revenirea expeditorului, asociere prin invitație fără rețea locală comună simulată. Cu două relee reale locale și primul proces oprit după pregătirea ambelor rute, un mesaj de control primit o singură dată pe ruta rămasă. | PASS în laborator |
| XFTP local, motor nativ și cifrul Kotlin pe JVM | 8.389.579 octeți sintetici, receptor inițial offline, fișier deschis și comparat octet cu octet. Confirmarea a urmat salvării. Selectorul Android este simulat. | PASS pentru transferul local |
| Pierdere pe sensul de retur, `test/delivery_recovery_test.dart` | 40 confirmări inițiale pierdute intenționat, 40 cereri pentru dovada salvării, 40/40 livrate, 0 pierdute, 0 duplicate. 8.371 ms pentru seria de 20 BLE și 8.407 ms pentru 20 L2CAP, inclusiv așteptările de test. | SIMULATED |
| `tool/network_handover_test.dart` | 17 trasee × 3 configurații × 20 mesaje. 1.020 trimise, 1.020 salvate în ordine, 1.020 confirmate și citite, 0 pierdute, 0 duplicate după golirea cozilor. | SIMULATED |
| `tool/reliability_soak_test.dart`, `tool/transfer_stress_test.dart`, `tool/call_video_stress_test.dart` | 84 cicluri de întrerupere în 12 s cu coada goală la final, 20.000 rânduri și 120 căutări, transfer de 20 MiB cu 641 părți unice, patru schimbări de legătură și verificare SHA-256. Împreună cu matricea, 21 teste trecute. | SIMULATED |
| Apeluri, `test/internet_calls_test.dart` | 20 recuperări media bidirecționale în aceeași sesiune simulată, 891–1.250 ms, mediană 1.073 ms. Semnalizare, mod exclusiv TURN, cameră și microfon acoperite fără captură fizică. | SIMULATED |
| `node tool/webrtc/local.cjs` | Două instanțe WebRTC locale, SDP filtrat de clasele Kotlin, trei conexiuni de date și trei media, audio și video sintetice recepționate în ambele direcții. | PASS local |

### Matricea rutelor

Fiecare caz din tabel a fost rulat cu expeditorul în mișcare, destinatarul în mișcare și ambele capete în mișcare. Testul schimbă evenimentele și disponibilitatea rutelor în memorie. Numele generațiilor de radio mobil desemnează schimbări de rețea, fără reproducerea benzii radio sau a latenței unui operator.

| Trasee | Cazuri | Mesaje verificate |
|---|---:|---:|
| Wi-Fi, Bluetooth sau ambele → mobil, mobil → Wi-Fi sau Bluetooth, Wi-Fi ↔ Bluetooth | 7 | 420 |
| Wi-Fi, Bluetooth sau mobil → offline → mobil | 3 | 180 |
| 2G → 3G, 3G → 4G, 4G → 5G, 5G → 4G | 4 | 240 |
| Wi-Fi A → B, mobil A → B, schimbări rapide | 3 | 180 |

Timpul observat de la schimbarea rutei până la livrare în simulări a fost 10–148 ms, mediană 32 ms, percentila 95 de 45 ms. Cu SMP nativ pe loopback măsurăm de la începutul tranziției până la confirmarea ambelor mesaje. Prima rulare de referință a livrat și ea 40/40 în 237–344 ms, cu mediana de 256 ms. Rularea finală în paralel cu alte teste a durat 304–2.276 ms, cu mediana de 408 ms și percentila 95 de 2.244 ms. O rulare intermediară a durat 336–623 ms. Aceste măsurători includ procesarea ambelor capete și concurența pentru resurse. Nu izolează timpul reconectării TCP/TLS și nu demonstrează o îmbunătățire a vitezei. Cele 40 de mesaje raportate pentru SMP provin doar din seria finală.

### Reproducere

- Rulează `flutter pub get --enforce-lockfile`, `flutter analyze --no-pub`, apoi `flutter test --no-pub -j 2`. Pentru defectele izolate folosește `flutter test test/delivery_recovery_test.dart test/delivery_audit_test.dart test/simplex_test.dart test/connection_diagnostics_test.dart`.
- Rulează separat `flutter test --no-pub -j 2 tool/network_handover_test.dart tool/reliability_soak_test.dart tool/transfer_stress_test.dart tool/call_video_stress_test.dart`.
- Pentru integrare, pornește servere de test izolate pe loopback. Configurează `TEST_SIMPLEX_LIB` cu biblioteca Linux compatibilă și `TEST_SMP_FILE` cu fișierul adresei private. Rulează `flutter test --no-pub test/simplex_test.dart --plain-name 'Messenger through native SimpleX'`, pe rând fără alte opțiuni, cu `TEST_HANDOVER=1`, cu `TEST_REMOTE_INVITE=1` și cu `TEST_XFTP_FILE` și `TEST_XFTP_CLASSPATH` pentru serverul XFTP și adaptorul JVM. Pentru failover folosește `TEST_SMP_SECOND` și `TEST_STOP_PRIMARY_MARKER`, oprește doar procesul temporar al primului releu când apare markerul și creează markerul cu sufixul `.stopped`. Datele de acces și fișierele temporare de laborator nu sunt distribuite.
- Testele Flutter din `test/simplex_test.dart` folosesc transportul nativ SimpleX, dar substitutul Signal de test al proiectului și stocarea locală de test. Nu am executat lanțul complet cu Android Keystore pe două telefoane.

## Verificarea pe dispozitive

**BLOCKED**. Niciun telefon conectat la ADB, niciun emulator ARM64 disponibil și nicio suită instrumentată în `androidTest` sau `integration_test`. Nu există măsurători pe versiuni Android sau producători reali în această rulare.

**UNTESTED**. Android standard și GrapheneOS, Pixel, Samsung, Xiaomi/Redmi/POCO, OnePlus/OPPO, Motorola, Huawei, ecran blocat, Doze, App Standby, schimbarea SIM, mod avion, politici de date și baterie, repornire de sistem, recepție după câteva ore, instalare peste date reale și restaurare pe alt telefon. Rămân de probat Bluetooth fizic, Wi-Fi Direct/Aware, stațiile Meshtastic și LoRa, apelurile cu microfon și cameră, rețelele operatorilor, NAT/CGNAT, IPv6, DNS privat, VPN și firewall-uri. Nu presupunem funcționarea după oprirea forțată. Serviciul Android al rețelei locale nu garantează rularea motorului Flutter SimpleX după terminarea procesului.

1. Actualizează ambele telefoane. În **Setări → Conexiuni → Rețea → Diagnosticare conexiuni**, verifică rutele și abonamentele. „Pregătit” se referă la ruta locală cunoscută de SimpleX. Un câmp necunoscut nu dovedește o conexiune activă. O pereche numai Bluetooth nu dobândește automat o rută SimpleX prin acest test.
2. Fă un test Bluetooth cu internetul oprit pe ambele telefoane și unul SimpleX cu telefoanele în rețele diferite. Verifică separat rândul în conversație, notificarea când chatul este închis, bifele de livrare înainte de deschidere și apoi citirea, dacă este permisă. Repetă cu ecranul blocat și după reconectare.
3. Dacă mesajul există la destinatar, urmărește `savedWaiters`, `localChecks`, `savedReceipts` și `pendingReceipts`. Dacă lipsește, compară `pendingSubscription`, `pageErrors`, `openErrors`, `storageErrors` și `pendingInbox`. O valoare -1 la vechime indică absența unui eveniment măsurat în sesiunea curentă. Contoarele sunt agregate, fără identificarea mesajului.
4. Verifică permisiunea de notificare, datele în fundal și restricțiile bateriei. Pe Samsung verifică lista aplicațiilor inactive, iar pe Xiaomi, Redmi, POCO și OPPO permisiunea de pornire automată. Denumirile diferă în funcție de sistem.
5. Pentru comparație folosește pictograma de copiere din **Livrare** pe fiecare telefon. Exportul voluntar include doar valori de stare predefinite, durate și contoare. Nu copiază jurnalul brut, contactele, IP-urile, conținutul, parolele, tokenurile sau cheile. Niciun raport nu pleacă automat.

## Integrare suplimentară cu libsignal

**PASS în laborator**, rulată separat cu [testul de livrare](tool/simplex/signal_delivery_test.dart) și [adaptorul JVM](tool/simplex/SignalLoopback.java) din cff63c3. Două instanțe Messenger au folosit fiecare câte un proces Java cu `SignalCore`, libsignal-client 0.108.5 și chei temporare proprii. Am eliminat prima confirmare criptată pentru fiecare dintre 20 de mesaje transmise pe legătura BLE simulată. Am verificat 20 de cereri de salvare, 20 de confirmări recuperate, nicio a doua trimitere a textului și niciun indicator de citire prematur. Apoi am mutat aceleași identități pe SimpleX nativ prin releul local. Alte 20 de mesaje, alternativ în ambele direcții, au fost decriptate, salvate, afișate în lista conversației și confirmate ca livrate și citite. Ambele cozi au rămas goale. În această serie au fost 40/40 livrări, 0 mesaje lipsă și 0 duplicate observate. Două rulări trecute, ultima în 26 s pentru întreg testul, inclusiv pornirea celor două procese.

Pentru reproducere, după compilarea claselor Kotlin, configurează `TEST_SIGNAL_CP` cu directorul adaptorului Java, clasele `fullRelease`, biblioteca Kotlin și JAR-ul libsignal-client folosit la testele JVM. Folosește Java 21 și variabilele de laborator `TEST_SIMPLEX_LIB` și `TEST_SMP_FILE` descrise anterior. Sunt necesare spațiu temporar pentru ambele biblioteci JNI extrase și permisiunea de a porni procese locale. Adaptorul este numai pentru teste, nu intră în APK.

```bash
javac -cp "$TEST_SIGNAL_CP" -d "$director_adaptor" tool/simplex/SignalLoopback.java
flutter test --no-pub tool/simplex/signal_delivery_test.dart
dart tool/simplex/integration.dart "$TEST_SIMPLEX_LIB" "$TEST_SMP_FILE"
```

Ultima comandă a verificat separat invitația, un mesaj Unicode criptat, citirea și primirea offline după oprirea expeditorului.

## Puncte de diagnostic pentru mentenanță

Referințele se raportează la codul aplicației din `77fb1a9`.

| Pas | Loc de verificare |
|---|---|
| Cerere pentru confirmarea locală și aplicarea răspunsului | `lib/core/messenger_saved.dart:42,75,114,138` și `lib/core/messenger_contacts.dart:114` |
| Observarea abonamentelor și reconectare limitată | `lib/simplex/chat.dart:172`, `lib/core/messenger_mobile.dart:369` |
| Reluare după eroarea de salvare | `lib/core/messenger_internet.dart:195,218`, `lib/core/messenger_mobile.dart:522,537` și `android/app/src/main/java/io/github/nahida4479/ripplo/data/RestorePolicy.kt:58` |
| Citire independentă pe rute și solicitarea unei copii lipsă | `lib/core/messenger_mobile.dart:1130,1531` |
| Diagnostic local | `lib/ui/views/settings_view.dart:817`, `lib/ui/components/connection_diagnostics.dart:274`, `lib/mesh/native_mesh_bridge.dart` și `bridge/RipploMeshPlugin.kt` |

Un abonament nativ eșantionat poate deveni inactiv după citire. În laborator, starea de contact pregătit a rămas neschimbată în timpul reconectării, deși abonamentul a trecut din activ în așteptare și apoi înapoi în activ. Un releu care pare activ, dar nu transmite nimic și nici nu raportează o eroare, nu poate fi identificat sigur doar pe baza tăcerii. Evităm reconectarea continuă în lipsa mesajelor.

Noul mecanism de recuperare privește mesajele eligibile care au un destinatar în așteptare. Nu poate recupera un mesaj șters definitiv din ambele telefoane, crea o rută fără asociere, deschide un pachet respins de Signal sau depăși o oprire forțată a aplicației. Persistența locală rămâne dependentă de spațiul liber. Testarea pe două instanțe folosește identificatori generați local și nicio conversație reală.

După ultima modificare a testelor, o rulare separată de 82 de teste pentru confirmări, SimpleX, diagnosticare, traduceri și istoric a trecut integral. La proba cu 20.000 de rânduri criptate, decriptarea simultană a fost limitată la 128 de operații. Rezultatele acestei reluări nu se adună la cele 1.231 de teste ale suitei principale.

### Reproductibilitatea pachetului

Cele două compilări ARM64 independente pe GitHub au produs același SHA-256 înainte de semnare, `f74ba6afc5c44b6cc67d61733de016b47a7f05c0112e3599f86436fe93d875ae`. Cele 548 de fișiere ale pachetului nesemnat au conținut identic în APK-ul semnat. Cele trei intrări suplimentare din META-INF sunt cele de semnare.

Comparația suplimentară cu 0.66.107 a semnalat diferențe binare în trei biblioteci native auxiliare, pe lângă codul Dart și Android modificat. La `libopus.so` și `libdartjni.so` diferă numai cei 20 de octeți ai identificatorului GNU de compilare. Biblioteca de scanare `libfzx.so` din flutter_zxing 4.0.0 a fost compilată cu Clang 18.0.4 în Actions, față de 19.0.1 local în pachetul anterior. Cele 13 simboluri exportate coincid și lista bibliotecilor necesare este aceeași. Dependențele blocate nu s-au schimbat. Verificarea binară nu înlocuiește proba camerei pe telefon. Bibliotecile SimpleX și libsignal sunt identice cu cele publicate anterior.

## Compilare și distribuție

- **PASS**. Flutter a acceptat dependențele blocate în mod offline și analiza statică nu a găsit probleme. Toate testele enumerate au trecut la retestare. Prima rulare de dezvoltare detectase inclusiv inventarul incomplet al celor șapte traduceri noi. Aceste chei sunt acum verificate individual în ambele limbi.
- **BLOCKED** local la `assembleFullRelease`. Discul s-a umplut la extragerea arhivei libsignal. Am verificat și eliberat numai copiile intermediare din extragerea eșuată. Testele Gradle și lint au rulat local.
- **PASS**. [Compilarea ARM64 și testele JVM](https://github.com/lwxifer10000/Messenger-/actions/runs/50417884667) au trecut pe GitHub Actions. [Compilarea cu artefact](https://github.com/lwxifer10000/Messenger-/actions/runs/50419155981) a adăugat doar pasul de păstrare a APK-ului nesemnat pe ramura temporară. Aplicația este identică la nivel de surse. Ulterior s-au adăugat doar testul de integrare libsignal, adaptorul JVM și documentația.
- Arhiva Actions și APK-ul nesemnat au fost verificate față de sumele publicate de CI. Am semnat local, fără a trimite cheia către Actions. `tool/verify_signed_update.py` a comparat pachetul cu APK-ul semnat 0.66.107. Identificatorul este `org.meshchat.messenger`, codul crește de la 6707 la 6708, certificatul și permisiunile rămân aceleași. Arhitectura este exclusiv ARM64. Verificarea include alinierea la 16 KiB, fișierele ELF, biblioteca SimpleX și integritatea ZIP.
- **0.66.108** · [GitHub Release](https://github.com/lwxifer10000/Messenger-/releases/tag/v0.66.108) · [APK ARM64](https://github.com/lwxifer10000/Messenger-/releases/download/v0.66.108/Messenger-v0.66.108-arm64-v8a.apk) · [SHA-256](https://github.com/lwxifer10000/Messenger-/releases/download/v0.66.108/SHA256SUMS-0.66.108.txt)
- SHA-256 APK semnat `d26cab4dfeaec244f1fe32ae9f3e60815a5a7c30ed95b7aeaebb370319c5701d`
- **UNTESTED** pe telefon. Instalarea și continuitatea istoricului pe dispozitivele afectate trebuie confirmate. Nu se solicită dezinstalare, resetarea contului sau a contactelor.

## Etapa Ultra · pornire de la d5b8c5c

Aceste rezultate sunt pentru ramura de verificare. Versiunea instalabilă 0.66.108 din secțiunea anterioară nu conține modificările următoare.

| ID | Severitate și reproducere | Modificare | Verificare și limită |
|---|---|---|---|
| U-D01 | P1. Pachetul ajunge la destinatar, dar ACK-ul transportului și primul savedV1 se pierd. Înainte de 749e78a, testul expira pe BLE și L2CAP după ce rândul exista deja la receptor | messenger_core.dart:1600 distinge timeout-ul de un refuz. messenger_handover.dart:145 cere confirmare pentru o încercare directă eligibilă. messenger_saved.dart:114 verifică politica locală înainte și după criptare | FIXED în testul controlat. Un răspuns autentificat savedV1 permite încheierea încercării. Simpla confirmare a transportului nu înlocuiește dovada pentru acest flux. Durata reală depinde de timeout-ul configurat și de disponibilitatea căii inverse |
| U-D02 | P2. Trei eșecuri consecutive la scrierea mesajului A și unul la B. B aștepta termenul lui A deși era eligibil mai devreme. Înainte, testul expira | messenger_mobile.dart:535–566 păstrează termenul pe ceasul monoton, reprogramează la un termen mai apropiat și păstrează backoff-ul individual | FIXED cu injecție de defect. B se salvează înaintea noii încercări a lui A. Ambele au o singură notificare și un singur rând |
| U-D03 | P2. Mesaj salvat, scrierea cozii smpReceipts refuzată. Înainte, aplicația pornea expedierea din finally fără jurnal persistent. A fost observată starea delivered. Mesajul era salvat, însă confirmarea putea fi pierdută la oprirea procesului | messenger_mobile.dart:1732 elimină doar rezervarea volatilă corespunzătoare, propagă eroarea și lasă inboxul criptat să reîncerce | FIXED în testul cu scriere refuzată de două ori. Nu se expediază înainte de jurnalizare, iar după recuperare se golește intrarea din inbox fără duplicare |
| U-P01 | Protecție nouă. Linkurile acceptate de parser nu aveau avertizare pentru combinațiile de indicii din test | e716f9b, link_guard.dart, chat_links.dart și privacy_prompt.dart. Inspecție locală înainte de deschidere și de previzualizare, destinație afișată fără parametri, avertizare EN/RO | PARTIAL pentru Threat Guard. Cinci categorii testate, două cazuri normale și un test de anulare a previzualizării automate. Nu se evaluează reputația online |

Aceste defecte sunt cauze reproductibile. Fără un jurnal al ambelor telefoane în timpul incidentului nu putem atribui fiecare reclamație unei singure cauze. Nu s-au resetat identități, chei sau contacte.

### Rezultate locale

- Flutter 3.50.1, pachete din cache cu lockfile impus. Formatarea fișierelor modificate și analiza au trecut. Rularea din Europe/Bucharest a produs 41 diferențe de imagini de referință. O altă rulare a epuizat spațiul temporar pe disc. Cu Europe/Warsaw, conform README, și spațiu temporar separat, au trecut 1.235 teste înainte de filtrul de linkuri și 1.237 după el. Au fost adăugate explicit cele șase traduceri în verificarea cheilor. Nicio imagine de referință modificată.
- test/delivery_recovery_test.dart, 20 mesaje pe combinație, BLE și L2CAP, pierderea savedV1 cu sau fără pierderea ACK. În total 80 confirmări recuperate, 80 expedieri originale, 80 interogări, zero pierderi și zero dubluri în memorie. Timpii celor patru loturi la ultima rulare au fost 8216, 8287, 10227 și 10340 ms. Temporizatoarele testului sunt scurtate.
- tool/simplex/signal_delivery_test.dart, două identități JVM cu SignalCore și libsignal-client 0.108.5. 40 mesaje pe BLE simulat, inclusiv 20 pierderi duble, apoi 20 mesaje bidirecționale prin SimpleX nativ și SMP privat. 60/60 salvate, fără dubluri observate, cozi goale la final. Procedura cu TEST_SIGNAL_CP din acest document rămâne aplicabilă.
- test/simplex_test.dart rulat separat cu serviciile private SMP/XFTP. Au trecut invitația, transferul, oprirea releului principal în configurația cu două relee și schimbarea rețelei. La 20 de tranziții injectate s-au înregistrat 40 mesaje unice, 40 confirmări de livrare și 40 de citire. Interval pe rundă 255–425 ms, mediană 333 ms. Măsurarea include livrarea în laborator, nu o reconectare celulară reală.
- 21 teste în tool/network_handover_test.dart, reliability_soak_test.dart, transfer_stress_test.dart și call_video_stress_test.dart. 84 cicluri în 12027 ms cu coada goală. Transferul simulat a verificat SHA-256 pentru 20.971.520 octeți în 641 fragmente unice, cu patru schimbări de conexiune. Două teste suplimentare de istoric au procesat 20.000 de rânduri cu maximum 128 pe pagină.
- WebRTC cu două instanțe locale, prin node tool/webrtc/local.cjs --hd și filtrul Kotlin SessionFilter. Cadre audio și video sintetice decodate în ambele sensuri, 1280 × 720, 60 cadre/s măsurate local timp de cinci secunde pe caz. Separat, modelul Flutter pentru 20 recuperări media a măsurat 717–1428 ms, mediană 1065 ms. Nu este o măsurare pe telefon sau prin TURN public.
- 51 teste JUnit pe clase Kotlin fullRelease locale preexistente pentru backup, rotație, restaurare, handover și Signal. 9 teste Python pentru SQLite, inventar și verificarea artefactelor. Nu s-a efectuat restaurare între telefoane.

### Matricea tranzițiilor simulate

Fiecare linie reunește 20 repetări pentru expeditor, 20 pentru destinatar și 20 pentru ambii. Se verifică salvarea, livrarea, citirea și drenarea cozii. Etichetele 2G–5G modelează schimbarea generației de rețea raportate aplicației, fără a modela propagarea radio, NAT, capacitatea operatorului sau viteza reală.

| Tranziție | Salvate / livrate / citite | Durată min / mediană / max în ms |
|---|---|---|
| wifi -> mobile | 60 / 60 / 60 | 21 / 33 / 50 |
| bt -> mobile | 60 / 60 / 60 | 21 / 32 / 37 |
| wifi+bt -> mobile | 60 / 60 / 60 | 32 / 33 / 49 |
| mobile -> wifi | 60 / 60 / 60 | 32 / 33 / 46 |
| mobile -> bt | 60 / 60 / 60 | 21 / 23.5 / 154 |
| wifi -> bt | 60 / 60 / 60 | 21 / 23 / 172 |
| bt -> wifi | 60 / 60 / 60 | 21 / 33 / 45 |
| wifi -> offline-mobile | 60 / 60 / 60 | 10 / 21 / 49 |
| bt -> offline-mobile | 60 / 60 / 60 | 10 / 21 / 44 |
| mobile -> offline-mobile | 60 / 60 / 60 | 10 / 21 / 72 |
| 2G -> 3G | 60 / 60 / 60 | 21 / 32 / 44 |
| 3G -> 4G | 60 / 60 / 60 | 28 / 33 / 46 |
| 4G -> 5G | 60 / 60 / 60 | 32 / 34 / 46 |
| 5G -> 4G | 60 / 60 / 60 | 21 / 32 / 45 |
| wifiA -> wifiB | 60 / 60 / 60 | 32 / 33 / 44 |
| mobileA -> mobileB | 60 / 60 / 60 | 32 / 32.5 / 45 |
| wifi -> burst | 60 / 60 / 60 | 21 / 32 / 35 |

### Verificare extinsă

- Repetare cu MESSENGER_SOAK_SECONDS=240 în tool/reliability_soak_test.dart. 1.674 cicluri alternative de întrerupere și recuperare în 240.067 ms, zero mesaje rămase în cozi. Fiecare mesaj a fost verificat prin ID la destinatar. Testul a lucrat pe date sintetice cu rute simulate.
- Experiment separat de compatibilitate JVM. JAR 0.108.5 verificat față de tool/native/dependencies.sha256. JAR 0.110.0 obținut din depozitul Maven oficial Signal și verificat cu SHA-256 publicat de acesta, 00dfa25701212d82dae1e9f42341a856190d9316e36433124dcacedfe28854e8. SignalCoreTest și SignalPostQuantumTest au trecut toate cele 20 de teste cu JAR-ul candidat. Într-o copie temporară a testului signal_delivery_test.dart, numai classpath-ul pentru procesul Java numit two a folosit 0.110.0 în loc de 0.108.5. Aceleași verificări au trecut pentru cele 40 mesaje locale și 20 prin SMP. Identitățile au fost create în laborator. Nu se certifică migrarea unei sesiuni existente sau ABI Android. Fișierele Gradle au rămas neschimbate.
- [Compilarea corecției de livrare](https://github.com/lwxifer10000/Messenger-/actions/runs/50922744690) și [compilarea cu filtrul local](https://github.com/lwxifer10000/Messenger-/actions/runs/50923747555) au trecut pe GitHub Actions, inclusiv testele JVM fullRelease. În a doua rulare Maven Central a răspuns inițial cu HTTP 429. Relansarea a trecut fără schimbarea surselor. APK-ul nesemnat din a doua rulare are SHA-256 901a0dac40216d0a5cddb19874a2cc995ba49a5de425b2330685ae28d8f60b8c. Acesta nu este un hash de actualizare. Local, wrapperul Gradle nu a putut descărca distribuția, iar SDK-ul Android restaurat era incomplet.
- BLOCKED pentru validarea fizică. Fără dispozitive Android sau GrapheneOS, adb ori /dev/kvm. Sunt restante BLE și L2CAP reale, Doze, USB/SAF și Keystore, repornire, actualizare cu istoric, schimbarea SIM/operator și NAT, apeluri cu cameră și microfon, TURN extern și Meshtastic. Nu este publicată o nouă versiune.

### Rezultatul final al verificării automate

[GitHub Actions, e244eeb](https://github.com/lwxifer10000/Messenger-/actions/runs/50929317951) a trecut analiza Flutter, 1.237 teste din suita principală, 23 teste separate de stres și istoric și 9 teste Python. Aceste rulări repetă verificările locale. Rezultatele nu se adună ca teste distincte.

Pe runnerul Ubuntu, 22 de comparații vizuale au eșuat. Instalarea explicită a fontului Noto Mono a redus numărul la 10. Opt imagini Chats difereau cu 11–21 pixeli și două Meshtastic cu câte un pixel. Am fixat mediul CI la o imagine Debian 13 identificată prin digest, am înregistrat directorul exact al SDK-ului Flutter și am instalat utilitarele LLVM. Comparațiile stricte au trecut fără modificarea imaginilor de referință. Diferența exactă dintre bibliotecile de randare nu a fost izolată. GitHub a avertizat și asupra versiunii Node declarate de acțiunea checkout, executată efectiv cu Node 24.

Pentru lansare rămân aplicabile [testele pe dispozitive](docs/ULTRA_DEVICE_MATRIX.md) și matricea Ultra. Sursele aplicației și dependențele din build-ul ARM64 464ed96 nu s-au schimbat pe parcursul ajustărilor CI.

## După 0.66.109 · continuitatea recepției SimpleX

Ramura ultra/receipt-recovery. Testele folosesc identități de laborator. Rezultatele de mai jos nu identifică modelul de telefon sau cauza unui incident din teren.

| ID | Reproducere pe logica anterioară | Corecție și probă |
|---|---|---|
| U-D04 · P2 | Fără flux nativ, changed() întoarce false sau aruncă o excepție. În ambele cazuri expira așteptarea de 4,5 s cu revizuirea completă setată la 60 s | MobileFallback.sync verifică inboxul și independent de evenimente. _drainActivity limitează reîncercările eșuate cu întârzieri de 1–32 s plus maximum 25% variație. Ambele scenarii SIMULATED au confirmat salvarea și o singură notificare |
| U-D05 · P1 | Eroarea fluxului de activitate ajungea netratată în zona Dart și listenerul rămânea activ | _listen renunță la fluxul defect și continuă prin verificări periodice. SIMULATED în fundal, inclusiv dezactivare. Contorul wakeErrors însumează erorile celor două surse, fără identificatori sau detalii de conținut |
| U-D06 · P1 | Prima scriere kv după decriptare eșuează. Recitirea unei înregistrări inexistente nu poate reconstitui textul. Cu verificarea expeditorului amânată la 60 s, testul expira după 3,5 s | _relayInput reîncearcă o dată scrierea pe aceeași cheie după reverificarea contactului. SIMULATED cu o eroare și cu stocare indisponibilă persistent. În al doilea caz nu apare livrare și următorul mesaj poate fi primit după eliberarea spațiului |
| U-D07 · P1 | Dacă ambele scrieri eșuează, o sarcină de recitire în memorie putea bloca răspunsul la verificarea autentificată. Recuperarea a depășit 9 s cu intervalele accelerate din test | La smpReceiptCheck se verifică existența jurnalului și a mesajului în baza locală. SIMULATED cu refacerea mesajului pe același ID și, separat, cu o copie în jurnal care suprimă retransmiterea redundantă |

Reproducere cu `flutter test --no-pub test/delivery_recovery_test.dart test/simplex_test.dart`. Verificarea la 2 s în prim-plan și 4 s în fundal este o condiție inspectată la sincronizare. Nu garantează un termen de livrare în Doze, în lipsa conexiunii sau cu procesul oprit. Dacă stocarea rămâne indisponibilă și expeditorul nu mai are originalul, aplicația nu poate garanta recuperarea. Nu s-au modificat schema, identitățile, primitivele criptografice sau formatul mesajelor.

### Retestare după U-D04–U-D07

- Analiză Flutter fără probleme. 268 de teste Flutter și de stres au trecut în rularea combinată, plus 9 teste Python. Comanda Flutter a fost `flutter test --no-pub -j 3 -r expanded test/{delivery*,simplex*,*handover*,internet*,*call*}_test.dart tool/{network_handover,reliability_soak,transfer_stress,call_video_stress,history_stress}_test.dart` în Bash.
- SIMULATED pentru 17 tranziții × 3 configurații de capete × 20 repetări. 1.020 salvări, 1.020 confirmări de livrare și 1.020 citiri. Timpul măsurat în simulare a fost de 10–229 ms, mediană 32 ms. Nu este o măsurătoare a rețelelor operatorilor.
- În tool/simplex/signal_delivery_test.dart au trecut 40 livrări locale pe BLE simulat, inclusiv 20 cu pierdere dublă, apoi 20 mesaje bidirecționale cu citire pe releu SMP local, două instanțe SimpleX native și doi participanți libsignal JVM. Primul apel de scriere a jurnalului a eșuat controlat la fiecare capăt. Testul verifică câte o eroare injectată, un singur rând pentru fiecare text și cozi finale goale. Stocarea a fost în memorie, comutarea la date mobile simulată.

### Probă diferențială cu SimpleX nativ și SMP local

`tool/simplex/inbox_wakeup_test.dart` folosește doi clienți SimpleX nativi și un releu privat local. Adaptorul de test suprimă semnalul de activitate și simulează apoi erori la citirea evenimentelor. Stocarea, identitatea din fixture și trecerea în fundal sunt simulate. Nu se folosește niciun serviciu public. Pentru a izola verificarea periodică, testul mărește intervalele de revizuire și de cerere a confirmării la 60 s. Aceste intervale nu sunt valorile implicite ale aplicației.

1. Pornește un SMP de laborator pe 127.0.0.1. Configurează TEST_SIMPLEX_LIB și TEST_SMP_FILE ca în secțiunea despre integrare, fără TEST_SMP_SECOND și TEST_XFTP_FILE.
2. Rulează `flutter test --no-pub -r expanded tool/simplex/inbox_wakeup_test.dart`. Fiecare rulare creează baze SimpleX separate în directorul temporar.
3. Pentru comparație, pune numai acest test în aceeași cale într-o copie separată a surselor v0.66.109 și repetă comanda.

Pe v0.66.109 am observat TimeoutException la așteptarea livrării, cu prag de 18 s pe lot. Pe codul 3ddfe9f, patru rulări consecutive au trecut, fiecare în aproximativ 8 s pentru testul complet. Fiecare rulare a verificat zece texte cu notificări pierdute și zece cu erori de citire în fundal simulat. În total 80/80 salvate și confirmate, un singur rând pentru fiecare text și cozi finale goale. Durata testului nu reprezintă latența individuală. Aceste verificări nu dovedesc livrarea în Doze.

În probe separate au trecut și următoarele verificări.

- SimpleX nativ pe SMP local cu 20 de tranziții simulate de rețea, 40 texte distincte, 40 confirmări de livrare și 40 de citire. Perechile de mesaje s-au livrat în 201–288 ms în laborator.
- Oprirea primului din două relee locale, asocierea prin invitație la distanță și XFTP offline cu verificarea conținutului la destinație, adaptor JVM pentru criptarea fișierului și selector Android simulat.
- 20 de teste Flutter pentru copii de siguranță, restaurare, ordinea scrierilor și politica apelurilor restaurate. Furnizorul de documente și Android Keystore necesită validare pe dispozitiv.
