# Jurnal 0.66.104 · candidat local 6704

Baza este v0.66.103, 6d2705d. Modificările sunt pe ramura audit-066104. Nu s-au publicat taguri, feed sau release.

1. Pregătire în 98e8e69. Dependențe Flutter rezolvate offline, versiune 6704 și 92 de teste inițiale trecute. ADB fără dispozitiv.
2. Actualizări și stocare în 9885e8f și d72cd10. Am separat validarea etichetei și a redirecționărilor, rotația verificată și autentificarea rândurilor restaurate. Prima compilare nativă a întâlnit un test adăugat în timpul compilării. Cu sursele complete au trecut 258 de teste JVM.
3. Compatibilitate Android în bbe4d0b și b249423. Lint a trecut de la 135 la 111, apoi la 73 de avertismente. Au rămas active verificările de hardware și permisiuni.
4. Livrare și apeluri în 61dc192 și c3b2959. Două eșecuri reproduse înaintea schimbărilor, apoi ambele teste și toate cele 112 teste de conectivitate selectate au trecut.
5. Istoric și anduranță în a49608e și 092446e. Am corectat ordinea la actualizări simultane și afișarea după o citire integrală. Testul widget a reprodus lipsa mesajului p170. Testul de traduceri a semnalat cele trei chei noi. Am adăugat verificări explicite în ambele limbi. O primă execuție Flutter a fost întreruptă după stagnare. Rularea integrală, cu trei procese, a trecut 1.193/1.193. Suplimentar au trecut 56/56 probe din tool și o rulare de două minute cu date sintetice.
6. Jurnalizarea codului de recuperare în 65de96a și simplificările Android din d9bed33 au dus suita la 259 de teste JVM trecute în fiecare variantă. Lint final are 0 erori, 62 de avertismente și 3 sugestii.
7. Gradle Release a întâlnit un cache AOT incomplet, apoi spațiu insuficient la îmbinarea JNI. Am regenerat fișierele compilatorului, redistribuit spațiul temporar și verificat bibliotecile față de arhive. Compilarea Release a trecut. APK-ul a fost semnat local și verificat față de 6703. Am generat inventarul CycloneDX.
8. Prima rulare JVM Debug nu a avut spațiu pentru extracția nativă. Testele au trecut după eliberarea intermediarilor Release. La împachetare, deduplicarea fizică a trei copii a produs un kernel gol. Am respins APK-ul, refăcut fișierele independente și repetat împachetarea cu spațiu suficient. Verificarea din b04735e a confirmat identitatea kernelului față de compilator. Am restaurat copiile temporare și am comparat opt extrageri din cache cu arhivele originale.
9. Control final. Analiza Flutter și Dart este curată, fișierele Dart urmărite sunt formatate, 8/8 teste Python au trecut. Verificarea semnăturii și a conținutului a fost repetată pe ambele variante. Rezultatele și avertismentele rămase sunt în TEST_MATRIX.md și SECURITY_REPORT.md.

Reluarea validării începe cu testele pe dispozitive din TEST_MATRIX.md. APK-ul Release local din VERSIUNE-0.66.104.md este singurul candidat pentru testarea actualizării peste 0.66.103.

---

## Arhivă până la 0.66.103 inclusiv

# Jurnal de verificare înainte de publicare

Acest jurnal acoperă testele locale. Pentru pachetul public și instrucțiunile de actualizare, vezi [0.66.103](VERSIUNE-0.66.103.md).

1. Confirmat main și ultima lansare prin API. Testele inițiale au folosit o copie izolată a surselor. TZ Europe/Warsaw. JDK 21. Spațiu principal epuizat. Dependențe pub din cache cu --offline --enforce-lockfile, cache de scriere separat. Restaurat clang 19 din pachetele locale. Prima compilare nativă s-a oprit în DirectIce.
2. STO-01/02. Patru teste noi roșii pe bază, apoi 27/27 cu testele de persistență, livrare și restaurare.
3. BLD-01. Compilarea separată a claselor Java/Kotlin, D8 și JUnit au trecut. Nicio schimbare de versiune.
4. RTC-01 verificat. 23 vectori Meshtastic Python conform versiunii 2.7.11, transfer inline de 20 MiB și cadre audio-video sintetice trecute.
5. MSG-01 / PRV-01. Suită dedicată mesagerie, contacte, invitații, rute și SimpleX 161/161.
6. CRY-01. Vectori și cadre, inclusiv roluri și ID-uri invalide. Suita combinată stocare + cadre a trecut 46/46.
7. PERF-01. Benchmark repetabil cu flutter test tool/history_stress_test.dart. Nu reprezintă profilare pe dispozitiv.
8. UPD-01. Cache și updater 35/35. Integrare privată pe loopback pentru SMP, invitații și XFTP. CheckReleaseSource a trecut.
9. BLD-02 a adus numărul probelor JVM la 248. UI-01 a restabilit verificarea de consimțământ în testul demonstrativ. Verificări suplimentare de izolare a confirmărilor și de persistență pe 64 de chei.
10. Revizuire finală. 1.183 Flutter, 53 din tool și 248 JVM au trecut. Rulări private SMP/XFTP și local WebRTC finalizate. Flutter analyze și dart analyze curate. Verificarea formatării identifică aceleași 52 de fișiere ca la început. DOC-01 actualizează linkurile.
11. Build de laborator ARM64, versiunea și semnatarul păstrate. SHA-256 e1913b7f2c6345a21f18e0929a15c5bcd6e11609359f031412a5a1e2c9d6b796. Gradle 9.5.0 verificat separat. Blocaje și pașii pentru testare fizică în TEST_MATRIX.md.

## Reluare

Ramura audit-066102-defensive derivă din 39ca77f. Verifică git status, git log 39ca77f.. și git diff --check 39ca77f. În copie curată, folosește TZ=Europe/Warsaw, flutter pub get --enforce-lockfile, bash tool/verify_android.sh --preflight, flutter analyze --no-pub, flutter test --no-pub și flutter test --no-pub tool/*test.dart. Într-un mediu cu SDK și NDK, rulează tool/verify_android.sh fără secrete, apoi și varianta debug. Pentru ruta JVM separată rulează tool/native/fetch.sh și tool/native/compile.sh configurând FLUTTER_ROOT și PUBLIC_XML. Pentru limita XFTP compilează tool/simplex/XftpBoundary.java cu clasele aplicației și kotlin-stdlib, apoi rulează XftpBoundary cu cel puțin 1 GB de spațiu temporar și -Xmx96m. Testele private SimpleX necesită o bibliotecă Linux compatibilă și relee private pe loopback. Fișierele temporare și serverele oprite nu sunt dependențe ale aplicației.

## Bilanț local
11 constatări corectate, inclusiv scripturi, documentație și o probă de interfață, plus optimizarea parțială PERF-01. SEC-01 și ENV-01 sunt urmărite separat. Rularea finală a testului cu 20.000 de rânduri a dat 128 de operații în zbor, 28.233.728 B și 753 ms. Am comparat sursele modificate din copia testată cu cele din ramura Git și am păstrat aceeași versiune. Nu există publicare automată.

## Continuare 0.66.103+6703

- Ramura audit-066103-gradle pornește din 000fd92. Buildul folosește sursele locale cu corecțiile pentru 0.66.102. Au fost păstrate identitatea Android și politica de semnare. Nicio publicare.
- ENV-01. Configurarea explicită a proxy-ului HTTPS al mediului pentru Java a permis rezolvarea pluginului Kotlin DSL 6.5.7. Am instalat local platforma 36, Build Tools 36.0.0, Platform Tools și componentele ARM64 ale NDK r28c. Am verificat descărcările după inventarul oficial. Am completat JRE-ul cu JDK 21.0.13. Nu sunt necesare configurări de proxy în sursele publice.
- PERF-01. Au eșuat inițial patru probe noi pentru pagini. După schimbarea contractului dintre Dart și Kotlin, 29/29 probe țintite și 251/251 probe JVM prin tool/native/compile.sh au trecut. Nicio modificare a schemei sau a cheii bazei.
- Verificarea Dart a trecut cu formatarea standard. Rularea din timpul configurării Gradle s-a oprit din progres după 96 de teste. Reluarea izolată pe aceleași fișiere lib/ și test/ a trecut 1.187/1.187. Primele probe din tool/ au modificat 16 imagini din docs/ în copia de lucru. Am restaurat toate imaginile la starea inițială și am izolat ieșirea.
- BLD-103-01. După instalarea CMake 3.22.1, Gradle cerea și ABI-uri pentru care lipsea motorul SimpleX. Am aliniat aplicația, JNI și Opus la ARM64. Prima compilare Release din surse a trecut. Pentru Debug, spațiul s-a epuizat la combinarea bibliotecilor și din nou la scrierea referinței pentru IDE. Am verificat copiile identice, am eliberat spațiu din cache și am încheiat compilarea prin Gradle.
- BLD-103-02. Inițial taskul Release lipsea, apoi 43/251 teste JVM eșuau cu stuburile JSON. Am activat testele și implementarea JSON doar pe classpath-ul de test. Am verificat ambele variante, fără omisiuni. Testele pentru previzualizări și stres au trecut 54/54 fără diferențe în docs/.
- DEP-103-01/02. Am extins inventarul la graful Gradle efectiv. Scanarea a găsit două avertismente. Am refăcut Release și testele cu versiunile corectate și am repetat verificarea OSV. Am înlocuit candidatul intermediar cu APK-ul semnat corespunzător inventarului final.
- UPD-103-01. Am verificat pachetul nou față de APK-ul public 6702, o versiune egală și o copie alterată. Toate cele 548 de intrări ale APK-ului nesemnat au același conținut după semnarea v3.
- PERF-01. Am adăugat un control SQLite local pe interogarea din sursa Kotlin și un caz de înlocuire a rândului de la limită. Cele șase teste Python incluse în preflight au trecut. Rămân de verificat pe Android CursorWindow, Keystore și consumul pe dispozitiv.
- În directorul proiectului, prima reluare completă a testelor Flutter a trecut 1.187/1.187 în 2 min 19 s. Am confirmat și politica URL-urilor cu tool/CheckReleaseSource.java. Nu există dispozitive ADB conectate. GitHub și actualizarea din aplicație rămân neschimbate.
- Revizie Android suplimentară. Lint complet a identificat 68 de erori și 139 de avertismente. Au urmat corecțiile AND-103-01–04, trei teste pentru RadioGatt și includerea analizei complete în verificarea oficială. Rezultatul final este 0 erori, 135 avertismente și 3 sugestii. Varianta Release a trecut simultan testele JVM, lintFullRelease și assembleFullRelease. Am semnat noul rezultat cu același certificat și am repetat verificările ZIP, ELF, DEX, manifest, integritate, semnătură și controlul pe copia alterată. Coordonatele dependențelor au rămas identice cu cele reverificate la OSV.
- Ultima recompilare Debug a necesitat separarea testelor de împachetare. La rularea împreună, extragerea bibliotecii Signal în directorul temporar a eșuat din lipsă de spațiu. La o încercare ulterioară, două căi de ieșire către același inode au produs un APK Debug de zero octeți în etapa de copiere. Am respins rezultatul chiar dacă sarcina Gradle a reușit. Am refăcut ambele fișiere ca exemplare independente. SHA-256 corespunde pachetului Debug generat anterior de packageFullDebug, iar semnătura, manifestul și ABI-ul au fost verificate din nou. Am restaurat și verificat copiile independente ale versiunii Release. Fișierul Release semnat se păstrează separat.
- Validarea finală în checkout după corecțiile native. Flutter 1.187/1.187 în 2 min 26 s, analiza Flutter fără observații, Gradle Release și Debug fiecare cu 254/254 teste JVM în 45 de suite. Am comparat semnatarul, identificatorul, permisiunile și versionCode din copia finală pentru utilizator cu APK-ul 0.66.102.
- BLD-103-03. Am verificat amprentele a 21 de dependențe ale fluxului independent Java/Kotlin. Am armonizat compilatorul D8 de control cu versiunea din AGP. Scriptul nu este folosit la semnarea sau împachetarea APK-ului Release.
- Rularea completă a scriptului nativ cu D8 9.3.16 a produs classes.dex și a trecut 254/254 teste. Au dispărut diagnosticele de clasă de bază lipsă și de citire a metadatelor Kotlin. Avertismentele de deprecare Java/Kotlin sunt încă vizibile. Acest control independent nu înlocuiește rezultatele Gradle.
