# Matrice de verificare · 0.66.104+6704

| Probă executată | Rezultat | Domeniu |
|---|---|---|
| flutter pub get --offline --enforce-lockfile | trecut | Dependențe locale, lockfile păstrat |
| dart format --output=none --set-exit-if-changed . | 275 fișiere Git, 0 schimbări | Rulat și pe o copie curată a surselor Dart. În directorul de lucru comanda include și build/public103/update_test.dart, un fișier temporar anterior, neformatat și necomis. |
| flutter analyze --no-pub și dart analyze lib test tool | fără probleme | Analiză statică |
| flutter test --no-pub -j 3 -r expanded | 1.193/1.193 în 2 min 43 s | Teste Dart, widgeturi, modele criptografice și transporturi simulate |
| flutter test --no-pub -j 2 -r expanded tool/*test.dart | 56/56 | Stres de istoric, video, preview și transfer simulat de 20 MiB, 641 de fragmente distincte, patru schimbări de legătură și digest verificat |
| MESSENGER_SOAK_SECONDS=120, tool/reliability_soak_test.dart | 829 de cicluri, coadă finală goală | Două instanțe sintetice trecute alternativ prin offline, Wi-Fi și date mobile. Nu se conectează la relee publice. |
| Istoric nativ simulat | 20.000 de rânduri, 157 cereri, vârf de 128 | În proba separată de citire integrală, variația RSS a procesului a fost 5.308.416 octeți în rularea finală. Această valoare nu estimează RAM-ul pe telefon. |
| Fereastră cu 20.000 de mesaje criptate | 120 de salturi, cel mult 80 de rânduri în proba fără atașamente, 12 ștergeri și o redeschidere | În două rulări pe gazdă, prima afișare de date în test a necesitat 577 și 796 ms. Duratele includ indexarea. Nu s-a măsurat randarea pe Android. |
| bash tool/verify_android.sh --check-tools | 8/8 teste Python | Gradle wrapper, JDK 21, Flutter 3.50.1, inventar, verificări APK și manifest |
| :app:testFullReleaseUnitTest | 259/259, 46 clase, 0 omise | JVM, inclusiv restaurare, rotația copiilor, politici de actualizare și rutare |
| :app:testFullDebugUnitTest | 259/259, 46 clase, 0 omise | Aceeași suită pe varianta Debug, executată separat de împachetare |
| :app:lintFullRelease | 0 erori, 62 avertismente și 3 sugestii | 73 de avertismente mai puține decât 6703 |
| :app:assembleFullRelease și :app:assembleFullDebug | APK-uri ARM64 construite | Gradle 9.5.0 în mod offline, compilare Flutter și Android din surse. Debug are 158.064.061 octeți și semnătură separată. |
| tool/verify_debug_apk.py | trecut | Semnătură, ABI, integritate ZIP și potrivirea a 125.200.560 de octeți din kernel cu app.dill prin SHA-256 |
| tool/verify_signed_update.py | trecut | APK semnat 6704 față de APK 6703, pachet, permisiuni, versiune, certificat, ZIP, DEX, ARM64, ELF, aliniere și digest SimpleX |
| fullReleaseRuntimeClasspath și tool/release_inventory.py | Rezoluție reușită, inventar CycloneDX cu 313 componente | Include intrări declarate și fișiere observate. Nu este un rezultat al unei verificări CVE actualizate. |
| adb devices | niciun dispozitiv | Instalarea, testele instrumentate și probele radio nu au fost executate. |

### Reproducerea verificărilor

Se folosește un mediu Android configurat conform proiectului, cu biblioteca SimpleX pregătită și verificată. Se rulează succesiv, cu spațiu liber pentru extracția bibliotecilor. Căile către APK-urile semnate și către app.dill se setează din mediul local. Varianta Release Gradle fără configurația de semnare produce APK-ul nesemnat.

```sh
export TZ=Europe/Warsaw
bash tool/verify_android.sh --check-tools
flutter pub get --enforce-lockfile
dart format --output=none --set-exit-if-changed .
flutter analyze --no-pub
dart analyze lib test tool
flutter test --no-pub -j 3 -r expanded
flutter test --no-pub -j 2 -r expanded tool/*test.dart
MESSENGER_SOAK_SECONDS=120 flutter test --no-pub tool/reliability_soak_test.dart
(
  cd android
  gradle --offline :app:testFullReleaseUnitTest :app:lintFullRelease :app:assembleFullRelease -Ptarget-platform=android-arm64 -Ptarget=lib/main.dart -Ptree-shake-icons=true -Pdart-obfuscation=false
  gradle --offline :app:testFullDebugUnitTest -Ptarget-platform=android-arm64 -Ptarget=lib/main.dart -Ptree-shake-icons=false -Pdart-obfuscation=false
  gradle --offline :app:assembleFullDebug -Ptarget-platform=android-arm64 -Ptarget=lib/main.dart -Ptree-shake-icons=false -Pdart-obfuscation=false
)
python3 -B tool/verify_debug_apk.py build/app/outputs/apk/full/debug/app-full-debug.apk "$DEBUG_DILL"
python3 -B tool/verify_signed_update.py "$APK_6703" "$APK_6704"
```

### Rămâne de verificat pe dispozitive

- Actualizare pe loc, păstrarea identității, istoricului, contactelor și setărilor. Furnizori SAF reali, Keystore și întreruperea restaurării.
- Două telefoane cu ecran blocat, Doze, procese terminate, relee SimpleX reale, schimbare IP, Wi-Fi și date mobile în ambele sensuri.
- Apeluri cu TURN, căști, microfon dezactivat, cameră oprită, PiP și sonerie la două apeluri succesive. Cronometrarea întreruperii media.
- Profilare de baterie, memorie și latență pe telefoane, probă peste noapte, GrapheneOS și versiunile Android 12–17. Bluetooth, LoRa și transferurile de ordinul gigaocteților nu sunt validate fizic în această rundă.

---

## Arhivă până la 0.66.103 inclusiv

# Matrice de verificare

## 0.66.103+6703 · rezultate curente

| Control | Rezultat | Ce acoperă |
|---|---|---|
| flutter pub get --offline --enforce-lockfile | trecut | Dependențe Pub locale, lockfile păstrat |
| dart format --output=none --set-exit-if-changed . | 272 fișiere, 0 schimbări | Inițial 52 necesitau formatare |
| flutter analyze --no-pub și dart analyze lib test tool | fără probleme | Verificare statică |
| flutter test --no-pub -j 4 -r expanded | 1.187/1.187, ultima rulare în 2 min 26 s | Logică, criptare, modele, widgeturi și simulări de transport |
| flutter test --no-pub -j 2 -r expanded tool/*test.dart | 54/54 | Previzualizări, istoric, video și transfer sintetic de 20 MiB, 641 părți distincte și 4 schimbări de conexiune, SHA identic |
| Stres istoric | 20.000 de rânduri, 157 cereri, cel mult 128 de decriptări simultane | Canal Flutter simulat cu verificarea ordinii și a duplicatelor. În testul separat în memorie, 730 ms și variație RSS observată de 4.157.440 B. Rezultatele nu estimează performanța pe telefon. |
| bash tool/verify_android.sh --check-tools | trecut, inclusiv 6 teste Python | Gradle wrapper, JDK, Flutter, manifest, inventar, ELF și SQLite gazdă. Interogare Kotlin pe 20.000 de rânduri, 2.000 din altă conversație, o colecție diferită, înlocuiri pe limita paginii și BLOB mare. |
| tool/native/compile.sh | 254/254, compilare JVM și D8 9.3.16 | Etapă independentă, Android SDK simulat pentru teste locale |
| :app:testFullReleaseUnitTest | 254/254, zero omise | Înainte lipsea sarcina, apoi 43 eșecuri. După remediere și actualizare, SPQR 32/32 în ambele sensuri înainte și după reîncărcare |
| :app:testFullDebugUnitTest | 254/254, zero omise | Aceleași cazuri cu varianta Debug |
| :app:lintFullRelease | 68 erori la prima verificare, 0 la final. Au rămas 135 avertismente și 3 sugestii. | Verificare statică fără baseline. Excepția locală pentru instrucțiunea de eliminare GMS este explicată în raportul de securitate. |
| RadioGattTest | refuz, permisiune retrasă și callback imediat | Trei cazuri noi incluse în totalul de 254. Controlere pe JVM, fără stație fizică. |
| :app:assembleFullRelease | succes cu lintFullRelease | 620 sarcini împreună cu testele. Analiza completă include regulile vitale, deci Gradle a omis sarcina vitală separată la ultima rulare. 87.231.971 B nesemnat, 87.239.959 B semnat. |
| :app:assembleFullDebug | succes după reluare, 325 sarcini | 158.020.673 B, ARM64, semnătură Debug v2 verificată. Destinat depanării locale. |
| Verificări APK și actualizări | trecute | Comparație 6702 → 6703, versiune egală refuzată, copie modificată respinsă, manifest și DEX fără integrarea SMS/agendă. Verificarea Java a sursei de actualizări a trecut. |
| Graful fullReleaseRuntimeClasspath | 135 module Maven externe rezolvate | 287 perechi pachet-versiune reverificate prin OSV, inclusiv Pub și declarațiile Maven suplimentare. Limite în SECURITY_REPORT.md. |

Aceleași teste executate pe mai multe variante sau reluate nu sunt teste distincte. Versiunea Release include cod Dart AOT, DEX și resurse produse prin compilarea proiectului. Am folosit Flutter 3.50.1, JDK 21.0.13, AGP 9.3.1, Gradle 9.5.0, Android SDK și Build Tools 36.0.0, componentele ARM64 ale NDK 28.2.13676358 și CMake 3.22.1. Comenzile esențiale din directorul android, după pregătirea dependențelor și a bibliotecii SimpleX, au fost următoarele.

```sh
gradle :app:testFullReleaseUnitTest :app:lintFullRelease :app:assembleFullRelease -Ptarget-platform=android-arm64 -Ptarget=lib/main.dart -Ptree-shake-icons=true -Pdart-obfuscation=false
gradle :app:assembleFullDebug -Ptarget-platform=android-arm64 -Ptarget=lib/main.dart -Ptree-shake-icons=false -Pdart-obfuscation=false
gradle :app:testFullDebugUnitTest -Ptarget-platform=android-arm64 -Ptarget=lib/main.dart -Ptree-shake-icons=false -Pdart-obfuscation=false
gradle :app:dependencies --configuration fullReleaseRuntimeClasspath -Ptarget-platform=android-arm64
```

**Netestat pe dispozitiv.** ADB nu a găsit telefoane. Nu există KVM, suite integration_test sau android/app/src/androidTest. Scenariile de teren din ultima secțiune rămân deschise. Nu a fost instalată actualizarea, nu s-a verificat pe telefon baza existentă și nu s-a efectuat un test de anduranță. Verificările Gradle au folosit etape separate și reluări incrementale. Nu am rulat cap-coadă scriptul de compilare într-un checkout suplimentar.

## Arhivă · rezultate 0.66.102

| Probă inițială | Rezultat | Domeniu |
|---|---|---|
| flutter pub get --offline --enforce-lockfile | trecut după mutarea cache-ului de scriere | pachete din cache |
| dart format --output=none --set-exit-if-changed . | 52 din 266 ar necesita reformatare | fără reformatare globală |
| flutter analyze --no-pub | o observație valid_regexps | chat_tools.dart 14 |
| flutter test --no-pub -j 4 -r expanded | 1167/1167 | host Linux, inclusiv golden, fără telefon |
| tool/verify_android.sh --preflight, tool/simplex/android.sh | trecute | wrapper, permisiuni, APK SimpleX și libsimplex.so |
| Flutter APK debug și release full ARM64 | blocate | SDK Android absent |
| Gradle testFullReleaseUnitTest | blocat | descărcarea Gradle 9.5.0 a refuzat conexiunea |
| tool/native/fetch.sh și compile.sh | BLD-01, apoi 243/243 | JDK 21, Flutter, android-all 16, resurse 6702 |

## După corecții

| Probă | Rezultat | Ce nu acoperă |
|---|---|---|
| flutter analyze --no-pub și dart analyze lib test tool | curate la final. Avertismentul inițial valid_regexps nu s-a reprodus după configurare, fără schimbarea expresiei | nu garantează validarea la rulare a tuturor datelor |
| dart format --output=none --set-exit-if-changed . | cod nenul. Aceleași 52 căi din 270 fișiere la final. Nu am reformatat global istoricul | datorie de stil |
| flutter test --no-pub -j 4 -r expanded | 1.183/1.183, cu 16 peste bază | host Linux, transporturi simulate în testele obișnuite |
| flutter test --no-pub -j 2 -r expanded tool/*test.dart | 53/53 după UI-01 | include previzualizări și teste de stres, separat de test/ |
| Java și Kotlin, JUnit, D8 | 248/248 după BLD-02. 43 suite Kotlin și una Java | JVM cu android-all 16, resurse exportate prin apktool, fără instrumentation |
| Restaurare, Signal, SPQR și backup | teste JUnit plus Flutter, inclusiv reconstrucție după restaurare, chei amestecate și rotație | date sintetice, fără Keystore fizic |
| Mesagerie | 161 teste țintite înainte de ultima probă de izolare. Suita finală include destinatar greșit, răspuns întârziat și confirmări distincte de citire | fără Doze sau FCM |
| Server SMP privat la 127.0.0.1 | tool/simplex/integration.dart a trecut conversația Unicode, starea de citire și primirea după oprirea expeditorului | biblioteca Linux, fără radio mobil |
| test/simplex_test.dart cu TEST_SIMPLEX_LIB | 3 rulări suplimentare de integrare, offline, TEST_REMOTE_INVITE și TEST_XFTP_FILE + TEST_XFTP_CLASSPATH. Verificarea fișierului de 8.389.579 B include implementarea Kotlin | transport nativ SimpleX, picker Android simulat |
| WebRTC local | tool/webrtc/local.cjs simplu și --hd. Două capete locale și SessionFilter cu descrieri prin logica aplicației. La HD, 56,6 până la 58,0 cadre decodate/s în cele trei perechi | surse sintetice 720p. Nu măsoară camerele telefoanelor sau un TURN real |
| WebRTC pe rețele simulate | 47/47 în suita țintită RTC, inclusiv pierdere simultană de semnal, mute și cameră oprită | fără măsurarea unei comutări fizice |
| YouTube și TikTok | tool/player/player.cjs cu Chromium, cereri interceptate, comenzile locale au trecut | fără pagini live, codecuri hardware sau nivel audio Android |
| Meshtastic/LoRa | 23 vectori Meshtastic 2.7.11, JUnit radio și tool/check_radio_release.py pe APK decodat | fără emisie, buget de timp regional, MTU BLE fizic sau USB |
| Transfer inline | 20.971.520 B, 641 fragmente unice, 470 reutilizate după 4 schimbări, SHA-256 verificat | comutări simulate |
| Flux direct | DirectFileTest.streamsBeyondSignedIntWithoutFileAllocation, 2.147.483.719 B cu SHA-256 egal la capete | JVM, fără scrierea pe un telefon a unui clip de 2 GB |
| Limita XFTP | XftpBoundary, 999.900.000 B procesați în flux, 999.961.040 B criptați, aceeași amprentă după decriptare, java -Xmx96m | verificare locală a cifrului, fără încărcarea întregii limite la releu |
| Stocare | 2.000 de mutații cu sămânță fixă, fișier temporar blocat, 20.000 de rânduri cu timpi identici pe perechi. A doua rulare optimizată a măsurat 128 operații, 35.303.424 B creștere RSS, 745 ms | test sintetic scurt, fără măsurarea energiei sau izolarea completă a GC |
| Actualizator | 35/35 cache și updater, CheckReleaseSource, semnătură, filtru DEX, anti-telefonie și permisiuni | fără PackageInstaller pe telefon |
| Gradle și APK | Kernel Flutter debug și release compilate. AOT release ARM64 recompilat. Distribuția Gradle 9.5.0 recuperată separat, SHA-256 conform wrapperului. Reluare cu o copie temporară a proiectului Gradle Flutter, blocată la rezolvarea org.gradle.kotlin.kotlin-dsl 6.5.7. Fără SDK/NDK Android instalat | nu există APK debug sau build release Gradle curat |
| APK ARM64 local | 73.064.551 B, 551 intrări ZIP verificate. Diferă libapp.so și cele trei fișiere de semnare META-INF. Manifest, fișiere DEX și celelalte biblioteci identice cu baza. ELF aarch64, aliniere cel puțin 16 KiB, libsimplex.so identic cu fișierul obținut prin scriptul proiectului, semnătură v3, același certificat | 6702 pentru laborator. Nu se instalează ca actualizare mai nouă peste 6702 |

## Verificări încă deschise

Nu am avut adb, emulator, /dev/kvm, telefon, radio sau mediu de test Android instrumentat. Nu există un director androidTest în această versiune. minSdk 31, targetSdk și compileSdk 36. Nu extrapolați la Android 17. Rămân de făcut pe Android standard și GrapheneOS, cu și fără servicii Google, cel puțin următoarele.

1. Radar și invitații simultane cu două telefoane, inclusiv oprirea procesului în timpul acceptării și recepția mesajului înaintea confirmării. Verificați fiecare sens, pe ecran blocat, cu economisire de date, Doze, reboot, permisiuni retrase și după redeschiderea din force stop. Sistemul poate împiedica serviciile după force stop.
2. LAN, Wi-Fi Direct, Aware, BLE, L2CAP, Meshtastic BLE și USB. Verificați fragmentele, consumul, timpii de emisie autorizați regional și direcția GPS în teren. RSSI nu stabilește singur azimutul. Nu tratați LoRa ca transport video.
3. IPv4, IPv6, CGNAT și rețele mobile 2G–5G. Măsurați întreruperile la comutare, IP/DNS în modul exclusiv TURN, reluarea ICE, apeluri simultane, focus audio, căști, cameră, PiP, microfon dezactivat, durata bateriei și memorie după utilizare îndelungată.
4. Instalare pe profil de test, comparația bazei înainte și după, restaurare pe alt dispozitiv, întreruperi între operații și spațiu redus. Verificați EXIF/GPS, fișiere originale, curățarea cache-ului, furnizorii de conținut și destinațiile utilizatorului.
5. Nu am epuizat toate combinațiile de teme, limbi, text mărit, orientări, tablete, TalkBack, fluxuri de grup, istoricul foarte mare, întârzierile și versiunile interoperabile. Nu s-au efectuat campanii exhaustive de fuzzing, mutation testing, soak, măsurători la rece ale pornirii sau certificarea MASVS.
