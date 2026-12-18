# 0.66.104 · în lucru

Bază v0.66.103 (6d2705d), ramura audit-066104. 92 teste Flutter inițiale trecute. Fără dispozitive ADB.

# Messenger · Audit local 0.66.103

## Rezultatul curent · 0.66.103+6703

Rezultatele de mai jos se referă la codul versiunii v0.66.103, pornind de la versiunea publică 0.66.102 (39ca77f). Publicarea este o etapă separată de audit și de compilarea locală.

| Obiectiv | Rezultat 0.66.103 |
|---|---|
| ENV-01 și compilare | Gradle a produs APK-urile ARM64 Debug și Release din sursele proiectului și dependențele native. APK-ul vechi a servit exclusiv comparației. |
| PERF-01 | Paginare Android și decriptare limitată, cu probe pe 20.000 de rânduri. Toate mesajele deschise rămân în lista finală. |
| BLD-103, QA-103 | Configurare JNI și Opus, teste JVM pe ambele variante, previzualizări izolate, analiză Dart și formatare fără diagnostice. |
| DEP-103 și UPD-103 | Două actualizări punctuale ale dependențelor, inventar extins, verificare semnătură și control ELF. |
| AND-103 | Permisiuni revocate, operații radio refuzate și termen pentru blocarea CPU. Android Lint a trecut de la 68 la 0 erori. Au rămas 135 de avertismente și 3 sugestii. |
| SEC-01 | Semnatarul de test este același. Trecerea la o cheie de producție necesită o migrare autorizată și testată. |
| Dispozitive | ADB disponibil fără dispozitive. Nu există probe de instalare, de teren sau de consum pe telefon. |

[Notele versiunii](VERSIUNE-0.66.103.md) identifică unicul APK Release final prin SHA-256. [Matricea](TEST_MATRIX.md) descrie comenzile, simulările și limitele. Constatările de mai jos despre 6702, imposibilitatea compilării Gradle și folosirea unei baze binare se aplică numai rundei precedente.

## Istoric · 0.66.102

Bază publică 39ca77fab652794a75fd61f4d0f2b78ec2aab26a, 6702. Ramura audit-066102-defensive. Versiunea și identificatorul se păstrează. Rezultatele se citesc împreună cu TEST_MATRIX.md, AUDIT_FINDINGS.md și SECURITY_REPORT.md.

## Acoperire și metodă

Audit parțial cu remedieri locale. API-ul GitHub a dat același SHA pentru vârful main ca în checkout, iar releases/latest a indicat v0.66.102. Am inventariat 1.414 căi, istoricul local de 119 commituri și referințele la teste, simulări și limite din cele 56 AUDIT-* și 117 VERSIUNE-*. Analiza de inventar și verificările pe tipare nu echivalează cu citirea manuală a fiecărei linii. Am citit selectiv implementările, fluxurile și testele. Am comparat rezultatele cu afirmațiile documentate. De exemplu, versiunea din README era în urmă, cele 243 de teste native nu includeau senzorii Java, iar o confirmare întârziată rămânea nevalorificată în 0.66.102.

1. Stabilitate. Am reprodus problemele de ordine a scrierilor, de reluare după eșec și de compilare. Am suspendat operații independente pe un magazin de test și am simulat imposibilitatea de a scrie un instantaneu.
2. Confidențialitate. Am urmărit consimțământul pentru confirmări, configurarea WebRTC, validarea cadrelor, separarea cheilor și metadatele restaurării. Nu am contactat utilizatori sau relee de producție pentru probe.
3. Concurență. Am testat cozile, istoric de 20.000 de rânduri, 2.000 de modificări deterministe, streaming de fișiere, WebRTC local și recuperarea după schimbarea ceasului.
4. Recitirea modificărilor. Teste cu expeditor diferit, limite de tip, opțiuni conflictuale, reexecutarea suitelor complete, comparația pachetului cu baza și verificarea diferențelor Git.

## Hartă de orientare

| Intrare sau limită de încredere | Implementare principală | Ieșire și stare |
|---|---|---|
| Pornire, preferințe, interfață | lib/main.dart, app_shell.dart, core/app_instances, app_state, ui și translations | stare observabilă, rutare, notificări |
| Android ↔ Flutter | MainActivity, bridge/RipploMeshPlugin, mesh/native_mesh_bridge, services | canale de platformă, servicii, permisiuni |
| Invitații | messenger_contacts, messenger_invites, contact_card_codec, deep_link_handler | identitate, card și cerere, apoi contact și chat |
| Mesaj local | messenger_messages, saved, handover, mesh_router, mesh_packet | pachet Signal, vecin, inbox, Db, răspuns salvat |
| Mesaj internet | messenger_mobile și internet, simplex/chat, native, relay_pool | SMP, confirmare aplicație, index outbox, lectură independentă în messenger_reads |
| Grup | createGroup, onGroup, fanout, pendingRoster | componență a creatorului, rezultate pe destinatar, sesiuni locale separate |
| Radio | transport/lora, mesh/meshtastic, RadioHistory, RadioAlerts | fragmente limitate, poziții și telemetrie, istoric de până la 100 de texte pe radio |
| Chei | SignalCore, SignalFileStore, SignalPreKeys, messenger_session_upgrade | libsignal 0.108.5, carduri, semnalizarea schimbării sesiunii |
| Apeluri | call_manager, messenger_rtc, simplex/rtc, calls/DirectIce, RtcBridge, DirectMediaService | semnalizare, audio/video, WebRTC și transport local |
| Atașamente | messenger_transfers, direct_document, ChatDocuments, DirectFile | limită inline de 20 MiB, flux separat pentru documente mari |
| XFTP | messenger_xftp, simplex/xftp, XftpFile | fișier criptat, metadate în mesaj, verificare înaintea confirmării |
| Date și restaurare | app_database, database_vault, NativeStore, BackupEngine, RestorePolicy | scrieri criptate, jurnal de restaurare, resetare sesiuni |
| Locație | ChatLocationPlugin, NavigationReadings, BluetoothProximity, PeerRanging, assets/maps | poziție și precizie, orientare, distanță Bluetooth estimată |
| Linkuri și fișiere externe | chat_links, EmbeddedPlayer, PlayerPage, incoming_share_check | conținut extern, consimțământ și cache local |
| Distribuție | app_updater, github_api_cache, ReleaseSource, UpdateEngine | GitHub, hash, semnatar, verificarea versiunii, PackageInstaller |

Fișierele Android de mai sus sunt în android/app/src/main/java/io/github/nahida4479/ripplo. Fișierele messenger_* se află în lib/core. Cele cinci fluxuri GitHub Actions din docs/workflows-upstream sunt arhivate. Nu există flux activ .github/workflows în această bază. Nu am reactivat publicarea upstream.

## Livrare și limitări

APK-ul local folosește programul Dart AOT recompilat și baza binară publică 0.66.102. DEX-ul public a fost păstrat deoarece nu am schimbat sursele Android de producție. Compilarea independentă Kotlin/Java și D8 constituie o verificare suplimentară. Nu este o reconstrucție Gradle de la zero. Semnătura este a aceleiași chei de test, aplicația are același identificator și codul 6702. Actualizatorul trebuie să refuze această versiune egală. Pachetul este pentru laborator, preferabil profil izolat cu date sintetice. Nu dezinstala aplicația care conține datele reale pentru a-l încerca.

Auditul rămâne deschis pentru dispozitive fizice, Gradle/SDK/NDK, integrarea furnizorilor Android, cicluri lungi, radio și verificarea completă a provenienței. Nu s-au efectuat schimbări pe GitHub.
