# Matricea testelor · 0.66.104+6704

Bază 0a16ba89110ef9da11ffeb9eeee39f2f13299581. Remedieri în 013701b, 175a9ac și 3c55dac. Teste suplimentare de meniu în a5591fe, fără modificarea codului împachetat. 804364d aplică cerințele analizorului Dart privind acoladele. Comenzile au fost executate din rădăcina proiectului, cu excepția Gradle din android. Jurnalele și inventarele voluminoase se află în arhiva locală a auditului. [Registrul](docs/functional/cases.tsv) conține cele 4.173 de rezultate individuale ale rulărilor principale, inclusiv repetițiile.

## Mediu și nivel de dovadă

- Linux x86-64, Flutter stable 3.50.1, JDK 21.0.13, Gradle 9.5.0 și platforma Android 36. APK full ARM64, minSdk 31, targetSdk 36, org.meshchat.messenger. Dependențe pregătite local, fără actualizări de versiuni.
- Widgeturile au fost randate de Flutter pe gazdă. Testele JVM rulează cod nativ Android independent de dispozitiv și libsignal pentru desktop. Ele nu încarcă biblioteca Android ARM64 pe telefon. Suitele cu FakeMesh, transporturi, recorder, picker sau ceas de probă rămân simulări ale respectivelor interfețe.
- ADB fără dispozitiv, fără surse de emulator și fără /dev/kvm. Proiectul nu oferă o țintă desktop instalabilă pentru fluxul Android. Nu există suite în integration_test sau android/app/src/androidTest la această revizie. Au fost rulate integrările alternative de mai jos. Niciun APK nu a fost pornit pe Android.
- Date sintetice, servere din laborator, fără conversații personale. Nu am trimis trafic de test la relee publice și nu am publicat pachete.

## Rezultate reproductibile

| Comandă sau probă | Rezultat | Dovadă |
|---|---|---|
| `flutter pub get --offline --enforce-lockfile` | Rezolvat fără schimbarea lockfile | pub.log |
| `flutter analyze --no-pub` înainte și după | Fără probleme la final. Două observații intermediare corectate | analyze0.log, analyze.log, postanalyze.log |
| `dart format --output=none --set-exit-if-changed .` | Cod de ieșire nenul pentru un singur fișier ignorat, build/public103/update_test.dart, rămas de la un audit anterior. Nu a fost rescris | format.log |
| Aceeași verificare pe lib, test și tool | 275 fișiere, 0 de formatat | formatTracked.log |
| `flutter test --no-pub -j 3 --reporter json` înainte | 1.193 reușite după reluare din alt spațiu temporar | B în cases.tsv |
| `flutter test --no-pub test/chat_visibility_test.dart test/delivery_audit_test.dart test/core_msgs_test.dart` | 61 reușite. Un test nou a reprodus inițial confirmarea falsă | readBefore.log, readAfter.log |
| `flutter test --no-pub test/history_loading_test.dart test/history_pages_test.dart test/history_window_test.dart` | 14 reușite după 4 eșecuri noi | imageBefore.log, imageAfter.log |
| `flutter test --no-pub --coverage --coverage-path=lcov.info -j 3 --reporter json` | 1.198 reușite din 115 fișiere. 199,007 s în evenimentul final. Nicio probă vizibilă sărită | D în cases.tsv, lcov.info |
| `flutter test --no-pub test/message_actions_test.dart` | 19/19, inclusiv 2 probe noi pentru confirmarea redirecționării și refuzul copiei sensibile | extraUI.log |
| `flutter test --no-pub -j 3 --reporter json` la final | 1.200/1.200 în 157,774 s, fără omisiuni. Comparația multiseturilor după cale și nume a identificat numai adăugarea V-583 și V-585 | V în cases.tsv, validated.jsonl |
| `MESSENGER_SOAK_SECONDS=42 flutter test --no-pub -j 2 --reporter json tool/*test.dart` | 56 reușite. 53 imagini generate. Numele de fișiere istorice ale capturilor sunt definite de scripturi | T în cases.tsv, stress.log |
| `bash tool/verify_android.sh --preflight` | SHA-256 wrapper conform, fără integrare de telefonie sau agendă, 8 teste Python | preflight.log |
| `python3 tool/check_meshtastic_vectors.py` | 23 vectori oficiali Meshtastic 2.7.11 | vectors.log |
| `:app:testFullReleaseUnitTest :app:lintFullRelease :app:assembleFullRelease` | Gradle reușit în 2 minute. 263 teste din 47 clase, 0 erori, eșecuri sau teste sărite | Release în cases.tsv, release.log |
| `:app:testFullDebugUnitTest :app:assembleFullDebug` | 263 teste trecute, apoi spațiu insuficient la procesarea bibliotecilor. `:app:assembleFullDebug` reluat integral și reușit. Aceleași 263 scenarii ca la Release | Debug în cases.tsv, debug.log, debug2.log |
| `tool/verify_debug_apk.py` | Semnătură verificată, kernel identic cu app.dill de 125.196.320 octeți, ARM64, arhivă validă | debug-verify.log |
| `tool/verify_signed_update.py`, apksigner, aapt2 și `tool/check_no_telephony.py` | Certificat identic, versiune peste 103, permisiuni identice cu 104, ELF verificate, libsimplex.so conform amprentei fixate, fără libsignal_jni_testing | verify.log, compare104.log, manifest.log, permissions.log, signature.log |
| `tool/check_radio_release.py` pe pachetul decodat cu apktool | Funcțiile radio verificate în DEX au fost găsite | radio-check.log |
| `tool/release_inventory.py` și fullReleaseRuntimeClasspath | 313 intrări CycloneDX. Prima interogare generică nu rezolva armeabi-v7a și x86_64. Reluare cu ținta android-arm64, fără coordonate FAILED | components.cdx.json, runtime-arm64.txt |

Gradle a folosit opțiunile `--offline --max-workers=3 -Ptarget-platform=android-arm64 -Ptarget=lib/main.dart -Pdart-obfuscation=false`. Tree shaking pentru pictograme este activ în Release și inactiv în Debug. Repetițiile, testele de integrare și măsurătorile nu se însumează ca funcționalități diferite. Mesajele „5.00 FAIL” și „MISSING REFERENCE” din proba negativă test/support/parity_test.dart sunt cele două erori așteptate de testul instrumentului de comparație.

## Integrări și rezultate cantitative

| Domeniu | Configurație | Observat |
|---|---|---|
| SMP | `dart tool/simplex/integration.dart <libsimplex.so> <fișier-adresă-SMP>` cu server 127.0.0.1 | Invitație, text Unicode, operație de citire și recuperare după oprirea expeditorului. Proba nu atestă citirea pe ecranul altui telefon |
| Messenger și SimpleX | `flutter test --no-pub test/simplex_test.dart --plain-name 'Messenger through native SimpleX'`, TEST_SIMPLEX_LIB și TEST_SMP_FILE, apoi TEST_REMOTE_INVITE=1 | Două motoare cu stocări separate. Rulări distincte offline și invitație. Selectarea tipului Wi-Fi sau mobil este simulată |
| Oprire releu | TEST_SMP_SECOND pe 127.0.0.2 și TEST_STOP_PRIMARY_MARKER cu aceeași probă nativă, 2 procese SMP | După verificarea celor două rute, am oprit efectiv procesul de pe 127.0.0.1 și am așteptat ieșirea sa. Am creat marcajul .stopped numai după ce am verificat că al doilea proces era activ. Mesajul ulterior a fost confirmat prin SMP și a existat o singură copie la receptor. Rezultat în dual-test.log și dual-marker.log |
| XFTP | Aceeași probă cu TEST_XFTP_FILE și TEST_XFTP_CLASSPATH conținând XftpLoopback și clasele Kotlin. Server local separat | 8 MiB + 971 octeți. Conținutul a fost comparat integral la verificare și salvare. Recepție efectivă prin XFTP, fără interfața SAF fizică |
| XFTP maxim | `java -Xmx220m -cp <clase> XftpBoundary` | SHA-256 egal la 999.900.000 de octeți. Cifrul local a produs 999.961.040 octeți |
| Documente și video | transfer_stress_test.dart | 20.971.520 octeți, SHA-256 d55e576ec0af25bda24ba6edb25b9a17631b592342205a861c30baeb3df9ea76. Nu reprezintă un transfer fizic de 2 GB |
| Istoric sintetic | history_stress_test.dart | 20.000 mesaje, 157 cereri în proba de paginare, vârf de 128 în lot, creștere RSS în proba măsurată de 10.846.208 octeți. Prima fereastră în 600 ms, 120 salturi, maxim 80 de rânduri, 1.671 ms total în proba de navigare |
| Rețea instabilă | reliability_soak_test.dart | 294 cicluri simulate, 42.124 ms, coada finală zero |
| TCP | SocketAdmissionTest cu două socketuri pe aceeași gazdă și defect injectat | Patru eșecuri într-o reproducere minimă a logicii anterioare, apoi 4/4 cu implementarea actuală. Repetate cu Gradle în fiecare variantă |
| WebRTC | `node tool/webrtc/local.cjs` și `--hd`, @roamhq/wrtc, SessionFilter și clasele Kotlin pentru politica ICE | Cadre audio și video în ambele sensuri, inclusiv scenarii cu fluxuri separate. Ultima probă HD a măsurat 59,8 și 59,2 cadre decodate pe secundă pe gazdă. Fără concluzii despre calitatea percepută pe telefon |
| Player | Example.java și tool/player/player.cjs, Chromium local și conținut de probă | Comenzi TikTok și YouTube, încadrare și pauză. Fără măsurare fizică a volumului |

## Observații rămase

Android Lint raportează 0 erori, 62 avertismente și 3 sugestii. Sunt incluse 30 de sugestii UseKtx. StaticFieldLeak semnalează singletonul MeshEngine. Constructorul primește ctx.applicationContext, iar avertismentul nu demonstrează singur retenția unei activități. Merită verificate pe telefon tranzițiile Picture-in-Picture, spațiul disponibil pentru media, migrarea API-urilor NSD și avertismentele de compatibilitate Gradle 10. Inventarul dependențelor nu este o verificare completă a vulnerabilităților cunoscute.

Acoperire LCOV în rularea de 1.198 de teste pentru lib de 22.291/26.493 linii instrumentate, 84,1%. 133 fișiere Dart cu cel puțin o linie executată, din 141 inventariate. Kotlin și Java nu sunt incluse în raportul LCOV. Cele trei situații din syntax.tsv sunt limite ale gramaticii auxiliare Kotlin pentru două ramuri catch în DirectMediaService.kt și o expresie în RadioInbox.kt. Compilatorul a acceptat codul. Statutul individual din inventarul structural rămâne UNTESTED dacă singura dovadă este o linie executată.

## Retestare fizică necesară

1. Instalează un build de test pe două telefoane de laborator. Verifică asocierea prin radar și QR, parolele sistemului, blocarea ecranului și revenirea din notificare. Testează Android standard și GrapheneOS fără servicii Google.
2. Pe Wi-Fi și date mobile, trimite un mesaj cu ecranul destinatarului blocat și confirmări activate. Compară jurnalul local de salvare cu cele două bife. Confirmarea de citire trebuie să apară doar după afișarea rândului. Repetă cu Doze și permisiuni retrase. După force stop Android poate cere redeschiderea explicită.
3. Cu TURN exclusiv și releu de laborator, verifică fluxurile audio și video în ambele sensuri și schimbă rețeaua în timpul negocierii și în apel. Confirmă că nu pornesc automat microfonul și camera dezactivate.
4. Folosește două adaptoare compatibile pentru Wi-Fi Direct, Aware, BLE, L2CAP și două stații Meshtastic pentru USB/BLE, canale și telemetrie. Măsoară poziția pe repere cunoscute. Respectă limitele radio regionale.
5. Întrerupe un transfer pe stocare aproape plină și restaurează un backup pe un al doilea telefon de test. Compară hash-uri, istoric, identitate și setări, apoi verifică refacerea sesiunilor înainte de expediere.
6. Verifică instalarea dintr-un build mai vechi și retenția datelor. Codul 6704 nu este mai mare decât cel al versiunii 104 deja distribuite. Nu este o ofertă de actualizare pentru utilizatorii ei.
