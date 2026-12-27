# Messenger Ultra — matrice de implementare

## 0.66.168 · verificarea celor opt puncte din [audit](AUDIT-0.66.167.md)

| Puncte | Implementare | Verificare rămasă |
|---|---|---|
| 1 | Confirmare Flutter, pornire repetată limitat și reautorizare | Repornire și Doze |
| 2–4 | Executor separat, recuperare la închidere incompletă, eliminarea bazei temporare | Furnizor lent și oprire Android |
| 5–7 | Buget audio, temporizare GPS și blocarea CPU numai după trimitere acceptată | Două telefoane și măsurarea autonomiei |
| 8 | JobScheduler Android și verificare la reluare, același export și interval minim de 24 h | Dosar SAF, baterie scăzută și repornire |

## După 0.66.166 · restaurare criptată · local

| Domeniu | Probe | Limite |
|---|---|---|
| Restaurare criptată | restore_session_test, restore_continuity_test, RestorePolicyTest, check_restore_journal.py | [Android Keystore, repornire și migrare între dispozitive](docs/RESTORE_RECOVERY.md) de verificat fizic. |

## După 0.66.166 · local

| Domeniu | Probe | Limite |
|---|---|---|
| Recepție la rece | PersistentInboxPolicyTest, inbox_startup_test, lock_test, delivery_recovery_test | Motor nou cu stocare reutilizată și releu simulat. Repornirea Android și conexiunea la releul public necesită verificare pe telefoane. |

## Verificări 0.66.156

| Domeniu | Probe | Limite |
|---|---|---|
| Migrare de grup | group_internet_test, LinkFramesTest | WebRTC local și Opus, Bluetooth și Wi-Fi Direct simulate |
| Media individuală | InboundProgressTest, call_recovery_test | Contoare simulate |
| Recepție și alerte | BackgroundJournalTest, PersistentInboxPolicyTest, buzz_test | Doze pe telefon rămâne de verificat |
| GPS și radar | chat_location_test, live_map_test, find_friend_test | Serviciu Android cu notificare, fără probă GPS pe teren |

## Verificări 0.66.155

| Domeniu | Probe | Limite |
|---|---|---|
| Poziții live, distanță, hartă în chat | live_map_test, chat_location_test, live_position_test | Date de test. Partajare din conversația individuală activă. Fără urmărire în fundal. |
| Traseu auto | live_map_test, live_route_test (date OSRM, © OpenStreetMap contributors) | Interpretarea răspunsului OSRM și confirmarea în interfață. Serviciul public poate fi indisponibil. Recalculare manuală dacă unul dintre puncte se mută peste 35 m. |
| Radar și busolă | find_friend_test, proximity_test | Calibrarea și precizia senzorilor depind de telefon. |
| Notificări și Buzz | settings_navigation_test, buzz_preview_test, buzz_test | Eliminarea bulelor înlocuiește intrarea istorică de mai jos. Vibrația depinde de setările Android. |

## Verificări 0.66.154

| Domeniu | Probe | Limite |
|---|---|---|
| Buzz | buzz_test, buzz_preview_test | Verificare Flutter a limitei și animației. Vibrația fizică necesită test Android. |
| Apeluri | internet_calls_test, call_recovery_test, direct_call_test | Simulare de rețea și canale native. Pauzele reale pe 4G și 5G nu sunt măsurate. |
| Atașamente | direct_document_test, XftpFileTest, xftp_receipt_test | Transferuri directe și XFTP parțial verificate. Funcția depinde de sesiunea activă. |
| Bule | services/chat_bubbles_test și compilare Kotlin | Mesaje recente și răspuns text. Fără paritate completă sau validare pe launcher fizic. |
| Locație și emoji | chat_location_test, signature_menus_test | Live doar în chatul direct activ. |
| Rute private | NostrLoop, teste Bramble și Tor locale | Experimentale. Fără confirmare pe rețele publice sau între telefoane. |

## Verificări locale după 0.66.130

| Domeniu | Probă | Stare |
|---|---|---|
| 02, 32 · Recuperare | LeaseRecoveryTest pe JVM, loturi consecutive, înregistrări vechi, control și confirmări în curs | PASS pentru jurnal, BLOCKED pe telefon |
| 12 · Apel de grup | group_calls_test, refuz urmat de deconectare înaintea invitației. Înainte lista era goală, după corecție rămân doi participanți. Refuzul nu se aplică altei sesiuni. | SIMULATED |
| 34 · Regresii | 34 teste Kotlin pe JVM și 99 teste Flutter în group_calls, inbox_recovery, private_background, background_ui, radio_power, call_recovery. flutter analyze --no-pub fără probleme. | PASS pentru selecția rulată |

Compilarea pluginului Android și a APK-ului, recepția în Doze, fluxurile media și consumul pe dispozitiv rămân neverificate. Testele JVM acoperă componente selectate, inclusiv Inbox.

**Modificări locale după 0.66.115** — 05, 06.1, 06.5, 14, 30–32. Configurația WSS se păstrează local, exclusă din backup. Testul reserve_restore folosește un canal nativ simulat. În repaus fără evenimente native, intervalul de verificare în prim-plan crește după opt verificări fără activitate. Autonomia pe dispozitive rămâne de măsurat.

Verificări locale pe ramura ultra/lean-delivery, înainte de publicare

- Flutter analyze fără probleme. 281 de teste Flutter selectate și 297 de teste JVM Android au trecut. Sunt incluse verificări de compatibilitate pentru datele istorice, fără serviciul Decoy PIN în aplicație.
- Gradle assembleFullRelease a produs local un APK nesemnat org.meshchat.messenger 0.66.115+6715 pentru arm64-v8a. Integritate ZIP și aliniere 16 KiB verificate. Manifestul păstrează MeshService și InboxBootReceiver, fără SecondaryInboxService sau permisiunea specialUse. SHA-256 `9ad46830e4aa8388b5a6a28ca20c4cd1f4a750db8b6527b2e9ded23a54a6c2d7`.
- SIMULATED · delivery_recovery_test a recuperat 80 de confirmări în patru serii BLE/L2CAP cu pierderi simulate. Câte 20 de trimiteri inițiale și 20 de sondări pe serie. Testul de repaus a verificat reducerea frecvenței și revenirea la schimbarea rețelei.
- SIMULATED · group_calls_test a verificat acordul unanim fără pornire automată, refuzul, retragerea, cererea veche, pornirea manuală dublă și redarea arhivei. Înregistrările vechi păstrează expirarea stabilită.
- UNTESTED · Android fizic și GrapheneOS, consumul real de baterie, căderile de rețea la operatori mobili, actualizarea pe un telefon cu profil alternativ. Versiunea și semnarea rămân neschimbate.

**Istoric după 0.66.114** — 05, 06.1, 10, 32 · PARTIAL. SDK-ul Session și rutarea Session au fost eliminate din APK. Bramble și Nostr pot fi configurate și deconectate separat. Nostr este o rezervă WSS pentru text individual în Performance și Balanced. Testele locale folosesc un releu Nostr pe loopback și un motor Signal simulat. Testele pe telefoane și măsurătorile bateriei rămân deschise.

Numerotarea urmărește cerințele originale. **Parțial** indică implementare limitată sau validare incompletă. **Audit** indică lucru rămas, fără garanție de implementare. **Experimental** indică laborator. **Blocat** indică o dependență lipsă. Rezultatele verificărilor punctuale sunt separate în MESSAGE_DELIVERY_AUDIT.md.

| ID | Domeniu și criterii restante | Stare și dovezi |
|---|---|---|
|01|Aplicație Android existentă, identitate, date, compatibilitate și design|Parțial. [0.66.109](VERSIUNE-0.66.109.md) peste 0.66.108, fără schimbări de schemă. Instalarea pe telefon rămâne de verificat|
|02|Audit complet, recepție, backup, restricții de fundal, Doze, IPv4/6, NAT/CGNAT, IP, Wi-Fi, Bluetooth, offline, 2G–5G, restart, apeluri și fișiere|Parțial. delivery_recovery_test, FUNCTIONAL_AUDIT, verificări fizice restante|
|03|Interfețe comune între cele 16 module, fără dublarea stării|Audit. Core, MobileFallback, AppDatabase, MeshBridge și CallManager sunt punctele de integrare|
|04|PQXDH, Double/Triple Ratchet, SPQR, ML-KEM/Braid, ML-DSA-65, hibrid, FS/PCS, QR, rotație, replay, MITM, Keystore, MLS/OpenMLS, SFrame|Parțial. SignalCore existent, evaluare separată pentru noile suite, fără downgrade|
|05|SMP/XFTP, Session onion și swarms, Tor/Arti, Nostr, QUIC, P2P, libp2p, WLAN/Direct/Aware, BT/BLE, Bramble, radio, DTN/BPv7, Reticulum/LXMF. Cozi, hedging, rută reală și failover|Parțial. messenger_handover, messenger_mobile și messenger_saved modificate. Integrare experimentală SimpleX prin Tor cu acord separat, vezi docs/ULTRA_TOR.md. [Nostr Android](docs/ULTRA_PRIVATE_ROUTES.md) experimental pentru text individual. Session onion și swarm, Bramble BSP și fluxuri criptate parțiale. Asociere și rutare opționale. TLS Session și interoperabilitatea pe telefoane rămân de validat. Fără conector în aplicație.|
|06|Analiza și reutilizarea Kryfo cu licență|Audit preliminar în MASTER_PLAN|
|06.1|NIP-44/59, mailbox și chei efemere separate, padding, retenție, catch-up, confirmări per releu, retry și deduplicare|Experimental. NIP-59, NIP-44 și NIP-42 opțional verificate pe releu SDK local. Fără acces la releele Kryfo. Recuperarea paginată și confirmările independente pentru toate releele rămân de realizat.|
|06.2|Onion P2P cu fallback asincron autorizat|Experimental. Text prin SOCKS, serviciu efemer și confirmare Signal. Proxy de laborator, vezi docs/ULTRA_TOR.md|
|06.3|obfs4, Snowflake, WebTunnel, bridges proprii, detectare, memorare și retestare|Parțial. Rotație automată, WebTunnel furnizat manual, verificare Tor offline. Conectivitate reală netestată|
|06.4|Verificări adaptive după activitate, baterie, Doze și rețea, evaluare UnifiedPush|Parțial. Reprogramarea inboxului este independentă de push|
|06.5|Decoy PIN|Retras local după 0.66.115, inclusiv serviciul Android. Datele vechi nu sunt importate în profilul principal. Formatul istoric este păstrat în teste.|
|06.6|Hidden Chats, autentificare separată, eliminare din căutări, previzualizări, export și notificări|Parțial. Ascundere reversibilă, control acces, mesaje și fișiere legate filtrate la export. Verificarea Android completă restantă. [Detalii](docs/ULTRA_VAULT.md)|
|06.7|Burner Rooms, chei, expirare și istoric separat pentru persoane și grupuri|Parțial. Camere individuale și grupuri SimpleX, controlul componenței și confirmări pe destinatar. Test de grup simulat. [Detalii](docs/ULTRA_VAULT.md)|
|06.8|Emergency Wipe PIN local, implicit oprit, autentificat, prevenire accidente, numai date sintetice|Audit|
|06.9|Traducere și transcriere locale, consimțământ, limite de resurse|Audit|
|06.10|Asociere QR, coduri unice temporare, CPace, limitare încercări, revocare, rotație și listă dispozitive|Audit. Invitațiile de contact nu sunt asociere multi-dispozitiv|
|07|Fără server sau cont propriu, Google, API ori abonament obligatoriu. Relee autorizate opționale, mod strict fără infrastructură|Parțial. Modul strict complet rămâne de verificat|
|08|Exact Performance, Balanced implicit și Maximum Privacy. Control rută, Tor, TURN, AI, scanare externă, comutare în sesiune, fail-closed|Parțial. Trei politici globale persistente, test/security_profiles_test.dart. Maximum Privacy permite opțional SMP prin Tor. Proxy testat în laborator, circuit Android neverificat. Apelurile și XFTP rămân suspendate. Fără verificare fizică a traficului. Schimbare blocată în timpul unui apel sau transfer|
|09|Minimizare metadate, padding, izolare, discovery privat, trafic de acoperire, shaping, EXIF, costuri, Nym asincron|Parțial. Protecții media existente, extensii în audit|
|10|Mesh autentificat, store-and-forward, radio extern, text prioritar, limite regionale, plafon solicitat 20 MB, fără video LoRa, SMS numai dacă existent|Parțial. Limita actuală a cadrului radio rămâne 225 × 16 octeți inclusiv antet. Fără SMS reintrodus|
|11|WebRTC, Trickle ICE, pooling, TURN, audio-first, bitrate, jitter, FEC, AEC, Opus, H.264, VP8/9, AV1, DTLS-SRTP, 1080p60/1440p condiționat, handover|Parțial. internet_calls_test, măsurători A/V pe hardware restante|
|12|Apeluri grup, selecție și permisiuni, intrare/reconectare, grilă, speaker, focus, PiP, chat și indicatori|Experimental. [Apeluri locale](docs/ULTRA_GROUP_CALLS.md) și [internet](docs/ULTRA_GROUP_INTERNET.md) cu 3–4 participanți, intrarea celui de-al patrulea, reconectare WebRTC și PiP. Vorbitor activ, focus, chat simultan și probele HW12–HW17 restante|
|13|Conversații, Apeluri, Contacte, Setări. Istoric filtrat, durată, reapelare și gestionare separată a înregistrărilor|Parțial. [Apeluri individuale](docs/ULTRA_CALL_HISTORY.md) implementate în 8626c60. Arhivă separată cu autentificare pentru grupuri. Istoricul apelurilor de grup și probele pe telefoane rămân deschise|
|14|Recorder cu consimțământ, REC, seif, autentificare, redare, ștergere, fără backup, retenție 1/7 implicit/14/30 zile|Experimental. Grupuri mici, acord unanim, pornire manuală separată de către gazdă și oprire la retragere. Arhivă și Opus testate pe gazdă. HW13 și HW14 restante. Apelurile individuale nu au recorder|
|15|Administrator unic transferabil, Moderator, Utilizator, Vizitator. Politici de scriere, membri, interdicții, administrare și apeluri|[Experimental](docs/ULTRA_GROUP_ROLES.md). 4 roluri, 3 politici de scriere, adăugare, eliminare, interdicție și readmitere. Transfer cu acceptare și confirmări pe fiecare dispozitiv, în validare|
|16|Mute 5/30 minute, oră, zi, săptămână, lună. Persistență, sincronizare, ridicare, expirare și panou vizitator|[Experimental](docs/ULTRA_GROUP_ROLES.md). 6 durate, ridicare anticipată, revenire și sincronizare. Repornirea pe dispozitiv rămâne de testat|
|17|Editare/ștergere autentificată distinctă, autor original, atribuire, jurnal protejat, conflicte și permisiuni la recepție|[Experimental](docs/ULTRA_GROUP_ROLES.md). Editare și ascundere text, jurnal local. Administratorul atestă autorul moderării. Fără ștergere distribuită definitivă|
|18|Nume fără rol în chat, glow roșu/verde accesibil, vizitator gri, profil, meniuri, durate și confirmări|[Experimental](docs/ULTRA_GROUP_ROLES.md). Culori și efect discret, roluri în lista membrilor, meniu, contor și confirmarea ascunderii. Profilul complet rămâne deschis|
|19|Monitor compact, scut, undă, avertismente, panou cu profiluri, securitate, transport, privacy, explicații, culori și blocare operații nesigure|Parțial. Monitor animat și panou bilingv în chat direct și grup. Dovezi Signal locale, disponibilitate separată de livrare, conflicte blocate. test/session_key_badge_test.dart. Rămâne validarea Android|
|20|Transfer E2EE în flux până la 5 GB unde posibil, integritate, evaluare BLAKE3, pauză, anulare, reluare, progres, viteză, ETA și rută|Parțial. file_transfer_test. Fără promisiune de 5 GB|
|21|Zonă privată, scanare, carantină, MediaStore, Documents/Messenger pe tip, Pictures, Movies, Music și Download. Excludere seif și conținut ascuns|Audit. Fără activarea exportului implicit înaintea izolării|
|22|Exact PDF, fotografii, video, audio, Word, Excel și EPUB. Offline, zoom, navigare, căutare, text, fără macrocomenzi|Parțial. document_view_test. Cele șapte categorii nu sunt validate integral|
|23|Media3, YouTube, TikTok, Facebook, fullscreen, PiP, subtitrări, sunet, viteză, seek, reluare, consimțământ și fallback oficial|Parțial. video_preview_test|
|24|Plus animat în X, recente și cameră, exact Galerie, Fișiere și Locație|Parțial. composer_panel_test|
|25|Locație curentă/manuală, precisă/aproximativă, fixă/live 15 min, 1/8/24 ore, oprire, consimțământ și hărți|Parțial. ChatLocationPlugin, live nevalidat|
|26|AI violet, local sau OpenRouter opțional, cheie protejată, modele, streaming, rezumate, traducere, corectare, analiză și transcriere. Acord contextual, Markdown sigur, copiere, regenerare și draft|Audit|
|27|Threat Guard offline, tip real, extensii, semnături, macrocomenzi, arhive bornate, phishing și linkuri, AI, VirusTotal opțional, cinci stări și carantină|Parțial. link_guard.dart verifică local cinci indicii URL înainte de deschidere și previzualizare. Scanarea fișierelor și reputația rămân de implementat|
|28|Seif, evaluare SQLCipher, chei distincte, fișiere/cache/miniaturi, biometrie, PIN, auto-lock, capturi, clipboard, loguri și migrare|Parțial. Notițe și fișiere criptate până la 20 MiB per fișier. Previzualizare internă foto, video, PDF și text. Selectorul, redarea Android și Keystore necesită validare fizică. [Detalii](docs/ULTRA_VAULT.md)|
|29|Backup criptat local, export, parolă, integritate, migration, rollback, excluderi, restaurare pe alt telefon|Parțial. Verificarea rolurilor după restaurare în group_authority_test și restore_continuity_test. Fără restaurare hardware|
|30|Graphite, AMOLED, luminos și teme existente, bule, avatar, navigare, haptic, antet și composer adaptiv|Parțial. Interfața existentă păstrată|
|31|Setări pentru profil, securitate, privacy, transport, apeluri, transferuri, Threat Guard, AI, date, aspect, licențe și actualizări|Parțial. settings_navigation_test. Modulele absente nu au butoane|
|32|Android, GrapheneOS fără Google, tablete, memorie, baterie, date, permisiuni, procese, cozi și migrare|Parțial. Recuperare locală testată, matrice OEM restantă|
|33|Revizuire API, licențe și maturitate Signal, SimpleX, Session, Bramble, Tor, Kryfo, Threema, Meshtastic, Reticulum, LXMF, Nym, libp2p, UnifiedPush, OpenMLS, WebRTC, Media3, SQLCipher|Audit preliminar. Tor Android și IPtProxy necesită audit înaintea distribuirii|
|34|Teste unitare, integrare și E2E pentru fiecare rând, stări negative, offline, migrare și compatibilitate, date sintetice|Parțial. CI a trecut 1.237 teste Flutter, 23 de stres și istoric și 9 Python. Validarea fizică rămâne blocată|
|35|Verificări statice, dependențe, licențe, manifest, secrete, loguri, migrații, roluri, rutare, audit independent|Parțial. SECURITY.md și THREAT_MODEL.md|
|36|Versiune, cod, semnătură originală, Actions, ARM64, upgrade, SHA-256, reproductibilitate, SBOM, README, changelog și GitHub Release|Parțial. ARM64 nesemnat și teste JVM în CI, SBOM al versiunii de bază. Lansarea este blocată până la validarea fizică și de securitate|
|37|Ordine de implementare, jurnal, decizii și porți de acceptare|Parțial. MASTER_PLAN.md și matricea curentă|
|38|Raport final cu rezultate, limitări și link verificat|Parțial. Fără lansare Ultra|

### Recepție după 0.66.109 · 02, 05, 32, 34

SIMULATED în test/delivery_recovery_test.dart. Semnal absent, citire de evenimente eșuată și eroare de flux în fundal cu trecere la verificarea periodică. Sunt verificate salvarea locală, o singură notificare, confirmarea și oprirea verificărilor la dezactivare. Restricțiile producătorilor și comportamentul pe dispozitive nu sunt validate.

PARTIAL pentru 02, 05 și 32. U-D06 și U-D07 au trecut testele cu stocare simulată. Proba cu SMP local și libsignal verifică eroarea tranzitorie la fiecare capăt. Stocarea fizică Android și GrapheneOS rămâne neverificată.

PARTIAL pentru 02, 05, 32 și 34. [Testul de recepție pe SMP local](tool/simplex/inbox_wakeup_test.dart) a reprodus întârzierea pe v0.66.109 și a trecut de patru ori pe implementarea corectată. În [audit](MESSAGE_DELIVERY_AUDIT.md) sunt separate evenimentele simulate de transferul nativ și de verificările cu libsignal.

### Continuitate · ultra/restore-continuity

| Cerințe Ultra | Verificare | Stare |
|---|---|---|
| 02, 05, 32 | U-B04, două instanțe SimpleX și releu SMP local, confirmare blocată la destinatar, repornire Core cu istoric păstrat | PARTIAL, fără repornire Android |
| 04, 06.10, 28, 29 | U-B01, U-B03, retragerea linkurilor importate, reluarea migrării la 9 întreruperi, fără retransmiterea automată a istoricului | SIMULATED |
| 28, 29, 30 | U-B02, mascare, refuzul ferestrei nesecurizate și protecție comună a ecranelor | SIMULATED |
| 34, 35 | [Audit și reproducere](NETWORK_HANDOVER_BACKUP_AUDIT.md), [limite](THREAT_MODEL.md), [instrucțiuni](SECURITY.md) | PARTIAL, lipsesc testele pe telefoane |
| 05, 08 | Session, asocierea certificatului primului salt cu un nod din director, verificare HTTPS locală în PeerRoutesTest | PARTIAL, amprentă verificată separat, fără test public |
| 05, 08, 10 | Bramble 0.1, TLS reciproc, SOCKS5 și onion per contact, izolare în Maximum Privacy | PARTIAL, tunel local simulat, fără pereche oficială Briar sau Tor public |
| 05, 10 | Test Bramble pending-contact pe Tor, link Briar, port 80 și taguri | PARTIAL. Loopback și verificare independentă a 64 de adrese. Telefon și client oficial BLOCKED. Sincronizare Briar neimplementată |
| 05, 35 | Actualizare la cerere din sursă TLS semnată de nodul Session | PARTIAL. Verificator și utilitar testate local, furnizor public UNTESTED |
| 05, 10 | Briar ContactExchange v1, BDF, negociere și sincronizare text în sesiunea inițială | PARTIAL. Probe JVM cu două instanțe locale, BDF upstream, verificare JDK. Fără client oficial pe telefon sau reconectare persistentă |
| 05, 35 | Distribuție automată TLS Session pe nod real | BLOCKED. HTTP 503 la seed1–3 și lipsa unei surse de rotație semnate de operator |
| 05, 10, 32 | Reluare Briar, istoric și coadă offline | PARTIAL. Test local de reconectare pe socket și simulare Flutter. Android Keystore și Tor real necesită validare |
| 05, 10, 34 | Oferte BSP și recuperare texte eligibile | PARTIAL. Test local cu codec-uri oficiale, probe cu două telefoane prin Tor blocate de lipsa dispozitivelor |
| 05, 20, 32, 34 | Briar 0.3, media, expirare și reluare | PARTIAL. Probe locale BDF/BSP și SOCKS simulat. Sunt necesare dispozitive Android și Tor real |
| 05, 20, 32, 34 | Grupuri private Briar și fișiere reluabile | PARTIAL. Rol invitat, BDF/BSP local, grupuri text. Fragmentare Messenger negociată, 1 MiB, reluare simulată după repornire. Probe Android și Tor cu clientul oficial în așteptare. |
| 02, 05, 20 | Confirmare XFTP după salvare și recuperare după eșecul cozii | PARTIAL. xftp_receipt_test și XftpFileTest. Necesită probă cu releu real și relansare Android. |
| 05, 20 | Pauză și reluare bilaterală Messenger peste Bramble | SIMULATED. native_nostr_test păstrează pauza după reinițializare și verifică ACK întârziat. 1 MiB, fără suport în clientul oficial. |
| 21, 27 | Threat Guard pentru exporturi | PARTIAL. file_guard_test și document_view_test. Metadate ZIP limitate, semnături simple, avertizare pentru conținut activ. Fără analiză completă a fluxurilor mari sau reputație externă. |
| 28, 32 | Finalizarea unei ștergeri confirmate în seif | SIMULATED. private_vault_test injectează erori de ștergere a conținutului și a metadatelor. |
| 36 | Metadate GitHub ARM64, URL, canal și SHA-256 | PARTIAL. check_update_assets pe ciorna și răspunsul public arhivate pentru 0.66.114. Actualizarea versiunii viitoare rămâne netestată. |
| 5, 10 | Chat individual prin sesiunea Bramble nativă | PARTIAL. PeerRoutesTest verifică fluxul BSP între două sesiuni locale. native_nostr_test simulează canalul Flutter. Livrarea prin Tor între telefoane rămâne netestată. |
| 15 | Creator grup privat Briar | PARTIAL. createBriarGroupRestartAndExchangePosts testează invitația, reluarea, acceptarea, refuzul și postările. Selectorul de contacte este testat local. |

### Simplificare locală, fără distribuție

- Etapă anterioară, înlocuită de actualizarea de mai sus. Android nu înregistra pluginul Nostr și respinge Session în PeerRoutesPlugin. Asocierea Bramble rămâne accesibilă. Nu s-au modificat schema, identitățile sau versiunea.
- 02, 34 · SIMULATED. În delivery_recovery_test, 4 serii × 20 de confirmări BLE/L2CAP recuperate cu 80 de transmisii originale și 80 de verificări. În private_routes_test, pentru 100 de contacte fără asociere, 400 de consultări solicitate în 60 de cicluri în loc de 6.000. Fără măsurare fizică a bateriei.
- flutter analyze fără probleme. 107 teste Flutter în 9 suite și 292 teste Gradle testFullReleaseUnitTest fără eșecuri. Tor public, schimbarea rețelelor pe telefoane, Doze și consumul pe dispozitiv rămân de verificat.
| 02, 10, 32 | Recepție persistentă cu MeshService, BOOT_COMPLETED și inbox criptat | PARTIAL. InboxTest și PersistentInboxPolicyTest pe JVM, 297 teste Gradle și 83 Flutter. Fără ADB, Doze sau test real după restart. După pornirea la rece, recepția automată acoperă transporturile locale eligibile. |

## După 0.66.168 · local

| Domeniu | Probe | Limite |
|---|---|---|
| Mesaje text blocate pe legături locale | offline_queue_test, outbox_regression_test, restore_continuity_test, outbox_view_test și core_msgs_test, 84 de teste trecute | Simulare de legătură revenită fără semnal nou, reîncărcare din stocare, pauză, retrimitere manuală, evitarea duplicatelor și temporizarea reîncercărilor. Testarea pe Android fizic rămâne deschisă. |
| Recuperare internet pentru mesaje text individuale | 102 teste trecute în reserve_restore, simplex, native_nostr, private_routes, offline_queue și outbox_regression. Analiza Flutter fără probleme. | Transporturi simulate. Verificate respingerea SimpleX, reîncercarea, trecerea la Nostr, salvarea la destinatar, confirmarea și închiderea unei conexiuni întârziate. Rămân probele pe telefoane cu relee reale. |

## După 0.66.169 · Nostr

| Domeniu | Probe | Limite |
|---|---|---|
| Repornire cu un mesaj în așteptarea confirmării | Înainte de remediere, două trimiteri. După remediere, o singură trimitere înainte de termen și reluare automată la revenirea în prim-plan după expirare. 115 teste Flutter trecute în șapte suite, analiză fără probleme. | Instanțe de test, rețea simulată și termen expirat simulat. Rămâne proba cu Android și relee reale. |

## 0.66.171 · urmărirea auditului 0.66.170

| Puncte | Implementare | Verificare |
|---|---|---|
| 1, 4, 8 | Termen Nostr, prioritate pentru recepția SimpleX, interval de întreținere adaptat | reserve_restore_test, simplex_test. Măsurarea energiei pe telefon rămâne necesară. |
| 2, 6 | Estimare temporară pentru GPS și arbitrarea retransmiterilor audio | chat_location_test, group_internet_test. Mai trebuie testată comutarea cu două dispozitive. |
| 3, 7 | Reverificarea motorului din fundal și reprogramarea după erori de scriere | PersistentInboxPolicyTest, BackupRotationTest. Rămâne validarea programării Android. |
| 5 | Curățarea metadatelor de transport la restaurare | restore_continuity_test. Migrarea fizică rămâne de verificat. |

### După 0.66.171 — modificări locale

| Funcție | Implementare | Verificare |
| --- | --- | --- |
| Nostr pentru grupuri | Acord separat per contact verificat, text, controlul apartenenței și confirmări individuale | reserve_restore_test, group_membership_test |
| Recuperare automată | Respingere SimpleX, coadă persistentă, reluare în fundal la schimbarea rețelei și după repornire | reserve_restore_test cu transport simulat. Doze și releele reale rămân de verificat. |
| Atașamente Nostr | Permisiune separată, 6 KiB per fragment, patru pe lot, confirmare după salvare, reluare și curățare la restaurare | reserve_restore_test, restore_continuity_test, NostrLoop pe două relee locale. Traficul real Android rămâne de măsurat. |
| Briar și Bramble | Reîncercare fără resetarea termenelor la reconectare automată | native_nostr_test, BrambleExchangeTest, PeerRoutesTest, BSP și BDF upstream. Interoperabilitatea completă cu aplicația oficială rămâne deschisă. |
| Tor Onion P2P | Anularea conexiunilor vechi și ignorarea răspunsurilor întârziate | tor_extensions_test și 64 de adrese de test comparate independent. Tor public rămâne de verificat. |
| Wi-Fi, Bluetooth, LoRa | Validarea rutei și a destinatarului la reluare, rezervă radio după eșecul unei legături locale | transfer_handover_test, simplex_test, internet_routes_test, verificări Kotlin și formate Meshtastic. Hardware fizic neverificat. |
| Grup privat Briar | Creator cu până la patru contacte, invitație reluabilă, aderare și ieșire din ambele roluri | BrambleExchangeTest, CheckBriarWire și native_nostr_test. Rămâne verificarea cu Briar Android. |
| Recepție Onion | Invalidarea conexiunilor la schimbarea rețelei, revocare și izolarea erorilor de salvare | tor_extensions_test și tor_native_test cu SimpleX nativ, SMP și proxy SOCKS locale. Tor public rămâne nevalidat. |
| Răspunsuri Briar | Citat și referință semnată, validarea grupului, reluare deterministă | BrambleExchangeTest cu trei invitați sintetici, native_nostr_test și CheckBriarWire. Testele pe telefoane rămân deschise. |
| Confirmare Onion pierdută | Retransmitere SMP și deduplicare după salvarea la destinatar | tor_native_test trecut cu SimpleX nativ, SMP și proxy SOCKS locale |
| Invitații multiple Briar | Pseudonim comun opțional pentru asocieri noi, selecție și distribuție prin creator | briar_panel_lifecycle_test, briar_multi_test și BrambleExchangeTest. Verificări locale. |
| Fișiere în grup | Extensie Bramble negociată între instanțe Messenger, 1 MiB, progres și integritate la export | Teste de ordine inversă, reluare, fragmente modificate și nume nesigure. Clientul oficial nu implementează extensia. |
| Invitații Briar cu text | Notă opțională în invitație, păstrată la retransmitere | CheckBriarWire, briar_panel_lifecycle_test și BriarTorLab. Validatorul oficial a acceptat invitația temporară 0.1 și refuzul după restart. Rămâne proba cu aplicația pe Android. |
| Tor Onion P2P izolat | Asociere, confirmări, sesiune restaurată, atașament privat temporar, grup și revocare | Circuite reale pe relee loopback, fără ieșiri. Tor public blocat la 5%, aplicația oficială Android neverificată. |
| Recuperare la pornirea Tor | Repornire limitată și verificarea punții la termen | Teste Flutter trecute. Tor public blocat în mediu |
| Bramble upstream | Fluxuri bidirecționale cu implementarea oficială, BSP și BDF | Test JVM trecut după stabilirea cheilor. Asocierea cu Briar Android rămâne de testat |
| Punți Tor | Progres, rotație limitată și validare WebTunnel | obfs4 2%, Snowflake 10%, WebTunnel verificat local |
| Bramble Record | Clase upstream pentru citire și scriere | Probă bidirecțională JVM trecută. Briar Android neverificat |
| Continuitate Bramble | Cadre de menținere și verificarea stării Tor înainte de deconectare | Cadre acceptate în ambele sensuri cu clase upstream. 96 s fără mesaje urmate de confirmări în Tor izolat. Doze și Briar Android rămân de verificat |
| Tor Android | Circuit și port verificate în aceeași comandă GETINFO | Laboratorul Tor izolat a trecut cu TorControlConnection. Verificarea publică rămâne blocată |
| Grupuri Briar | Disponibilitate separată pentru invitații, grupuri și extensia de fișiere | Probe cu BDF upstream, revizie veche, reluare și mesaje private trecute. Clientul oficial Android încă neverificat |
| Reluare BSP | Revizie persistentă, citire formate vechi și confirmare după scriere | Testate inclusiv eroarea de stocare, retransmiterea și anunțurile întârziate |
| Tor la schimbarea rețelei | Preferințe în memorie și rotație după tor_config | Teste Flutter trecute. Nu se confirmă accesul la Tor public |

Briar BSP și Tor — test de retransmisie a fotografiei după pierderea confirmării cu bibliotecile Bramble și test de rotație la expirarea controlului pentru obfs4, Snowflake și WebTunnel. Validarea pe telefoane și rețeaua publică rămâne deschisă.

Briar ContactExchange v1 permite înregistrări suplimentare de aceeași versiune, cu validarea strictă a identității unice. Testul separat de negociere Onion a trecut în laboratorul izolat. Validarea pe dispozitive cu aplicația oficială și punți publice rămâne deschisă.

Validatorul oficial PrivateMessageValidator a acceptat în testul JVM patru înregistrări generate de Messenger și a respins înregistrarea invalidă. Accesul Tor public și funcționarea cu aplicația oficială Android rămân neconfirmate.
