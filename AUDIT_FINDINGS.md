# Constatări pentru Messenger 0.66.104

Fișierele Android de mai jos sunt relative la android/app/src/main/java/io/github/nahida4479/ripplo/. Liniile sunt din candidatul local 6704. Scenariile de telefon rămân de confirmat pe dispozitive. Pentru fișele marcate „inspecție”, comportamentul anterior rezultă din citirea codului.

## MSG-104-01 · P1 · Confirmarea de livrare

În lib/core/messenger_mobile.dart la 615, 949–985 și 1262–1301, o dată de încărcare în viitor invalida așteptarea confirmării la întoarcerea ceasului. Testul „clock rollback” din test/simplex_test.dart a eșuat inițial. După mutarea înapoi a ceasului, aplicația recalculează termenele, păstrează starea încărcării și cere dovada salvării. Continuă procesarea confirmărilor acumulate. Testul trece fără retransmiterea textului în acest scenariu. Starea de citire rămâne separată. Rezolvat în simulare. Livrarea depinde în continuare de ambele procese și de rețea.

## HIST-104-02 · P2/P3 · Navigare și scrieri simultane

În lib/data/app_database.dart la 317–383 și lib/data/history_cursor.dart la 107–190, pagina nativă de 128 era urmată de acumularea întregii conversații în Dart. O modificare în timpul citirii putea lăsa un rând vechi. Testul cu citirea suspendată, înlocuire, inserare și ștergere a detectat și o inversare a mesajelor cu aceeași oră în prima implementare. Indexul temporar reconciliază scrierile confirmate și păstrează ordinea. În lib/core/messenger_messages.dart la 1340–1410, pagina activă include 80 de mesaje de bază plus dependențe și operații în curs. La închidere se eliberează indexul și rândurile inactive. Testele history_window_test.dart trec. Prima deschidere citește istoricul integral în loturi. Mărimea indexului rămâne proporțională cu numărul de rânduri. Operațiile globale pot încă materializa toate mesajele.

## UI-104-03 · P1 · Mesaj nou invizibil în timpul navigării

În lib/ui/views/conversation_view.dart la 687, 743 și 866, după o încărcare integrală, filtrul primei implementări din 6704 ascundea mesajul p170. Testul widget din test/chat_visibility_test.dart a reprodus lipsa. Folosim poziția inserării în index, ignorăm paginile abandonate și revenim la capăt după trimitere. Testul trece cu 170 de rânduri inițiale, salturi în ambele sensuri, sosire, trimitere și închidere. Navigarea folosește butoane între pagini. Căutarea rămâne disponibilă în tot istoricul.

## PWR-104-04 · P3 · Activitate fără trafic

Inspecție în lib/core/messenger_mobile.dart la 420–448, 548 și 854. Se menținea un control periodic inclusiv fără rută. Acum temporizatorul se oprește fără internet eligibil. Cu ascultător nativ activ și cozi inactive, intervalul implicit crește de la 1 la 2 secunde în prim-plan și de la 2 la 4 secunde în fundal. Evenimentele native trezesc sincronizarea. Testele pentru eveniment pierdut, revenire și fundal din simplex_test.dart trec. Efectul asupra bateriei rămâne nemăsurat pe telefon.

## BK-104-05 · P1 · Integritatea copiei și restaurarea după întrerupere

Inspecție în bridge/RipploMeshPlugin.kt la 1531, 1758 și 1841, data/BackupRotation.kt la 10, data/BackupEngine.kt la 65 și 175, data/RestorePolicy.kt la 38 și mesh/Shared.kt la 30–84. Ștergerea vechii copii înainte de înlocuire putea pierde ultima arhivă validă. Codul pentru salvările următoare era preluat după schimbarea identității, cu erorile ignorate. Acum copiile automate se recitesc în flux, se verifică prin SHA-256 și se înregistrează înaintea retragerii copiei anterioare gestionate. Restaurarea autentifică în zona temporară inclusiv datele interne și leagă mesajele de conversații. Jurnalul include secretul învelit cu Android Keystore și se închide după preluarea codului. BackupRotationTest și RestorePolicyTest trec cu redenumire refuzată, trunchiere, identificator schimbat, scriere eșuată și reluare în timpul adoptării. Un furnizor de fișiere poate lăsa o copie suplimentară. Copiile manuale sau cele vechi fără marcaj de proprietate nu sunt rotite automat. Furnizorul real, Keystore și oprirea procesului pe Android rămân de testat.

## RTC-104-06 · P1 · Prima cerere de reconectare pierdută

În lib/core/messenger_rtc.dart la 238–256, pierderea primei cereri după schimbarea rețelei producea expirarea testului „lost initial ICE repair request” din test/internet_calls_test.dart. Acum se repetă aceeași revizie de cel mult două ori, după intervale de 2 și 4 secunde, fără invitație nouă. Testul trece. Politicile TURN și stările microfonului și camerei au teste separate. Nu se garantează o tranziție fără întreruperi media.

## AND-104-07 · P2/P4 · Android 12 și versiuni ulterioare

Inspecție în calls/Ringer.kt, calls/CallAudio.kt, MainActivity.kt, platform/AppLock.kt, transport/ și AndroidManifest.xml. Ramurile pentru versiuni sub API 31 îngreunau verificarea. O oprire deja extrasă din coada principală putea opri soneria apelului următor. Temporizatorul verifică acum dacă încă aparține apelului activ. Restaurarea modului audio nu depinde de succesul resetării rutei. S-au păstrat verificările de hardware și permisiuni. Testele JVM și Lint verifică implementarea la nivel de surse. Sunt necesare probe cu apeluri succesive, blocare și rutare audio reală.

## UPD-104-08 · P1 · Originea și versiunea actualizării

Inspecție în update/ReleaseSource.java la 38–57 și update/UpdateEngine.kt la 196–274. Redirecționările erau automate și versiunea internă putea diferi de etichetă. Acum sunt acceptate maximum trei redirecționări HTTPS către destinații aprobate pentru APK. Verificarea versiunii completează validarea pachetului, semnatarului, codului crescător și digestului. ReleaseSourceTest trece pentru versiuni incompatibile și destinații respinse. SEC-01 rămâne deschis pentru cheia de test înaintea distribuției de producție. Niciun flux public de actualizare nu a fost modificat pe server.

## BLD-104-09 · P1 · Verificarea APK-ului Debug

În timpul acestei compilări, partajarea fizică a trei copii temporare ale kernelului a făcut ca o scriere să trunchieze toate copiile. Gradle a reușit, dar kernel_blob.bin era gol. Am respins pachetul, separat fișierele și recompilat din surse. tool/verify_debug_apk.py verifică semnătura, ABI, integritatea ZIP și amprenta kernelului față de app.dill. Ambele teste din tool/test_verify_debug_apk.py trec, inclusiv cazurile cu date lipsă, goale sau diferite. Controlul a trecut pe APK-ul Debug final. Release utilizează cod AOT separat, verificat în libapp.so. Pornirea pe telefon necesită dispozitiv.

---

## Arhivă până la 0.66.103 inclusiv

# Constatări

**Stare la 0.66.103**. ENV-01 este rezolvat pentru compilarea ambelor variante. PERF-01 are acum și paginare pe Android. SEC-01 rămâne deschis pentru producție. Primele fișe descriu baza 0.66.102. Rezultatele noi urmează după constatarea inițială ENV-01.

## Constatări inițiale · 0.66.102

## STO-01 · P1 · lib/data/app_database.dart 163–189, 307 · remediat
Două scrieri criptate pe aceeași cheie sau o ștergere se puteau finaliza invers. Cu prima operație suspendată, contactul șters revenea, setarea veche suprascria cea nouă și close se termina prea devreme. Am ordonat operațiile pe perechea colecție–cheie și aștept scrierile active la închidere. Testele 1–3 din test/storage_order_test.dart au eșuat înainte și trecut după. Nu oferă tranzacții între colecții sau între procese.

## STO-02 · P2 · lib/data/app_database.dart 137–151 · remediat
În FileRawStore, eșecul scrierii temporare invalida toate instantaneele viitoare. Testul 4 blochează calea temporară, apoi o eliberează. Înainte a doua salvare eșua, acum redeschiderea confirmă valoarea nouă. Eroarea primei operații se propagă. Se aplică adaptorului de fișiere, Android utilizează NativeRawStore.

## BLD-01 · P2 · tool/native/fetch.sh 19–28, dependencies.sha256, compile.sh 42 · remediat
Pe bază, fetch urmat de compile cu resursele APK 6702 eșua la livekit.org.webrtc. AAR-ul WebRTC conține un classes.jar gol. Scriptul extrage acum libs/shadow-all.jar după verificarea SHA-256 pentru android-prefixed 150.7871.10 (comparat cu Maven și WEBRTC-LICENSES.txt). A doua eroare din DirectIpcTest a cerut flutter.jar în classpath-ul JVM. Retestare cu scripturile proiectului, DEX și 243/243 teste JVM. Acest DEX al aplicației nu include automat bibliotecile terțe.

## RTC-01 · P1 · lib/simplex/rtc.dart 52 · remediat
Un profil inconsistent mode=auto/direct cu relayOnly=true putea fi interpretat ca direct. Un indicator STUN cu tip greșit activa valoarea implicită. Sunt respinse valorile contradictorii sau de tip greșit. Restaurarea tratează o configurație invalidă drept dezactivată. Lipsa câmpurilor opționale din înregistrările vechi rămâne permisă. Două eșecuri înainte, apoi test/rtc_restore_policy_test.dart, rtc_settings_test și internet_calls_test 47/47. Este o probă de decodare locală, fără dovada unui incident în trafic real.

## MSG-01 · P1 · lib/core/messenger_saved.dart 42, messenger_contacts.dart 102, messenger_internet.dart 63 · remediat
După expirarea așteptării în memorie, răspunsul autentificat nu mai modifica mesajul. Blocarea răspunsului până la out_of_range lăsa mesajul în coadă. Acum confirmarea textului actualizează doar destinatarii restanți pentru ID-ul respectiv, persistă și nu indică citire. Proba late saved ACK din delivery_audit_test.dart a eșuat înainte și trecut după. Nu promite recuperarea dacă nu ajunge niciun răspuns.

## PRV-01 · P1 · lib/core/messenger_saved.dart 48 · remediat
La refolosirea unui link consumat, un expeditor necunoscut primea automat confirmarea salvării. Aplic acum regula de consimțământ și verific contactul din nou după criptare. Proba unredeemed stranger a observat o confirmare înainte și zero după. ACK-ul de transport și observabilitatea traficului la nivel radio rămân separate.

## CRY-01 · P2 · lib/crypto/call_frame_encryption.dart 34, 59 · remediat
Validarea rolului era asimetrică. Citirea reducea roluri în afara domeniului la un octet, iar scrierea accepta ID-uri de apel cu lungime greșită. Testele frame_bounds_test.dart resping rolurile în afara intervalului 0–255 și ID-urile care nu au 8 octeți. 2 eșecuri înainte, 2 treceri după. Nu am identificat apelant legitim care să necesite parametrii invalizi. Primitivele, cheile, formatul și algoritmul pentru nonce-uri valide au rămas neschimbate.

## PERF-01 · P3 · lib/data/app_database.dart 302 · remediat parțial
Db.msgs programa întreaga conversație într-un Future.wait. tool/history_stress_test.dart generează 20.000 de rânduri criptate cu același timp la fiecare două rânduri. Înainte 20.000 de operații în zbor, 157.585.408 B creștere RSS eșantionată, 1.141 ms. După loturi de 128 cu cedare între loturi, 128, 25.534.464 B, 630 ms. Ordinea și numărul coincid. O execuție pe Linux în memorie, fără garanție de timp pe Android. Lista criptată și rezultatul sunt încă integrale. Paginarea necesită și modificarea punții native.

## UPD-01 · P2 · lib/data/github_api_cache.dart 52, 77–108 · remediat
După mutarea ceasului înapoi cu o oră, chiar verificarea manuală cu maxAge=0 returna date vechi. O valoare nerealistă sau infinită salvată pentru limitarea cererilor împiedica accesul la actualizări. Cer revalidarea marcajelor din viitor, accept numai amânări finite de cel mult o zi și tratez absența stocării opționale. Două eșecuri reproduse, apoi trei probe noi inclusiv storage indisponibil și 35/35 pentru cache și updater. Limitarea normală GitHub rămâne activă.

## BLD-02 · P2 · tool/native/compile.sh 47 · remediat
Descoperirea exclusivă a claselor Kotlin omitea NavigationReadingsTest.java. Am adăugat compilarea surselor de test Java și descoperirea ambelor extensii. Pe aceeași bază JUnit a trecut de la 243 la 248 de teste. Cele cinci teste noi în execuție verifică logica senzorilor pe JVM, fără dispozitiv fizic.

## UI-01 · P4 · tool/preview_chat_video_test.dart 23, 68 · remediat
Scenariul vechi cerea afișarea ambelor coperți chiar cu confirmarea activă implicit. Comportamentul aplicației era corect. Am adăugat o aserțiune pentru zero cereri în starea protejată. Apoi activez explicit consimțământul pentru previzualizări automate în ambele stări ale fixture-ului. Aceleași aserțiuni pentru ambii furnizori și titluri trec. Testul restabilește setarea globală, folosește doar resurse locale.

## DOC-01 · P3 · README.md 1–13, 51 · remediat
Pagina principală și instrucțiunile trimiteau la 0.66.99. Am actualizat destinațiile curente, păstrând documentația istorică. Am verificat că adresa publică este cea a pachetului de bază 6702. Nicio promisiune de instalare a modificărilor locale din acel link.

## SEC-01 · P1 înainte de producție · android/app/build.gradle 52–70 și update/UpdateEngine.kt 236 · risc deschis
Compararea cu apksigner verify --verbose --print-certs a pachetului public și a celui de laborator indică același semnatar Messenger Local Test, amprentă SHA-256 9fec8def5509917e6a1abb0a018e56691df9f3e034ae832ffd2204306fb532d6. Numele de test nu dovedește o compromitere. Gestionarea și exclusivitatea accesului la cheia de distribuție nu pot fi atestate din repository. Înainte și după, certificatul și versiunea rămân identice conform cerinței. Măsurile propuse și proba de migrare autorizată sunt în SECURITY_REPORT.md. Nu am inițiat o rotație.

## ENV-01 · P2 · android/app/build.gradle 22, android/gradle/wrapper/gradle-wrapper.properties 3–8 · blocat în 0.66.102, rezolvat în 0.66.103
Compilările flutter build apk --flavor full --target-platform android-arm64 --no-pub cu --debug și --release cer SDK Android absent. Verificarea Gradle :app:testFullReleaseUnitTest s-a blocat inițial la distribuție, ulterior la pluginul Kotlin DSL după recuperarea distribuției verificate. Testele independente și recompilarea AOT descrise în TEST_MATRIX.md reduc incertitudinea, însă integrarea completă a pachetului rămâne de repetat cu SDK 36, NDK și depozitele de dependențe accesibile.

## ENV-01 · rezultat 0.66.103

După instalarea SDK 36, JDK 21 complet, NDK r28c și CMake, configurarea accesului la depozitele Maven și remedierea BLD-103-01/02, Gradle a produs ambele APK-uri și a rulat ambele suite JVM. Lipsa spațiului a impus reluări incrementale. Gradle 9.5.0 a fost lansat direct din distribuția verificată. Nu am probat scriptul monolitic într-un al doilea mediu curat.

## PERF-01 · 0.66.103 · P3 · paginare Android implementată
În 0.66.102, lib/data/app_database.dart:305 limita decriptările, dar transfera încă o listă completă de rânduri Base64. NativeStore.kt:160 și RipploMeshPlugin.kt:1402 oferă acum pagini la cererea explicită a clientului. HistoryPage.kt:5 limitează o pagină la 128 de rânduri și 1 MiB de valori criptate, cu o excepție pentru un singur rând mai mare. Interogarea continuă după cheia opacă stabilă. O înlocuire a rândului nu schimbă cheia, spre deosebire de rowid. Nu există cursor SQLite deschis între apeluri.

Înainte, test/history_pages_test.dart găsea un rezultat parțial în toate cele patru cazuri. După, lib/mesh/native_mesh_bridge.dart:1026 verifică formatul și progresul cursorului. Flutter decriptează fiecare pagină înainte să ceară alta și păstrează la egalitate ordinea după cheia logică de pe Android. Un eșec oprește citirea. Lista finală a mesajelor decriptate rămâne integrală în memorie. Paginile sunt citiri succesive, fără un instantaneu izolat față de inserările și ștergerile concurente. Nu este o listă virtualizată de la un capăt la celălalt.

## QA-103-01 · P3 · tool/preview_*test.dart și tool/preview_output.dart:4 · ieșiri izolate
Rularea flutter test tool/*test.dart suprascria 16 imagini istorice din docs/. Am mutat destinația implicită în build/previews. Variabila MESSENGER_PREVIEW_DIR permite alegerea explicită a directorului. Verificarea de regresie compară docs/ cu starea Git după suita de teste. Nu am înlocuit imaginile de referință.

## QA-103-02 · P4 · lib/, test/, lib/ui/components/chat_tools.dart:13 · remediat
Controlul de stil inițial identifica 52 de fișiere. După formatare am adăugat acoladele semnalate de analizor, am folosit valoarea condițională pentru cursor și am separat expresia Unicode pentru emoji în componente denumite. Același comportament pentru tastatură este verificat în test/proximity_test.dart. Verificarea repetată indică zero fișiere pentru reformatare și zero diagnostice. Revizia de stil este separată în Git.

## BLD-103-01 · P1 · android/app/build.gradle:34–55, android/build.gradle:16–21 · remediat
Cu NDK instalat pentru ARM64, compilarea solicita și armeabi-v7a prin valorile implicite Flutter și prin proiectele JNI și Opus. Am setat explicit ABI-ul suportat de motorul SimpleX și am exclus din împachetare arhitecturile străine și biblioteca de test Signal. Ambele assembleFull au trecut. aapt2 confirmă arm64-v8a. Compatibilitatea dispozitivelor de 32 de biți nu face parte din pachet.

## BLD-103-02 · P2 · android/app/build.gradle:84–90, 118 · remediat
Pe AGP 9.3.1, testFullReleaseUnitTest lipsea. După activare, 43 de teste eșuau cu metode JSON care întorceau null din stuburile Android. Am adăugat org.json numai în testRuntimeOnly. Ambele suite Gradle trec 251/251, fără teste omise. Graful Release nu conține org.json:json. Testarea JVM nu acoperă comportamentul frameworkului instalat pe telefon.

## DEP-103-01 · P2 · android/app/build.gradle:106 · remediat în graful Release
Graful inițial selecta com.google.guava:guava:33.5.0-android. OSV a semnalat GHSA-xxph-c9ww-hj94. Am introdus o constrângere de versiune pentru o dependență deja tranzitivă. Gradle selectează acum 33.7.2-android. Am verificat rezoluția, OSV, ambele compilări și testele. Nu am stabilit că aplicația transmitea date neautentificate către deserializarea Java vizată.

## DEP-103-02 · P3 · android/app/build.gradle:118 · remediat înaintea distribuției
Candidatul intermediar pentru testele JVM folosea org.json:json:20250517. OSV a raportat GHSA-ghc9-756g-vrcv. Am selectat 20260719 și am repetat suitele JVM și verificarea OSV. Biblioteca rămâne exclusiv în mediu de test. Această actualizare nu modifică implementarea JSON a sistemului Android.

## UPD-103-01 · P2 · tool/verify_signed_update.py:28–101, tool/release_inventory.py:28 · verificare de distribuție adăugată
Controlul local inițial inventaria declarațiile, fără graful efectiv sau o verificare comună a pachetului semnat față de cel anterior. Scriptul nou compară semnătura, pachetul, versionCode, versiunea din surse, permisiunile, arhitectura și SimpleX. Verifică și alinierea fiecărui segment ELF încărcabil. Versiunile egale sunt refuzate. Un octet schimbat într-o copie temporară a invalidat semnătura v3. Testele Python resping și datele ELF invalide și grafurile Gradle incomplete. APK-ul de referință trebuie obținut dintr-o sursă de încredere. Rotația unei chei necesită o procedură separată.

## AND-103-01 · P1 · callbackuri și permisiuni Android · corectat, de probat pe telefon
La prima rulare lintFullRelease a indicat 63 de puncte MissingPermission, între care BleTransport.kt:520–708, BluetoothProximity.kt:76–179, LoraBle.kt:67–189, LoraScan.kt:79–133, WifiDirectTransport.kt:122/156, Notifier.kt:150 și CallAudio.kt:286 în codul inițial. Accesul putea fi retras între pornire și callback. Unele locuri aveau deja capturi generale, altele executau operații direct. Am adăugat verificări sau tratare explicită, închidere la inițializare GATT nereușită și verificarea permisiunii la redeschiderea microfonului. Nu se solicită automat acces nou. Lint nu mai raportează erori de permisiuni. Verificarea de regresie în tool/verify_android.sh include acum lintFullRelease. Revocarea pe telefon în timpul apelului sau al scanării rămâne netestată.

## AND-103-02 · P3 · AndroidManifest.xml:124, res/values/strings.xml:3–6 · remediat
Cele patru constante erau raportate ca traduceri lipsă. Marca și identificatorii sunt acum declarate netraductibile. Marcajul de eliminare a serviciului ModuleDependencies genera eroare de clasă lipsă chiar pentru clasa exclusă. Am tratat strict acest marcaj, cu verificare separată în tool/check_no_telephony.py. Lipsa serviciului a fost verificată în manifestul rezultat. Nu s-a introdus Google Play Services.

## AND-103-03 · P2 · transport/lora/RadioGatt.kt:24, LoraBle.kt:125 · remediat
După begin(), o cerere refuzată înaintea înregistrării în Android putea lăsa operația în pending fără callback. RadioGatt.start închide poarta pe refuz sau excepție și păstrează cauza retragerii permisiunii. Testele rejectedStartRequiresFreshConnection, revokedPermissionCannotLeavePendingOperation și immediateCompletionIsNotLost acoperă închiderea, confirmarea tardivă și confirmarea sincronă. Sunt teste JVM. Reconectarea prin dispozitivul radio real rămâne de verificat.

## AND-103-04 · P2 · mesh/MeshEngine.kt:80–104, 217–219, 280 · remediat static
Blocarea CPU nu avea termen, iar o singură excepție putea întrerupe eliberarea celorlalte blocări. Alerta WakelockTimeout este rezolvată prin termenul de 90 s și reînnoire la fiecare șase cicluri existente, doar pentru motorul activ cu comunicații locale și politică adecvată. Eliberarea fiecărei resurse este independentă. Lint și compilarea au trecut. Rămân de măsurat autonomia, Doze și efectele profilurilor de energie pe telefon.

## BLD-103-03 · P3 · tool/native/compile.sh:35, fetch.sh:30, dependencies.sha256:17 · verificare independentă
În verificarea separată de Gradle, D8 8.13.17 rula cu min-api 24 și numai cu android-all ca bibliotecă, semnalând absența java.lang.Object. Adăugarea JDK a expus o incompatibilitate a acelei versiuni D8 cu metadatele Kotlin. Am comparat versiunea D8 din builder-ul AGP 9.3.1 cu distribuția oficială 9.3.16, inclusiv identificatorul de build 65eb2ed58d2ac1dbce414b51a8ea877c3ce5f68a. Cu acest compilator, JDK și nivelul 31, proba DEX pe același app.jar nu a mai emis cele două avertismente. Am fixat SHA-256 în inventarul scriptului. APK-ul distribuit local folosește exclusiv DEX generat de Gradle.
