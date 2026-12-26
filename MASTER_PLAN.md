# Messenger Ultra — registru de lucru

## 0.66.168 · verificarea celor opt puncte din [audit](AUDIT-0.66.167.md)

| Puncte | Implementare | Verificare rămasă |
|---|---|---|
| 1 | Confirmare Flutter, pornire repetată limitat și reautorizare | Repornire și Doze |
| 2–4 | Executor separat, recuperare la închidere incompletă, eliminarea bazei temporare | Furnizor lent și oprire Android |
| 5–7 | Buget audio, temporizare GPS și blocarea CPU numai după trimitere acceptată | Două telefoane și măsurarea autonomiei |
| 8 | JobScheduler Android și verificare la reluare, același export și interval minim de 24 h | Dosar SAF, baterie scăzută și repornire |

## După 0.66.166 · restaurare criptată · local

Importul verifică arhiva și cheile pe dispozitivul nou. Profilul anterior se recuperează automat înainte de confirmarea internă. Urmează [testarea pe două telefoane](docs/RESTORE_RECOVERY.md).

## După 0.66.166 · recepție după repornire · local

Pornirea serviciului Android verifică identitatea și poate inițializa abonamentele SimpleX fără fereastră. Configurarea și restricțiile profilului rămân active. [Scenarii de validare](PERSISTENT_INBOX.md). Rămân de verificat pe dispozitive pornirea la rece, deblocarea, Doze, reconectarea la relee reale și consumul bateriei.

## 0.66.156 · Test

Recepția în fundal, recuperarea media, migrarea apelurilor de grup și locația live sunt integrate. Rămân de verificat pe dispozitive fizice pauzele la schimbarea rețelelor, consumul în Doze și comportamentul GPS cu ecranul stins. Vezi [notele versiunii](VERSIUNE-0.66.156.md).

## 0.66.155 · Test

- Contacte include radar cu orientare magnetică și harta pozițiilor live. Harta mare se poate deschide și direct din cardul live. Poziția proprie cerută pentru măsurare rămâne locală.
- Distanța directă și direcția se calculează local. Traseul auto opțional trimite ambele puncte către OSRM numai după confirmare, în afara profilului Maximum Privacy. Verificarea pe două telefoane și validarea pe teren rămân deschise.
- Bulele Android au fost eliminate. Buzz folosește trei serii a câte trei impulsuri. Previzualizarea video se încarcă la cerere fără dialog suplimentar. Platforma poate vedea IP-ul și identificatorul clipului.

## 0.66.154 · Test

- Buzz individual cu trei impulsuri, limită de 5 secunde și animație în interiorul butonului.

- Apeluri individuale. Recuperarea folosește acordul ambelor telefoane, starea fluxului media și durata fără date autentificate. De măsurat pe dispozitive durata pauzei la schimbarea rețelei.
- Setări → Conversații. Acceptarea ofertelor de atașamente este opțională, limitată la 100 MiB și dezactivată în Maximum Privacy. Fișierele directe sunt locale și nu migrează automat la restaurare.
- Bule Android. Acces separat la istoricul recent și răspuns în sesiunea deblocată. Rămân de verificat lansarea la rece, afișarea avatarului în launcher și paritatea cu ecranul complet.
- Locație live în conversația directă deschisă, categorii emoji animate, reconectare Briar, publicare onion și Nostr cu mai multe relee. Urmează verificări pe două telefoane.

## Livrare și apeluri după 0.66.130 · local

- 02, 32 · La trecerea în fundal între două loturi, continuăm recuperarea înregistrărilor cu confirmare cât timp politica serviciului o permite. Înregistrările vechi și de control așteaptă revenirea în prim-plan.
- 12 · Un refuz deja primit pentru invitația exactă permite deconectarea invitatului fără blocarea celorlalți. Se verifică în continuare identitatea, apartenența și permisiunile.
- 34 · De verificat pe Android cu două telefoane pentru coadă și trei pentru apel, cu ecran blocat, cu serviciul pornit și oprit și cu pierderea rețelei după refuz. Fără publicare.

## Prioritate actuală · simplificare locală după 0.66.115

Transporturile păstrate sunt SimpleX SMP/XFTP, Tor, Briar/Bramble, Wi-Fi, Bluetooth și Meshtastic/LoRa. WebRTC rămâne pentru apeluri. Session este scos din APK. Păstrăm testele izolate, cheile deja stocate și interpretarea chitanțelor istorice. Nostr este o rezervă opțională pentru texte individuale după eșecul SimpleX și al rutelor locale eligibile. Configurarea este manuală pentru fiecare contact verificat. Se reia local după repornire, cu verificarea identității și a politicii curente. Maximum Privacy exclude această conexiune directă. Planurile mai vechi de extindere a transporturilor sunt amânate.

Decoy PIN este retras. Secțiunile anterioare despre acest profil descriu istoricul proiectului. Datele vechi rămân criptate, fără interfață de acces. Înainte de distribuire trebuie comunicat că informațiile necesare din acel profil trebuie salvate din versiunea veche. Secure Vault, conversațiile ascunse și camerele temporare rămân separate.

Înregistrarea de grup necesită pornire manuală după acordul tuturor. Arhiva păstrează regulile de acces și expirare. În conversații, detaliile de livrare sunt disponibile la atingere și în informațiile mesajului. Setările tehnice sunt grupate în Avansate. Vizualizarea documentelor Office rămâne o extracție locală de text la cerere. Nu adăugăm un motor Office, servicii AI externe, scanări externe sau transporturi suplimentare.

Validarea prioritară urmărește recepția pe telefon blocat, pierderea confirmărilor, indisponibilitatea releelor, autonomia și schimbarea rețelei pe două telefoane. Fără publicare în această etapă.

Baza verificată este v0.66.108+6708, d5b8c5c. Lucrul începe pe ramura ultra/communications. Distribuirea rămâne separată de compilarea de verificare. Vezi [matricea celor 38 de capitole](IMPLEMENTATION_MATRIX.md), [modelul de amenințări](THREAT_MODEL.md) și [politica de securitate](SECURITY.md).

## Ordinea implementării și criteriile de trecere

1. **Audit și fiabilitate, în curs.** Reproducerea pe Bluetooth, recuperarea SimpleX după erori locale, verificarea copiilor, a apelurilor și a transferurilor. Inventar generat cu `python3 tool/functional_inventory.py /tmp/inventory` la nivelul primei intervenții. 240 de surse (141 Dart, 99 Kotlin/Java), 4.384 de declarații de funcții, 532 puncte interactive, 75 setări, 320 referințe la punți și temporizatoare. Cele trei limite de parsare din DirectMediaService.kt și RadioInbox.kt necesită control manual. Aceste numere descriu analiza sintactică. Auditul funcțional anterior este în FUNCTIONAL_AUDIT.md.
2. **Identitate și rute.** Identitatea și sesiunile existente din SignalCore preced orice asociere de adresă. Messenger Core deține istoricul, coada și confirmările. Înainte de adăugarea unui transport se cer legare autentificată, limite de trafic, deduplicare între rute, oprire la revocare și teste între versiuni. Separarea celor trei politici de securitate trebuie aplicată și la reluări, transferuri și apeluri.
3. **Confidențialitate și interoperabilitate.** Verificare licențe, infrastructură permisă, compatibilitate Android fără Play, consum, izolarea cheilor și metadate înaintea integrării. Kryfo, revizia 3fa424a8, GPL-3.0, README, THREAT_MODEL, engine/nostr.go și engine/onion_conn.go au fost consultate preliminar. Reținem distincția între progresul abonamentelor, conectarea la relee și livrare. La schimbarea politicii, vechile conexiuni trebuie invalidate înainte de redeschidere. Fără copiere de cod, utilizare a releelor private sau revendicare a interoperabilității.
4. **Media și grupuri.** Verificarea SDP/ICE și a stărilor microfonului și camerei precede extinderea la grupuri. Rolurile și perioadele de restricție trebuie validate la recepție înainte de expunerea comenzilor. Înregistrarea depinde de acordul participanților și de stocarea izolată.
5. **Fișiere și date.** Integritate înainte de export, carantină înainte de MediaStore, izolare locală înainte de profiluri alternative și export. AI și verificări externe numai cu consimțământ separat.
6. **Interfață și publicare.** Stările afișate trebuie să provină din implementare. Verificare RO/EN, accesibilitate, teste reale între două dispozitive, audit independent pentru protocoale experimentale, verificarea upgrade-ului și semnăturii înainte de publicare. Nicio resetare a datelor sau schimbare de cheie.

## Livrarea finală Messenger Ultra

După încheierea implementării și validarea criteriilor de mai sus, publică sursele și versiunea finală în `lwxifer10000/Messenger-`. Etapele intermediare rămân locale.

1. Verifică ultima versiune disponibilă pe GitHub, incrementează versiunea și codul Android și actualizează CHANGELOG. Confirmă că GitHub Actions a compilat și testat commit-ul candidat.
2. Semnează APK-ul ARM64 prin procedura existentă. Verifică-l cu `tool/verify_signed_update.py` față de APK-ul anterior de încredere și testează instalarea peste versiunea anterioară cu date sintetice.
3. Publică tag-ul și GitHub Release pentru același commit, cu APK-ul semnat, SHA-256 și notele versiunii. Verifică din clientul anterior detectarea actualizării, descărcarea și integritatea fișierului publicat. Consemnează linkurile și rezultatele.

## Reluarea verificărilor

Folosește Flutter 3.50.1, JDK 21, fusul orar Europe/Warsaw pentru imaginile de referință, apoi `flutter pub get --enforce-lockfile`, `flutter analyze --no-pub`, `TZ=Europe/Warsaw flutter test --no-pub -j2`. Pentru laborator, tool/simplex/signal_delivery_test.dart necesită două procese JVM, libsimplex nativ și un SMP de test. Testele de defecte sunt în test/delivery_recovery_test.dart. Rezultatele acestei etape sunt în MESSAGE_DELIVERY_AUDIT.md. Actualizează matricea după fiecare etapă, cu domeniul exact al dovezii.

## Etapa 1 — actualizare

- 749e78a repară recuperarea confirmărilor locale și jurnalizarea răspunsurilor SMP. e716f9b adaugă avertismentele locale pentru URL. 464ed96 înregistrează planul și inventarul versiunii de bază. 9f6eebd și e830cfe introduc verificarea automată a regresiilor pe ramurile tehnice, separat de semnare și publicare.
- [Indexul surselor](docs/ULTRA_SOURCE_INDEX.tsv) și [indexul interacțiunilor](docs/ULTRA_UI_INDEX.tsv) provin din tool/functional_inventory.py după adăugarea filtrului de linkuri. Au rezultat 241 de surse, 4.386 de funcții, 532 puncte interactive și 75 referințe la setări detectate sintactic. Numărul de referințe nu reprezintă opțiuni distincte. Starea UNTESTED din index semnifică lipsa unei dovezi individuale pentru exact acel element, chiar când un test al ecranului a trecut.
- Următoarele verificări prioritare sunt recepția pe perechea afectată, restaurarea pe alt dispozitiv, migrarea sesiunilor, restricțiile de fundal și auditul rutelor de rețea. Nu aplica o etichetă globală de securitate pe baza unui test al transportului.

### Punct de reluare

[CI Flutter și stres](https://github.com/lwxifer10000/Messenger-/actions/runs/50929317951) și [compilarea Android ARM64](https://github.com/lwxifer10000/Messenger-/actions/runs/50923747555) au trecut pentru aceleași surse de aplicație. Fluxul de regresii folosește Debian 13 cu instrumentele native și fonturile necesare. [Matricea pentru telefoane](docs/ULTRA_DEVICE_MATRIX.md) rămâne blocată fără dispozitive. Versiunea de test [0.66.109](VERSIUNE-0.66.109.md) include remedierile din etapa 1 și avertismentele locale pentru linkuri. Restul modulelor rămân în stadiile din matrice.

## După 0.66.109 · recepția fără evenimente native

În ramura ultra/receipt-recovery, două simulări au depășit limita de 4,5 secunde înainte de corecție. O a treia a produs o excepție asincronă la eroarea fluxului în fundal. După corecție, verificarea periodică a inboxului funcționează și fără ascultător. Eșecurile citirii evenimentelor au reîncercări separate și un contor local wakeErrors. Cele trei teste au trecut individual. Sunt necesare în continuare probe Android în Doze și pe telefoanele afectate.

### Jurnalul SimpleX și confirmările

U-D04–U-D07 sunt documentate în [auditul livrării](MESSAGE_DELIVERY_AUDIT.md). Testele acoperă recuperarea după eroarea primei scrieri și cererea autentificată de retransmitere după eșec persistent. Au trecut verificările locale, inclusiv testul nativ pe SMP local cu injecție de erori la ambele capete. Urmează testarea pe dispozitive a stocării reale, a restricțiilor de fundal și a revenirii după repornire.

### Punct de reluare · ultra/receipt-recovery

[CI Flutter](https://github.com/lwxifer10000/Messenger-/actions/runs/50936343447) a trecut pe 3ddfe9f cu analiza, 1.244 teste Flutter, 23 teste separate de stres și 9 teste Python. [CI Android](https://github.com/lwxifer10000/Messenger-/actions/runs/50936343539) a compilat varianta fullRelease ARM64 fără semnare și a trecut testele JVM. d6681ac adaugă exclusiv proba diferențială locală și documentație. Testul a eșuat pe v0.66.109 și a trecut de patru ori pe implementarea nouă. Nu există modificări de producție după compilarea 3ddfe9f.

Versiunea distribuită rămâne 0.66.109. Probe necesare pe dispozitive în docs/ULTRA_DEVICE_MATRIX.md, în special HW02, HW03, HW05 și HW06. Pentru incidente noi se compară rapoartele voluntare de pe ambele telefoane, inclusiv wakeErrors, storageErrors, pendingInbox și pendingReceipts. Un contor nu dovedește singur cauza unei probleme.

### Punct de reluare · ultra/restore-continuity

U-B01–U-B04 în [auditul de restaurare](NETWORK_HANDOVER_BACKUP_AUDIT.md). Repornirea normală poate recupera confirmările restante. Importul unui istoric nu trebuie să retransmită acțiuni vechi. Verificarea locală acoperă nouă puncte de întrerupere și două scenarii SMP repetate de trei ori.

Pe c7e58c5, [CI comunicații](https://github.com/lwxifer10000/Messenger-/actions/runs/50940581094) a trecut analiza, 1.258 de teste Flutter, 23 de teste de stres și 9 teste Python. [CI Android](https://github.com/lwxifer10000/Messenger-/actions/runs/50940581058) a trecut compilarea fullRelease ARM64 fără semnare și testele JVM. Ulterior s-au modificat numai teste și documentație. Testele suplimentare au rulat local, inclusiv 22 de teste Flutter de restaurare și ecrane de recuperare în configurația finală.

Înainte de distribuție sunt necesare probele cu SAF, Keystore și migrarea între dispozitive de test, urmate de confirmările pe Bluetooth și rețea mobilă. Ramura nu schimbă versiunea, semnarea sau canalul de actualizare.

### Etapa 13 · ultra/call-history

[Apeluri recente și previzualizări](docs/ULTRA_CALL_HISTORY.md). 8626c60 adaugă navigarea, jurnalul apelurilor individuale și reapelarea. [CI comunicații](https://github.com/lwxifer10000/Messenger-/actions/runs/50945050579) a trecut analiza, 1.263 de teste Flutter, 23 de stres și 9 Python. [CI Android](https://github.com/lwxifer10000/Messenger-/actions/runs/50945050663) a compilat fullRelease ARM64 fără semnare (87,4 MB) și a trecut testele JVM. Ulterior s-au adăugat doar teste și documentație. Pe eac16a0 au trecut local analiza, verificarea formatării, 186 de teste selectate și proba nativă SMP cu media simulată. Testele locale și CI se suprapun.

Rămân HW11 pe două dispozitive, apelurile de grup și înregistrarea cu acordul participanților. Modificările sunt pe ramura de dezvoltare, fără schimbarea versiunii 0.66.109 sau a cheii de semnare.

## Etapa apelurilor locale de grup

Pe ramura ultra/group-calls, după istoricul individual, 969e031 adaugă componentele Android, b47c488 leagă apelul de conversație, iar b3c429b și 63e8e86 acoperă retragerea, expirarea acordului și arhivele parțial ilizibile. [Specificația de laborator](docs/ULTRA_GROUP_CALLS.md) delimitează testele efectuate de probele HW12–HW14. Criteriul de promovare include verificarea pe telefoane, auditul independent al semnalizării și verificarea rutelor. Înainte de extinderea la internet, trebuie proiectată schimbarea autentificată a componenței, cu distribuție nouă de chei și acord nou la fiecare modificare. Înregistrarea nu se extinde implicit asupra apelurilor individuale.

## Etapa apelurilor de grup prin internet

Ramura ultra/group-internet continuă 1580f9f. Commitul 4f30d9d adaugă negocierea Signal prin SimpleX, legături WebRTC separate, refacerea canalelor și admiterea celui de-al patrulea membru. Commitul 9c5e170 adaugă selectorul de rețea, votul în interfață și Picture-in-Picture. [Raportul etapei](docs/ULTRA_GROUP_INTERNET.md) completează limitele primei implementări locale. Pentru promovare sunt necesare probele HW15–HW17 și verificarea independentă a admiterii și a rutelor de rețea.

## Etapa rolurilor de grup

Ramura ultra/group-roles extinde 0.66.110 cu decizii ordonate de administrator, cereri de la moderatori, restricții cu termen, verificări la recepție și moderare atribuită a textelor. [Raportul](docs/ULTRA_GROUP_ROLES.md) descrie limitele și pașii de test. Transferul și recuperarea sunt descrise mai jos.

## Etapa gestionării membrilor

Adăugarea și eliminarea membrilor, interdicțiile și readmiterea folosesc același flux de decizii autentificate. [Raportul etapelor de grup](docs/ULTRA_GROUP_ROLES.md) descrie întârzierile de sincronizare, invitațiile fragmentate și limitările privind clienții vechi. Validarea pe dispozitive fizice rămâne necesară.

### Transfer și restaurare

Implementare experimentală în core/authority.dart, integrată în profilul grupului și în recuperarea după import. Verificarea următoare necesită dispozitive Android și GrapheneOS, o copie SAF criptată pe alt telefon, întreruperi între confirmări și teste cu participanți de versiuni diferite. [Condiții și limite](docs/ULTRA_GROUP_ROLES.md).

## Monitor de securitate și profiluri după 0.66.111

Implementare locală pe baza d11fbc4. Deschide scutul din antetul unui chat direct sau al unui grup. Selectarea unui profil afișează efectele înainte de aplicare. Confirmarea schimbă politica tuturor conversațiilor pe acest dispozitiv. Același selector există în Setări → Confidențialitate.

- **Performance** încearcă o legătură directă cunoscută pentru text eligibil înainte de SMP. Nu pornește o a doua trimitere când există deja una în curs la releu. Păstrează ID-ul și cerința de confirmare a destinatarului.
- **Balanced** este valoarea implicită. Păstrează preferința pentru SMP la contactele asociate și rutele alternative autorizate.
- **Maximum Privacy** permite mesaje directe locale către contacte cunoscute. Fără o rută locală permisă, mesajul așteaptă. Nu există în acest build un transport Tor verificat. Sunt suspendate SimpleX, XFTP, apelurile, rutarea indirectă a mesajelor și actualizarea automată. Vizibilitatea, previzualizările automate și confirmările de citire sunt oprite, iar alertele sunt private. La ieșire, aceste patru preferințe rămân restrictive. Rutele autorizate anterior pot expedia coada. Modul nu este un firewall pentru telefon, pentru un radio extern sau pentru acțiunile manuale.
- Schimbarea profilului este refuzată în timpul apelurilor, transferurilor și operațiilor de livrare ocupate. În cazul unei tranziții stricte incomplete, verifică alerta roșie și reaplică profilul. Se păstrează asocierea SimpleX și identitatea Signal.

### Verificare reproductibilă

Rulează `flutter analyze --no-pub`, `flutter test --no-pub test/security_profiles_test.dart test/session_key_badge_test.dart test/i18n_test.dart` și suita completă. Testele de profil folosesc două instanțe Core și transporturi simulate. Verifică persistența, refuzul în apel, întreruperea descoperirii, conflictul de identitate, ordinea rutelor, expedierea locală și reluarea cozii. Testele de interfață acoperă teme, terminal îngust, grupuri cu 19 interlocutori, modificări ale componenței, rezultate întârziate și previzualizarea fără aplicare.

Laborator separat cu releu SMP local, bibliotecă nativă Linux și WebRTC, cu media sintetică. Cele trei teste din test/group_internet_test.dart au trecut cu TEST_GROUP_SMP=1 și TEST_GROUP_WEBRTC=1. Rămân de verificat pe Android și GrapheneOS persistența după oprirea procesului, traficul efectiv la comutare, Bluetooth, stația LoRa, notificările pe ecranul blocat și comportamentul în Doze.

Test suplimentar în test/security_profile_native_test.dart, cu TEST_SIMPLEX_LIB și TEST_SMP_FILE configurate exclusiv pentru laboratorul local. Două instanțe Core, două baze SimpleX temporare și un releu SMP pe loopback. Maximum Privacy a oprit clientul. Nicio recepție în intervalul de observație de 1,5 s. După aplicarea Balanced, un mesaj și un răspuns au fost confirmate, fiecare cu o singură intrare la destinație. Schimbarea rețelei, Android și stratul Signal din acest test sunt simulate. Nu reprezintă un audit al traficului pe telefon.

Validarea locală pentru b4bb3bd și 7ed3b2e a trecut cu 1.298 de teste Flutter în 3 min 19 s, analiză fără constatări și 13 fișiere Dart verificate la formatare. Testul nativ condiționat de mediul SMP a rulat separat. Nu s-a compilat un APK în această etapă.

## Etapă experimentală după 0.66.112 — Tor nativ

[Activare, arhitectură și protocol de testare](docs/ULTRA_TOR.md). Maximum Privacy păstrează modul local până la acordul pentru SimpleX prin Tor. Integrarea Android folosește Tor Android 0.4.9.18.1, control de circuit, port SOCKS dinamic și verificare a configurației SimpleX înainte de pornire. Testele cu două instanțe SimpleX native și proxy de laborator au trecut de trei ori consecutiv. Sursele Java și puntea Flutter au fost compilate cu JDK 21 și D8. APK-ul și traficul printr-un circuit Tor real rămân de validat.

Verificarea locală pe ramura ultra/native-tor a încheiat flutter analyze fără probleme, flutter test cu 1.301 teste trecute și suita Python din tool cu 9 teste trecute. Laboratorul SMP a rulat separat.

## După 0.66.113 · Tor Onion P2P și punți

Ramura ultra/onion-bridges. a2a701b adaugă IPtProxy și serviciul onion temporar. f4d9b61 adaugă politica, ruta de text, confirmările și testele. [Activare și reproducere](docs/ULTRA_TOR.md).

- Analiză Flutter curată, 1.305 teste Flutter și 9 teste Python trecute. Compilare Java 17 prin JDK 21 și D8 pentru API 31.
- Laborator separat cu două instanțe Core, SimpleX nativ Linux, SMP local, SOCKS controlat, Signal și serviciu onion simulate. Au trecut confirmarea după salvare și refuzul rutei cu recuperare prin SMP. Nu sunt teste între telefoane.
- Tor Debian 0.4.9.15 cu DisableNetwork a confirmat configurațiile celor trei transporturi și crearea și retragerea serviciului efemer. Pachetul Android folosește Tor Android 0.4.9.18.1. Nu am probat un circuit extern.
- Spațiul local disponibil de circa 20 MiB nu permite compilarea completă Gradle aici. Fără emulator sau telefon conectat. Înainte de distribuție trebuie verificate JNI, punțile, DNS, rotația la schimbarea rețelei, oprirea serviciului și semnătura APK.

## Extensii de confidențialitate și livrare înainte de compilarea APK

- Acord Snowflake separat și implicit oprit, pauze Onion per contact, diagnosticare agregată. Vezi docs/ULTRA_TOR.md.
- Threat Guard verifică local redirecționări din parametri cunoscuți, nume executabile și ascunderea extensiilor prin codificare dublă. Maximum Privacy blochează previzualizările automate și avertizează înainte de accesul manual la resurse externe.
- Flutter analyze fără probleme. 76 de teste țintite trecute și o a doua rulare cu 54 de teste după ajustarea linkurilor, cu suprapunere. Simulare BLE și L2CAP cu 80 de confirmări pierdute intenționat și recuperate. Laboratorul cu două instanțe SimpleX și SOCKS local a trecut separat. Fără APK, publicare, validare hardware ori circuit Tor extern.

## 06.5–06.7 și 28 · ultra/vault-rooms

[Prima etapă locală](docs/ULTRA_VAULT.md) include seiful de notițe, PIN alternativ, text privat și expirare individuală. Rămân de separat identitatea și notificările profilului alternativ, de proiectat migrarea conversațiilor existente și de verificat apartenența și distribuirea cheilor pentru camerele temporare de grup. Distribuirea rămâne suspendată.

### Etapa a doua · ultra/vault-rooms

[Rezultate și limite](docs/ULTRA_VAULT.md) pentru conversații existente, identitatea SimpleX alternativă, camere temporare în grupuri și fișiere private. Urmează validarea fizică Android, izolarea notificărilor în fundal și verificarea arhivelor restaurate. Fără publicare.

## Extensie locală Decoy PIN și Secure Vault

- Grupuri SimpleX verificate cu două identități și releu local. Alertele opționale de fundal sunt separate și limitate la sesiunea curentă. Necesită verificare Android inclusiv sub Doze.
- Apeluri audio și video individuale experimentale în prim-plan. Teste cu transport și captură simulate pentru acceptare, refuz, audio bidirecțional, mute, cameră și închidere.
- Vizualizare internă foto, video, PDF și documente text. Testul de închidere în timpul citirii a reprodus păstrarea octetului 97 în buffer și a verificat înlocuirea lui cu 0 după remediere.
- Analiză Flutter curată, 224 teste Flutter de regresie și 11 teste JVM trecute. Compilare incrementală Kotlin și Dart AOT ARM64. Fără APK, schimbare de versiune sau publicare. Rămân verificările fizice din [ghid](docs/ULTRA_VAULT.md).

## Decoy PIN — apeluri de grup și alerte fără expirare internă

- Implementare locală experimentală pentru grupuri de 2–4 membri, canale WebRTC per pereche și verificarea listei de membri. Serviciul Android pornește la cerere și păstrează receptorul în același proces.
- Test SimpleX nativ separat pe Linux, trei identități pe releu local. Invitația video și anularea au ajuns la ambii destinatari. Media audio și video s-a testat cu transport și captură simulate la trei participanți. Alertă după 61 minute simulate și oprire când serviciul devine indisponibil.
- 227 teste Flutter în selecția de regresie, 24 în reluarea selectivă cu suprapunere, analiză fără probleme, 11 teste JVM. Kotlin incremental, AAPT2 pe declarația serviciului și Dart AOT ARM64. Fără APK, schimbare de versiune sau publicare. Rămân verificările pe telefoane din docs/ULTRA_VAULT.md.

## Decoy PIN — primire în fundal, recuperare și PiP

- Implementare locală experimentală. Alerte de apel separate pe ecranul blocat, verificarea profilului la revenire prin PIN, actualizarea rețelei SimpleX și renegocierea perechii WebRTC afectate. PiP manual cu acțiuni legate de identitatea apelului.
- SimpleX Linux cu trei identități și releu local. Primire individuală audio, anulare, primire video de grup și reluare din profil blocat. Verificarea alertelor a folosit callback-uri de test. Testele media și întreruperile au folosit canale simulate. Expirarea după 58 secunde de așteptare și limita de trei încercări au fost verificate cu timp simulat.
- 345 teste de regresie înaintea ultimelor ajustări, apoi 26 teste Flutter selectate cu suprapunere, testul nativ separat și analiză Flutter curată. Compilare Kotlin incrementală și 11 teste JVM. Dart AOT ARM64 compilat. Fără APK, schimbare de versiune sau publicare. Verificarea pe dispozitive rămâne deschisă conform docs/ULTRA_VAULT.md.

## Decoy PIN — menținerea apelurilor conectate cu ecranul blocat

- Implementare locală experimentală pentru apeluri individuale și grupuri. Blocarea păstrează semnalizarea apelului, dar revocă accesul la caiet și conversații. Revenirea la imagini și participanți necesită PIN. Transmiterea camerei în fundal se activează separat pe fiecare apel.
- Analiză Flutter curată, 347 teste de regresie și 26 teste dedicate reluate cu suprapunere. Grup cu trei participanți simulați, reconectare, cameră refuzată sau revocată și încetarea apelului la modificarea componenței. Test nativ separat cu SimpleX Linux și releu local pentru semnalizare, acces la istoric refuzat, revenire după două minute simulate și închidere la distanță. Captura și transportul media au fost simulate.
- 8 teste VoiceSession JVM, compilare Kotlin incrementală, AAPT2 pentru declarația serviciului și compilare Dart AOT ARM64. Fără APK, schimbare de versiune sau publicare. Blocarea fizică a ecranului și continuitatea fluxurilor Android rămân de verificat conform docs/ULTRA_VAULT.md.

## După 0.66.114 · rutarea experimentală

- [Nostr Android](docs/ULTRA_PRIVATE_ROUTES.md) în motorul de livrare. Teste Flutter, Kotlin și releu SDK local. Rămân de validat două telefoane, Keystore, WSS și recuperarea unui istoric lung.
- Session și Bramble au module native parțiale. Asociere manuală în profil, identități locale persistente și rutare experimentală. Vezi limitele TLS și interoperabilitatea în docs/ULTRA_PRIVATE_ROUTES.md. Conectorul a fost eliminat din aplicație. Fără publicare sau schimbare de versiune.

### Rutare nativă experimentală după 0.66.114

- Session permite selectarea unui prim nod prin identificator și amprentă TLS autentificate separat. Rămâne de obținut o sursă verificabilă pentru distribuția automată și rotația amprentelor.
- Bramble 0.1 în TLS reciproc, cu chei de asociere persistente, și serviciu onion temporar per contact în Maximum Privacy. De continuat cu rendezvous și fluxuri de asociere oficiale, schimb de identități semnate și teste pe două dispozitive cu Tor. Nicio promisiune de interoperabilitate cu aplicația Briar.
- [Activare și reproducere](docs/ULTRA_PRIVATE_ROUTES.md). Fără publicare.

### Link Briar și rotație TLS

- Test pending-contact Bramble peste Tor cu link de unică folosință, port 80, rendezvous derivat și taguri. Verificarea cu aplicația oficială pe dispozitive este blocată de lipsa telefoanelor. Urmează schimbul semnat de autori, stocarea contactelor și sincronizarea clienților Briar. Nu asociați automat identități pe baza probei de handshake.
- Session poate prelua și verifica automat documente de rotație semnate de nod. Depinde de suportul operatorului și de configurarea unei surse de încredere. Fără catalog implicit. Procedura, testele și limitele sunt în docs/ULTRA_PRIVATE_ROUTES.md.

### Schimbul de autori și prima sesiune Briar

- Mod separat cu semnături ContactExchange, negociere de versiuni și text privat bidirecțional pe fluxul inițial. Urmează negociere cu clientul Android oficial și teste reale prin Tor.
- Session rămâne blocat la validarea externă. Directorul public a întors 503 din mediu. Nu a fost furnizat un document emis de un operator real împreună cu identitatea publică verificată.
- Reluare Briar experimentală prin Tor, istoric offline și retransmitere cu ID BSP stabil. De validat pe Android după oprirea procesului, cu clientul oficial și după schimbarea rețelei.
- Resincronizare explicită a textelor BSP confirmate. Verificarea cu codec-urile upstream este separată de proba necesară între telefoane prin Tor.
- Mesagerie Briar 0.3 experimentală cu atașamente, JPEG redus, durate și solicitarea unei reconectări la schimbarea rețelei. Compatibilitatea completă cu aplicația oficială și Tor pe dispozitive rămân de evaluat.

- Briar experimental. Invitații de la creator, aderare, text semnat, recuperarea dependențelor și extensie bilaterală pentru documente de 1 MiB. Rămân testele cu APK-ul oficial, grupurile create local și sincronizarea completă între membri. Vezi docs/ULTRA_PRIVATE_ROUTES.md.

## Continuare locală după f15b126

Baza publică verificată în pubspec este 0.66.114+6714. Ramura ultra/native-routes rămâne experimentală. Vezi [raportul pe etape](ULTRA_RELIABILITY.md).

- 86d465f. Confirmări XFTP reluabile la încărcarea istoricului, verificarea fișierului înainte de deschiderea destinației.
- ba61f89. Pauză persistentă per fișier Briar, acceptarea confirmărilor întârziate și progres pe baza fragmentelor confirmate.
- cdc61ac și 831b478. Ștergere reluabilă în seif și verificări locale la export. Datele rămân private când exportul este blocat.
- 1c46f1d. Controlul metadatelor de actualizare în ciornă și după publicare. Se folosește împreună cu verificarea semnăturii.
- Următoarele probe de acceptare sunt recepția pe perechea afectată, compatibilitatea Briar prin Tor, restaurarea și instalarea peste versiunea anterioară pe Android. Celelalte cerințe din matrice își păstrează starea. Nu activa automat protocoale experimentale.

### Rutare nativă din conversația obișnuită
- Extensie BSP pentru text Messenger în sesiunea Bramble prin Tor, negociată separat de conversația oficială Briar. Urmează validarea între telefoane conform docs/ULTRA_PRIVATE_ROUTES.md.
- Operațiile de creator pentru grup privat sunt disponibile în motorul Kotlin pentru un contact asociat. Interfața permite și invitații multiple pentru asocierile cu pseudonim comun.

Validare locală a extensiei BSP pe baza 0.66.114. flutter analyze fără probleme, 76 teste Flutter selectate, 292 teste Gradle fără eșecuri sau omisiuni. APK fullRelease ARM64 nesemnat, zipalign 16 KiB și unzip -t reușite, SHA-256 54a9cdd642c709c04f907949e78831868b2a325c6b35b5665876c5cdfa665fc3. Fără dispozitiv ADB sau semnătură de distribuție. Nu publica acest artefact.

### Recepție P2P persistentă
- Extinderea serviciului Android existent, păstrarea motorului sesiunii deschise și repornirea locală după prima deblocare. Vezi [PERSISTENT_INBOX.md](PERSISTENT_INBOX.md).
- Rămân probele pe dispozitive și reluarea autonomă a serviciilor prin internet după terminarea completă a procesului. Fără publicare.

## După 0.66.168 · recuperarea mesajelor blocate pe legături locale

La revenirea în aplicație și în ciclul de întreținere existent, Messenger verifică destinatarii locali ai mesajelor text rămase în coadă. După o încercare nereușită urmează pauze de 5, 10, 20 și apoi 30 de minute. O conexiune nouă poate relua imediat livrarea. Verificarea nu introduce un serviciu sau timer nou. Rămâne validarea cu două telefoane și cu ecranul stins.

## După 0.66.168 · recuperare prin internet

La o respingere explicită a trimiterii prin SimpleX, Messenger încearcă mai întâi o altă rută SimpleX disponibilă. Pentru mesajele text individuale eligibile, dacă rezerva Nostr este autorizată, aplicația poate încerca rutele private configurate înainte să repete trimiterea prin aceeași conexiune SimpleX. Starea de respingere se salvează în coada existentă. Un răspuns incert nu activează această prioritate.

Confirmarea de la destinatar rămâne necesară. Deschiderea unei conexiuni native Nostr are o limită de 20 de secunde, iar conexiunile deschise după expirare sunt închise. Rămâne proba cu două dispozitive Android, relee reale și ecranul stins.

## După 0.66.169 · confirmarea mesajelor prin Nostr

Mesajul trimis prin Nostr păstrează în coada locală termenul următoarei încercări. La repornire, Messenger folosește timpul rămas și ignoră termenele care depășesc limita maximă de reîncercare. Confirmarea destinatarului sau preluarea de către o altă rută elimină termenul Nostr. Verificarea reutilizează ciclurile existente, fără un serviciu nou.

## 0.66.171 · recuperare și comunicare în fundal

- Un vecin LAN inactiv nu mai provoacă o retrimitere automată prin SimpleX înainte de expirarea așteptării Nostr.
- Live Location poate relua transmiterea după o conexiune lentă fără să prelungească valabilitatea coordonatelor.
- Dacă recepția nu a pornit în fundal, Android verifică din nou după apeluri și localizare. Încercările se răresc după primele două eșecuri.
- Messenger citește mesajele și semnalizarea primită înainte de verificarea încărcărilor SimpleX. Interogările de stare împart un buget de o secundă pe ciclu.
- Restaurarea elimină identificatorii și termenele vechilor transporturi din mesajele în așteptare. Retrimiterea rămâne manuală.
- Apelurile de grup evită retrimiterea prin internet a cadrelor audio deja confirmate, expirate sau retransmise.
- Copiile automate reîncearcă de până la două ori după erori temporare de scriere. Aplicația înregistrează refuzul Android de a programa copia.
- Verificările de fundal pot fi mai rare în timpul așteptării confirmării Nostr.

Rămân testele fizice în Doze, comutarea rutelor, restaurarea pe alt telefon și măsurarea autonomiei.

## După 0.66.171 — rezerva Nostr pentru grupuri (local, nepublicat)

- Permisiune separată, dezactivată implicit, pentru textele din grupurile comune fiecărui contact verificat. Se activează pe ambele dispozitive în profilul contactului, la „Rezervă SimpleX · Nostr”.
- SimpleX rămâne prioritar. Fiecare destinatar are propria copie criptată, termen de reîncercare și confirmare după salvare. Nostr nu distribuie componența grupului. Transferul atașamentelor necesită acord separat.
- Verificările de fundal existente reiau mesajele restante în funcție de disponibilitatea rutei. Termenele persistă la repornire pe același dispozitiv și sunt eliminate la restaurarea unei copii.
- Rămân de verificat pe dispozitive fizice livrarea în Doze, reconectarea la relee WSS reale, consumul energetic și interoperabilitatea cu versiuni diferite.

## Transporturi — lucru local după 0.66.171

- Nostr permite atașamente individuale și de grup, cu coadă și progres per destinatar, confirmare după stocare, reîncercare la schimbarea rețelei și restaurarea stării la repornire pe același telefon. Limita implicită Messenger rămâne 20 MiB.
- Bramble păstrează termenele pentru mesajele sigilate în timpul reconectării automate și reia verificarea confirmărilor restante. Tor Onion P2P invalidează schimburile vechi după schimbarea rețelei.
- Wi-Fi Direct și Bluetooth verifică din nou destinatarul și ruta la confirmarea fragmentelor. Rezerva LoRa poate prelua un text când o legătură locală deja încercată continuă să apară disponibilă.
- Verificări restante înainte de distribuție includ două dispozitive Android, Doze, Tor public, interacțiune cu aplicația oficială Briar, relee WSS reale, stații Meshtastic și măsurarea duratei, traficului și consumului pentru fișiere mari. Rolul de creator și administrarea grupurilor Briar oficiale rămân neimplementate. Nu s-a inițiat nicio publicare.

### Probe locale ale transporturilor

- Analiza Flutter și verificarea formatării au trecut. Rularea extinsă a trecut 512 teste Flutter. După ultimele ajustări au trecut separat 33 de teste pentru rute și 26 pentru rezervă și restaurare. Suitele se suprapun.
- 16 teste JVM pentru Bramble și rute, 64 pentru transporturi locale și radio, plus 23 de verificări de format Meshtastic. Compilarea JVM a folosit dependențe locale și clase auxiliare Android din build-ul existent.
- Sursa Bramble corespunde SHA-256 din BRAMBLE_NOTICE.md. Au trecut probele BDF, BSP și 32 de schimburi sintetice cu 64 de adrese onion.
- Nostr SDK pe loopback a trecut probele NIP-42, NIP-59, paginare, releu indisponibil și cadre de 14.000 de octeți. Proba separată de volum a transmis 128 de cadre sintetice de 8 KiB. Aceste verificări nu acoperă un transfer de 20 MiB pe telefon.
- Nu s-a compilat sau publicat un APK. Spațiul liber pe volumul proiectului rămâne insuficient pentru un build Android complet.

### Continuare locală Briar și Tor Onion P2P

- Grupurile private Briar au flux de creator pentru un contact asociat, reluare deterministă a invitației și ieșire în ambele roluri. Închiderea la distanță oprește coada grupului fără confirmări false.
- Tor Onion P2P închide și conexiunile primite la schimbarea rețelei. Revocarea contactului invalidează fluxurile deja identificate. O eroare de salvare nu produce confirmare și nu oprește ascultarea.
- Verificări locale trecute — flutter analyze, 135 teste Flutter, 17 teste JVM, formate BSP și BDF cu sursele Bramble, semnături Ed25519 verificate prin JDK, 32 schimburi sintetice și 64 adrese onion. Separat a trecut testul cu biblioteca SimpleX nativă, SMP local și proxy SOCKS de test, inclusiv trecerea de la Onion la SMP.
- Urmează interoperabilitatea cu aplicația oficială pe dispozitive, conexiunile prin Tor public și verificarea transferurilor de grup pe dispozitive. Fără publicare.

### Răspunsuri Briar și confirmări Onion pierdute

- Implementate răspunsuri semnate cu citat, anularea selecției și păstrarea referinței în coada criptată. Proba JVM cu trei invitați verifică sosirea în ordine inversă a mesajelor, aderarea și reproducerea identificatorului după restaurare. Cheile separate per contact au rămas neschimbate.
- Au trecut 135 teste Flutter și separat testul cu SimpleX nativ și pierderea confirmării Onion pe loopback, 18 teste JVM, verificările BSP/BDF și verificarea independentă JDK a semnăturii POST cu părinte distinct de mesajul anterior. Analiza Flutter este curată.
- Rămân deschise testele cu Briar Android și Tor public. Lucru local fără lansare.

### Grupuri Briar cu mai mulți invitați și fișiere

- Implementare locală pentru două până la patru invitații folosind același pseudonim opțional al creatorului. Acceptare separată, selecția editorului după aderare, redistribuirea înregistrărilor semnate și deduplicare. Asocierile existente nu sunt migrate automat.
- Transfer de grup exclusiv între clienți Messenger compatibili prin Bramble. Maximum 1 MiB, fragmente semnate, coadă persistentă, progres pe fiecare legătură și verificare SHA-256 la export.
- Analiza Flutter fără probleme. 144 teste Flutter în rularea extinsă. După ajustarea revenirii la eroarea de scriere au trecut 39 de teste țintite, cu suprapunere între suite. 19 teste JVM și probele BSP/BDF locale au trecut.
- Nevalidate pe telefoane reale, Tor public și Briar oficial. Fără APK și fără publicare.

### Interoperabilitate Briar și circuite Tor izolate

- Invitațiile de grup pot include o notă opțională la trimitere și recepție. Testele folosesc o invitație citită de componentele Bramble upstream și verifică textul în Flutter.
- La publicarea unei adrese v3, un client poate primi un răspuns SOCKS temporar înainte ca descriptorul să se propage. Asocierea și reluarea Briar reîncearcă selectiv înainte de handshake, cu verificarea stării sesiunii și a portului local. Eșecurile de autentificare nu sunt retrimise.
- Verificări locale trecute — analiză Flutter, 146 teste Flutter, proba separată SimpleX nativ și SMP local, 20 teste JVM, BSP/BDF upstream, verificări JDK, 32 schimburi sintetice și 64 adrese. Pe o rețea Tor 0.4.9.15 izolată au trecut asocierea, reconectarea, confirmările, un atașament temporar și fluxul de grup. OnionLink a trecut schimbul, reconectarea logică și revocarea accesului.
- Conectarea separată la Tor public a rămas la 5% cu conexiuni refuzate. Testele locale folosesc două implementări Messenger. Nu s-au rulat clientul oficial Android, servicii Android pe dispozitiv sau un test de schimbare fizică a rețelei. Testarea acestora rămâne deschisă. Fără publicare.

### Recuperare Tor și verificare Bramble cu implementarea upstream

- Serviciul Tor fără circuit utilizabil este repornit cu pauze progresive. O punte ajunsă la termen este verificată înainte de rotație.
- Au trecut analiza Flutter, 149 teste țintite, schimbul bidirecțional cu clasele de transport Bramble upstream și cele două sesiuni Tor din laboratorul izolat.
- Accesul la Tor public a rămas blocat la 5% direct și 14% prin proxy. Compatibilitatea cap la cap cu aplicația oficială Briar Android rămâne neverificată.

### Verificare punți și Bramble

- Rotație cu prelungire limitată pentru progres și normalizarea liniilor WebTunnel. Analiza Flutter, 177 teste Flutter și testul Java pentru progres au trecut.
- Au trecut probele cu clasele upstream de transport, înregistrări și sincronizare și verificarea a 64 de adrese de întâlnire sintetice. Conectarea prin punți publice și validarea cu Briar Android rămân deschise.

### Continuitate Briar în perioadele fără mesaje

- Cadre de menținere după 30 s fără scrieri și reverificarea stării Tor expirate înaintea sincronizării Briar. Analiza Flutter, 177 teste Flutter și 20 teste JVM au trecut.
- În Tor izolat, schimburile cu confirmări au reușit după 96 s fără mesaje pe sesiunea restaurată. Repetarea testelor publice timp de 95 s a rămas la 2% obfs4 și 10% Snowflake. Nu există validare pe dispozitive cu aplicația oficială.

### Listener Tor și compatibilitate grupuri Briar

- Citirea portului de pe conexiunea curentă și verificarea separată a grupurilor și invitațiilor. Au trecut analiza Flutter, 178 teste Flutter, 22 teste JVM, probele de protocol cu clasele upstream și laboratorul Tor izolat cu TorControlConnection.
- Nu este validată o conexiune prin punți publice sau o sesiune completă cu Briar Android oficial. Nu se declară lansarea.

### Continuitatea negocierii la repornire

- Revizia capabilităților se persistă înaintea confirmării. Sunt verificate migrarea formatelor anterioare, eșecul scrierii și reîncercarea.
- Configurațiile de punte respinse înainte de pornire sunt omise fără a aștepta expirarea pornirii. La revenirea pe un tip de rețea este reutilizată preferința locală dacă nu există deja o punte activă.
- Analiza Flutter, 181 teste Flutter, 21 teste JVM, probele upstream și laboratorul Tor izolat au trecut. Rămân de verificat punțile publice și aplicația Briar oficială pe Android.

Verificare locală suplimentară pentru confirmarea atașamentelor private Briar după repornire și rotația punților la pierderea controlului Tor. Rămân de verificat circuitele publice și schimburile cu aplicația Briar instalată.

Verificarea legăturilor Briar folosește politica de așteptare a descriptorului Onion înaintea negocierii. Verificarea cu aplicația Briar oficială pe Android rămâne necesară.
