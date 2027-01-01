# Messenger 0.66.240 · Android ARM64

Pachetul este `org.meshchat.messenger.stable` (6840). Candidatul de verificare este nesemnat.

- **Revizie din testul real 0.66.239:** pe traseele stabile H.264/AV1/H.265 de 650–1000 ms, latența nu mai șterge debitul ACK la fiecare confirmare. Se mențin prioritizarea audio, limitele de cadre și 60.030 bytes în zbor, plafonul de debit și recuperarea la pierdere. Creșterea rezoluției depinde de debitul livrat; un ACK necunoscut nu este afișat drept zero. Cadrele-cheie periodice sunt mai rare, cu recuperare imediată la pierdere.
- **Orientare video:** Camera2 captează fără rotate-and-crop automat unde este disponibil, cu metadate actualizate după poziția telefonului. Preview-ul și decoderul folosesc rotația/reflexia deja aplicată de textura nativă; oglindirea utilizatorului rămâne independentă. Se actualizează și când fereastra Tor blochează trimiterea, fără a captura cadre noi. JPEG-ul adaptiv actualizează rotația ecranului. Wire format-ul H.264 existent rămâne intact; verificarea efectivă a orientării pe telefoane reale rămâne necesară.

- **Recuperare hardware:** verificarea temporar indisponibilă a capabilităților se reîncearcă și nu devine un rezultat permanent; numărul reîncercărilor encoderului este limitat. Dimensiunea scade înainte de schimbarea codecului, inclusiv la presiune termică. JPEG și interoperabilitatea cu 0.66.239 rămân.
- **Ritm și latență:** pe dispozitive compatibile 240, un control autentificat negociat semnalează presiunea decoderului fără date personale. Scade temporar bitrate-ul și FPS-ul; expiră automat. Prioritatea audio, limitele de coadă și transportul SimpleX + Tor rămân.
- **Robustețe:** geometrie vizibilă verificată la ieșirea decoderului, cadre întârziate invalidate la schimbarea apelului, solicitări de fallback independente de intervalul cheilor, pornirea camerei anulabilă la pierderea gazdei și oprire.
- **Diagnostic local:** codecul, dimensiunile RX/TX, recuperările encoderului și limitarea de la decoder sunt afișate fără telemetrie. Emulatorul nu dovedește funcționarea hardware pe telefoane reale; verificarea latenței, autonomiei și traficului real rămâne necesară.

## Istoric 0.66.239

Pachetul este `org.meshchat.messenger.stable` (6839). Candidatul de verificare este nesemnat.

- **Codec video Onion.** Negocierea autentificată între două versiuni compatibile anunță doar biții suportului MediaCodec encoder+decoder hardware, nu modelul dispozitivului. Ordine preferată H.264, AV1, H.265; JPEG rămâne interoperabil cu 0.66.238 și este fallback la hardware/driver indisponibil. Nu se modifică WebRTC direct, SMP/XFTP, criptarea și transportul Tor.
- **Ritm și latență.** Cadrele predictive sunt acceptate numai în ordine după un cadru-cheie. Se solicită cheie la pierdere, nu se retransmit cadre vechi; coada de decodare are maximum două unități în așteptare. Fereastra de confirmări se extinde doar pe trasee măsurate stabile, cu plafon de octeți și prioritate audio. Bitrate și ritm sunt adaptate după confirmări și RTT, dimensiunea după nivelul existent și limitele termice. Camera2 livrează direct către suprafețele MediaCodec și previzualizare, fără JPEG intermediar.
- **Diagnostic.** Afișează codecul efectiv, dimensiunile, debitul țintă și confirmat. Verificarea fizică a encoderului/decoderului hardware, a calității, ritmului și consumului pe două modele de telefon rămâne necesară; emulatorul poate să nu aibă codec hardware.

## Istoric 0.66.238

Pachetul este `org.meshchat.messenger.stable` (6838). Candidatul de verificare este nesemnat.

- **Claritate video.** În captura utilizatorului din 0.66.237 se observă video Onion bidirecțional la aproximativ 3 FPS, cu artefacte puternice de compresie; jurnalul din interval nu arată un crash nou. Camera2 pornește de la JPEG Q70 (doar pentru captura adaptivă, în loc de Q45), înaintea redimensionării. Preferăm cadre JPEG Q40+ cu o țintă de octeți mai generoasă la fiecare nivel, în același buget video (55% din bugetul nivelului). Dacă scena depășește ținta flexibilă, păstrăm cadrul clar și temporizăm după octeții reali. Q22/Q12 rămân doar fallback pentru limita strictă de 60.000 octeți. Țintele de ritm nu sunt promisiuni privind Tor.
- **Confirmări bidirecționale.** Socketul video poate păstra maximum patru confirmări de 17 octeți în timpul unei scrieri locale, apoi le trimite înaintea următoarei imagini. Nu păstrează cadre media restante sau confirmări după închidere. O confirmare autenticată eliberează imediat așteptarea camerei; previzualizarea rămâne locală. Se corectează debitul primei ferestre de măsurare și se reduce calitatea o singură dată pentru un grup de cadre expirate. Prioritatea audio și limita de cadre restante rămân neschimbate.
- **Conectare și diagnostic.** Primele verificări ale SOCKS Tor și reîncercările eșuate sunt programate mai devreme, fără schimbarea negocierii autentificate, a termenelor ICE sau a consimțământului. Detaliile video afișează nivelul țintă, calitatea JPEG, debitul confirmat și cadrele restante; raportul local include confirmările tamponate/refuzate și dimensiunile reale. Nu se introduc endpoint-uri sau telemetrie.
- **Regresii.** Teste suplimentare de închidere, trafic video bidirecțional cu confirmări concurente, claritatea JPEG, debitul confirmat și deblocarea ferestrei. SimpleX SMP/XFTP, Tor obligatoriu pentru mesaje, ruta directă P2P, criptarea și permisiunile rămân neschimbate. Verificarea fizică a calității video, autonomiei și timpului de conectare rămâne necesară.

## Istoric 0.66.237

Pachetul este `org.meshchat.messenger.stable` (6837). Candidatul de verificare este nesemnat.

- **Calitate Tor adaptivă.** Confirmările autentificate de cadre măsoară întârzierea, variația față de minimul recent și debitul efectiv livrat (nu capacitatea nominală Wi-Fi). La RTT stabil de 300–550 ms, rezoluția poate reveni de la 144p la 240p și 360p; 480p cere debit livrat suplimentar, iar 720p păstrează criteriul rapid. Cadrele restante rămân limitate, feedbackul audio lent inhibă promovarea, iar congestia audio reduce imediat video. Pe un traseu cunoscut stabil se poate încerca un singur cadru proaspăt după 3,2 s fără confirmare; pe un traseu necunoscut rămân 4,5 s. Nu există retransmitere a cadrelor vechi.
- **JPEG și ritm.** Camera2 trimite cadre de aceeași formă criptată ca înainte, cu ținte de compresie în funcție de nivel și de ritmul de 6–12 FPS. Ritmul folosește dimensiunea reală a JPEG-ului și alocă cel puțin 45% din buget altui trafic, inclusiv audio. Ținta de compresie este flexibilă pentru scene complexe; limita de pachet de 60.000 octeți și protecțiile termice rămân intacte. Atingerea țintelor depinde de traseul Tor și de cameră. Nu se modifică transportul WebRTC direct, SMP/XFTP, semnalizarea, cheile, permisiunile sau consimțământul.
- **Diagnostic local și teste.** Raportul sesiunii include nivelul țintă, debitul confirmat, RTT minim recent, cadrele restante, promovările/reducerile și pauza audio; nu sunt colectate date personale sau media. Testele simulează RTT de 412 ms, recuperare, confirmări duplicate/expirate, creșterea cozii, prioritizare audio și compresia camerei virtuale. Măsurarea pe două telefoane reale rămâne necesară.

## Istoric 0.66.236

Pachetul este `org.meshchat.messenger.stable` (6836). Candidatul de verificare este nesemnat.

- **Cameră pe ruta Tor.** Confirmă camera activă abia la primul JPEG valid; canalul audio rămâne independent. Pentru deschiderea/focalizarea tranzitorie a activității așteaptă cel mult 1,2 s și anulează cererea la pauză, închidere sau schimbare de gazdă. Camera2 folosește un request JPEG și o rezoluție oferită efectiv de HAL; la eșecul primei imagini poate reîncerca o singură dată cu o rezoluție inferioară, aceeași lentilă și aceeași cerere explicită. Nu redeschide camera după stop/pauză sau după pierderea unui flux activ. Nu reduce rezoluția normală HD și nu schimbă fluxul WebRTC direct.
- **Audio.** Reduce fereastra inițială pentru fallback Tor negociat: cald mobil 1,25 s / Wi-Fi 2,5 s, rece mobil 3 s / Wi-Fi 5 s. Păstrează ICE/P2P și condițiile de eligibilitate/consimțământ; o rută directă deja activă nu este înlocuită de timer. Compromisul este o fereastră mai scurtă pentru unele negocieri P2P lente. Dacă predarea semnalizării pentru onion audio sau pentru canalul video automat eșuează local, se reîncearcă de până la trei ori cu aceeași ofertă, doar în sesiunea autentificată curentă și fără a crea alt onion. Nu se introduc endpoint-uri publice.
- **Diagnostic.** Etapa locală a camerei și timpul până la primul cadru JPEG valid sunt separate de conectarea canalelor Tor. Raportul include tentativele de predare a ofertelor audio/video. Jurnalul nativ conține numai etapa erorii camerei și evenimentele ICE limitate (numărul de candidate, erori și durata), fără imagini, IP-uri, SDP, URL-uri sau identificatori de contacte.
- **Verificare.** Teste pentru retry limitat, anulare, lipsa reactivării după stop și selecția dimensiunilor camerei. Instrumentarea Android Debug verifică JPEG real decodabil, ambele dimensiuni de captură și anularea pe camera virtuală a emulatorului. Se verifică și pierderea primei predări a ofertelor onion audio/video în simularea cu două dispozitive, apoi media criptată în ambele direcții. Testele simulate nu confirmă funcționarea HAL fizic sau timpul real al circuitelor Tor. Verificarea bidirecțională pe două telefoane reale rămâne necesară.

## Istoric 0.66.235


Pachetul este `org.meshchat.messenger.stable` (6835). Compilarea de verificare produce un APK nesemnat.

- **Acceptare și semnalizare.** Confirmarea existentă `answering216` se reîncearcă numai dacă predarea către SimpleX nu a reușit, în maximum șase încercări și într-o fereastră de așteptare cumulată de 6,75 secunde. Se verifică sesiunea, identitatea, profilul și consimțământul; nu se trimite o invitație nouă, nu se prelungește termenul destinatarului și nu se pornește microfonul prin această confirmare. Predarea către SimpleX nu presupune recepția la celălalt telefon.
- **RTC/ICE.** O eroare terminală apărută în timpul generării SDP este procesată o singură dată. Dacă rețeaua s-a schimbat înaintea predării SDP, se poate reface negocierea o dată cu noile candidate. După predare se păstrează mecanismul de recuperare/fallback Tor negociat existent; conexiunile eșuate sunt eliberate fără redeschiderea aceleiași sesiuni nevalide. Nu se extinde bugetul ICE și nu se introduc STUN, TURN public sau o rută fără Tor pentru mesaje.
- **Diagnostic local.** Raportul apelului include numărul de tentative RTC, timpul pregătirii RTC+SDP, timpul predării SDP, refacerile pe noua rețea, ultima eroare și confirmarea predării acceptării. Timpii nu reprezintă RTT sau dovadă de conectare media. Raportul rămâne în memoria sesiunii, fără telemetrie, IP, SDP sau identificatori de contacte.
- **Audit Tor.** `python3 tool/android_tor_log_audit.py log.txt --since "12-31 15:56:44.000"` numără mesajele de audit SELinux identificabile explicit pentru Tor din pachetul Stable și deduplică ID-urile evenimentelor; măsoară separat perechile start/stop ale monitorului WebRTC. Nu exportă logul sau identificatori. Nici refuzul ioctl, nici durata monitorului nu demonstrează că Tor sau media s-au deconectat. Nu se schimbă SELinux, permisiunile sau bibliotecile Tor/SimpleX.
- **Testare.** Se păstrează toate barierele native, inventarul JNI/DEX, testele de transfer și de securitate precedente. Testele noi acoperă pierderea primei confirmări a acceptării și callback-uri ICE terminale repetate după schimbarea rețelei. Traficul audio/video Tor este măsurat în raportul local existent, iar descărcarea, temperatura și memoria se compară cu instrumentul Android existent. Impactul real asupra bateriei, CGNAT și vitezei necesită două telefoane fizice.

## Istoric 0.66.234

Pachetul este `org.meshchat.messenger.stable` (6834). Compilarea de verificare produce un APK nesemnat.

- **Remediere critică RTC.** WebRTC 150.7871.10 include 22 de clase `livekit.org.jni_zero` în JAR-ul său relocat, dar APK-urile 0.66.232 și 0.66.233 nu le defineau după R8. Apelul JNI către `JniZero` putea termina procesul Android cu SIGABRT. Regulile păstrează definițiile întregului pachet și intrările native ale clasei JniZero, fără setter-ul Java neutilizat care cere o legătură Chromium generată (JniZeroJni) absentă din AAR. Nu se suprimă erorile R8. Înainte de inițializarea nativă, verificarea claselor esențiale refuză configurarea dacă lipsesc, folosind mecanismul existent de indisponibilitate RTC.
- **Regresii de distribuție.** Inventarul celor 441 de clase WebRTC/JNI din AAR-ul fixat este verificat în definițiile DEX reale ale APK-ului Release. Fluxul ARM64 instalează o copie temporară a exact acelui APK minificat, semnată exclusiv cu o cheie temporară de test comună cu APK-ul de instrumentare. Runnerul Java folosește doar framework-ul Android, nu AndroidX Test sau metode ale runtime-ului Kotlin eliminate legitim de R8 din Release. Testul creează fabrica nativă, o conexiune, un canal SCTP și o ofertă DTLS; nu inițiază un apel către un contact și nu folosește camera/microfonul. Candidatul original rămâne nesemnat. Se preferă imaginea Android API 37 disponibilă în SDK, altfel API 35; se cere executarea ABI ARM64 în emulator. Testarea pe două telefoane fizice rămâne distinctă.
- **Tor.** În logul de teren, Android a blocat repetat ioctl 0x894B (SIOCOUTQNSD, interogarea dimensiunii cozii TCP netrimise) pentru procesul Tor. Acest lucru nu demonstrează o oprire a Tor și nu este cauza SIGABRT confirmată (stack-ul aparține WebRTC). Nu se ascund logurile, nu se schimbă SELinux, permisiunile sau bibliotecile Tor/SimpleX. Impactul asupra performanței rețelei trebuie măsurat pe dispozitive fizice.
- **Limite.** Testul automat de ofertă nativă nu măsoară calitatea media, CGNAT, comportamentul modemului sau autonomia; acestea rămân verificări în utilizare reală.

## Istoric 0.66.233

Pachetul este `org.meshchat.messenger.stable` (6833). Compilarea de verificare produce un APK nesemnat.

- **Regresii Android permanente.** Fiecare candidat Stable rulează cele șapte teste instrumentate Android pe emulator x86_64 izolat, plus testele Kotlin/JVM, Flutter și loopback existente. Candidatul ARM64 nu este reținut dacă verificările pentru exact același commit nu reușesc. Rezultatele incomplete, omise sau duplicate sunt respinse.
- **Securitate.** Bariera Stable verifică pachetul, ABI-ul, SDK-urile, cele 35 de permisiuni și hash-urile bibliotecilor SimpleX și Tor din APK-ul Stable 0.66.232 deja verificat. Controalele existente pentru servicii Google, telefonie și endpoint-uri de apel rămân active. Orice actualizare intenționată a acestei baze cere revizuire explicită.
- **Diagnostic local.** Raportul de livrare grupează întârzierile după cauze cunoscute și adaugă numărul, media și maximul măsurătorilor de revenire pe rută din sesiunea curentă. Diagnosticul apelului arată cererile de refacere a semnalizării, reparațiile pe ruta curentă și așteptarea unei rute validate. Nu adaugă probe de rețea, identificatori de contacte sau telemetrie.
- **Anduranță.** Testul de reconectare sintetică rulează cel puțin 1.000 de cicluri, cu durată minimă configurabilă (12, 120 sau 600 secunde la lansarea manuală a fluxului de comunicații). Raportează și timpul mediu/maxim de livrare în simulare; acestea nu sunt măsurători ale rețelei Tor reale.
- **Comparații pe telefon.** Instrumentul local `python3 tool/android_observation.py` salvează un instantaneu JSON; folosește `--summarize 01.json 02.json 03.json` pentru rezumatul unei sesiuni și `--compare-sessions baseline.json candidate.json` pentru două liste JSON de instantanee. Compară PSS, temperatura bateriei și descărcarea măsurabilă a întregului telefon. Folosește același dispozitiv, condiții, sarcină și durate similare; deconectează USB între măsurători. Datele incomplete nu se interpretează drept zero.
- **Limite.** Emulatorul nu dovedește conectivitatea între două telefoane reale, CGNAT, comportamentul modemului, Bluetooth audio, temperatura sau autonomia reală. Aceste măsurători rămân teste pe dispozitive fizice. Transporturile SimpleX + Tor și logica funcționalităților rămân neschimbate.

## Istoric 0.66.232

Pachetul este `org.meshchat.messenger.stable` (6832). Compilarea de verificare produce un APK nesemnat.

- **Fișiere XFTP.** O reluare automată întreruptă de un apel, blocare sau trecerea în fundal poate continua în aceeași sesiune după revenirea în prim-plan și deblocare. Dacă pui transferul pe pauză și repornești aplicația, folosește butonul de reluare din conversație. Cât timp Android păstrează permisiunea valabilă, nu trebuie să cauți fișierul din nou. Oprirea explicită retrage accesul. Reluarea verifică identitatea contactului, conținutul fișierului și părțile confirmate. Un rezultat incert al trimiterii rămâne blocat până la clarificare.
- **Restaurare.** Un mesaj text obișnuit din altă conversație nu mai anulează confirmarea. Poți identifica fișierele găsite după numele local, conversație, dată și mărime. Modificările fișierelor selectate, descărcările concurente și referințele partajate continuă să blocheze operațiile incompatibile. Rămân limitele de 32 de fișiere și 20 MiB cumulat.
- **Apeluri.** Istoricul video prin Tor poate afișa rezoluția maximă transmisă și frecvența cadrelor măsurată. Apelurile de grup au un rezumat local al calității când există măsurători. Pentru apelurile directe, camera adaptivă pornește la 720p și trece la 1080p60 pe dispozitive compatibile, când conexiunea, codecurile și temperatura o permit. Captura revine la 720p când transmisia nu poate susține rezoluția mai mare. Mesajele online și semnalizarea folosesc în continuare SimpleX prin Tor.
- **Galerie.** Aplicația citește identificatorii din pagini criptate, limitează loturile procesate simultan și folosește pe Android o bază temporară privată pentru detectarea duplicatelor în galerii mari. Acolo ajung doar valori calculate cu o cheie aleatorie, valabilă pentru o singură scanare. Paginile se pot reconstrui din istoric.
- **Verificare.** Testele de transfer pe emulator folosesc fluxuri sintetice. Recepția pe două telefoane, comutarea Wi-Fi ↔ date mobile, butoanele de pe ecranul blocat, sunetul Bluetooth, temperatura și autonomia necesită verificări pe dispozitive fizice.

## Istoric 0.66.231

Pachetul este `org.meshchat.messenger.stable` (6831). Compilarea de verificare produce un APK nesemnat.

- **Fișiere mari.** La confirmare poți dezactiva reluarea automată. Dacă Android acordă acces persistent la citire, Messenger poate continua o serie XFTP începută după repornirea aplicației, în prim-plan, după deblocare. Verifică profilul, identitatea contactului, toate părțile deja trimise și conținutul întregului fișier. La un rezultat incert, trimiterea nu se repetă. Accesul expiră pentru reluare după șapte zile, iar permisiunile expirate se curăță la pornire. Rămâne disponibilă reselectarea manuală. Referințele de acces nu intră în copia de siguranță.
- **Pauză și progres.** Verificarea și criptarea locală se pot opri între blocuri de 256 KiB. SimpleX termină operația de rețea deja predată. După confirmarea compatibilității prin mesajele criptate existente, seriile noi folosesc părți de 64 MiB în loc de 512 MiB. Seriile începute își păstrează formatul. Estimarea pentru întregul fișier se afișează cât timp există o viteză recentă.
- **Apeluri.** Apelul video direct încearcă 1080p la 60 de cadre pe secundă numai dacă ambele telefoane, camera, codecurile, temperatura și rețeaua permit. La deteriorarea condițiilor, calitatea video scade pentru a păstra sunetul. Istoricul local criptat al apelului include măsurători disponibile, reconectări, limitări și motivul observat la întrerupere. Mesajele online rămân pe SimpleX prin Tor.
- **Galerie.** Indexul local criptat compară în loturi versiunile mesajelor și recitește paginile schimbate. Se poate reconstrui din istoric și este exclus din arhivă.
- **Restaurare.** Pentru același cont și același seif se pot alege până la 32 de atașamente interne lipsă, cel mult 20 MiB cumulat. Verificarea arhivei precedă confirmarea. Restaurarea este atomică și se oprește dacă datele s-au schimbat. Fișierele externe și transferurile XFTP sunt excluse.
- **Verificare pe dispozitive.** Sunt necesare două telefoane pentru a măsura apelurile lungi, schimbarea rețelei și a ieșirii audio, funcționarea cu ecranul blocat, consumul și temperatura. Pentru transferuri de 1–8 GiB trebuie încercate inclusiv repornirea, revocarea accesului și modificarea sursei.

## Istoric 0.66.230

Pachetul este `org.meshchat.messenger.stable` (6830). Compilarea de verificare produce un APK nesemnat.

- **Mesaje.** O oră de așteptare încheie verificările periodice pentru mesajele acceptate de SMP. Un mesaj nou de la contact sau o reîncercare manuală poate cere dovada salvării. Doar o confirmare validă marchează livrarea. Lipsa unui răspuns nu declanșează retrimiterea textului. Verificările folosesc în continuare SimpleX prin Tor.
- **Fișiere și copii de siguranță.** Messenger înregistrează într-o singură tranzacție mesajul XFTP segmentat, verificarea trimiterii și progresul seriei. La restaurarea individuală, fișierul și actualizarea mesajului se salvează împreună. Modificările concurente au prioritate. Reluarea unei serii după repornire cere în continuare verificarea fișierului reselectat.
- **Apeluri.** Telefonul reține temporar o cerere de reluare video Tor dacă partenerul detectează întreruperea mai devreme. Camera rămâne oprită până la o acțiune explicită. Comenzile întârziate ale ferestrei video nu pot redeschide microfonul după blocare. Pe camerele compatibile, Messenger poate reduce și frecvența capturii la încălzire prelungită. La revenirea la audio se încearcă prima dată ultima sursă de microfon funcțională.
- **Notificări și actualizări.** Preferința de afișare doar a expeditorului se aplică inclusiv la pornirea în fundal. Android urmărește separat confirmările de instalare manuale și automate. Messenger verifică sesiunile rămase fără rezultat și explică lipsa spațiului, anularea și confirmarea în așteptare.
- **Verificare pe dispozitive.** Rămân de măsurat pe două telefoane schimbarea rețelei și a ieșirii audio, acceptarea și refuzul pe ecranul blocat, apelurile lungi, temperatura, transferurile de 1–8 GiB și consumul în repaus. Testele compilate pentru Android necesită un dispozitiv pentru executare.

## Istoric 0.66.229

Pachetul este `org.meshchat.messenger.stable` (6829). Compilarea de verificare produce un APK nesemnat.

- Mesajele online folosesc în continuare SimpleX prin Tor. Confirmările incluse în răspunsurile criptate ale aceluiași contact pot elibera o coadă SMP veche de 128 de trimiteri. Lipsa unui răspuns nu confirmă livrarea. Diagnosticul grupează cauzele întârzierilor, iar revenirea pe rețea prioritizează mesajele în așteptare.
- La blocarea ecranului în timpul unui apel de grup în fereastra video, sesiunea continuă cu microfonul și camera oprite. Recuperarea video prin Tor repetă cererea în limite prestabilite. Detaliile apelului arată calitatea audio, iar fluxul video se adaptează rețelei și temperaturii.
- Pentru fișierele XFTP segmentate, conversația afișează progresul total și permite descărcarea și reunirea printr-o singură acțiune. Reluarea după ieșirea din conversație sau repornire cere reselectarea fișierului. Messenger verifică sursa și continuă după ultimul segment confirmat. Un rezultat incert blochează retrimiterea.
- Galeria poate parcurge peste 32.768 de rezultate, iar istoricul se decodează în loturi limitate. Verificarea copiei de siguranță se face separat de restaurare. Pentru același cont și același seif se poate recupera, cu confirmare, un atașament intern lipsă de cel mult 20 MiB. Fișierele externe, transferurile XFTP și copiile deja eliminate din arhivă sunt excluse. Recuperarea unei copii șterse local se poate face doar la cerere, dintr-o arhivă care încă o conține.
- Diagnosticul arată pe 24 de ore și pe 7 zile traficul aplicației disponibil în Android și nivelurile bateriei telefonului observate în timpul funcționării. Actualizatorul verifică sesiunile de instalare rămase fără rezultat și respectă refuzul utilizatorului.
- Rămân de măsurat pe telefoane reale apelurile cu ecranul blocat, schimbarea rețelei și a ieșirii audio, transferurile mari, Doze și autonomia.

## Istoric 0.66.228

Pachetul este `org.meshchat.messenger.stable` (6828). Compilarea de verificare produce un APK nesemnat.

- Mesajele folosesc în continuare SimpleX prin Tor. Ultimul dintre cele 128 de locuri pe destinatar rămâne pentru confirmări, indiferent de legătura SMP. O coadă veche de 128 așteaptă eliberarea unui loc. Schimbările rapide de rețea sunt grupate pe un interval mai scurt când există trafic în așteptare.
- La blocarea ecranului în timpul trecerii în fereastra video, apelul de grup nu redeschide microfonul. Dacă ambele încercări automate de refacere a canalului video Tor eșuează, utilizatorul poate reîncerca manual în apelul audio. Redarea audio poate începe de la primul pachet, iar camera evită capturi suplimentare când canalul video este ocupat.
- Istoricul XFTP se verifică în pagini și după primele 300 de elemente. Dacă rezultatul trimiterii este incert, căutarea continuă de la poziția salvată, fără să repete comanda.
- Pentru fișiere de peste 999.900.000 de octeți și până la 8 GiB, Messenger trimite succesiv segmente XFTP de cel mult 512 MiB. Pauza se aplică înaintea următoarei trimiteri, în sesiunea curentă. Pentru reunire în Messenger, destinatarul are nevoie de versiunea 0.66.228 sau mai recentă, toate segmentele descărcate și spațiu liber pentru export. Închiderea sesiunii poate impune reselectarea sursei pentru lucrările nepornite.
- Galeria păstrează temporar ordinea a cel mult 32.768 de rezultate. Ștergerea selectivă a copiilor locale necesită confirmare și reverificare. Mesajele rămân în conversație. Dimensiunea conținutului eliminat poate diferi de spațiul restituit de Android.
- În setările avansate, diagnosticul afișează timpul de așteptare și revenirea pe rețea. Contoarele locale la cerere separă traficul aplicației, timpul CPU al procesului și nivelul bateriei întregului telefon.
- Actualizarea automată urmărește rezultatul sesiunii Android. Erorile temporare permit reîncercarea după minimum 6 ore, 24 de ore, apoi 7 zile. Refuzul utilizatorului oprește reîncercările automate pentru acea versiune.
- Rămân de măsurat pe telefoane reale apelurile cu ecranul blocat, schimbarea rețelei și a ieșirii audio, transferurile mari, Doze și autonomia.

## Istoric 0.66.227


Pachetul este `org.meshchat.messenger.stable` (6827). Compilarea de verificare produce un APK nesemnat.

- Mesaje prin SimpleX și Tor. O coadă locală plină amână verificarea livrării fără a consuma una dintre cele cinci încercări. Sincronizarea grupează verificările pe destinatar într-o singură parcurgere a cozii.
- Dacă se întrerupe doar canalul video Tor, apelul audio continuă. Canalul video are două încercări de reconectare, iar camera rămâne oprită până când utilizatorul o repornește. Pauza de două minute din apelul de grup continuă în fundal. Dacă minimizezi un apel de grup activ în afara ferestrei video, poți auzi în continuare participanții. Camera, microfonul și înregistrarea se opresc. La revenire, le poți reactiva manual.
- Selectorul audio se actualizează la schimbarea ieșirii active și la conectarea sau deconectarea căștilor.
- XFTP salvează intenția de trimitere înaintea expedierii. Dacă lipsește răspunsul, verifică ultimele 300 de elemente de pe aceeași legătură fără a retrimite fișierul. Pentru copiile deteriorate sau indisponibile după restaurare, utilizatorul poate pregăti o cerere de retrimitere.
- Galeria reutilizează până la 2.048 de rezultate ordonate între pagini. Selecția continuă între pagini și numără o singură dată referințele la aceeași copie. Nu șterge atașamente.
- Instalarea automată se amână în timpul apelurilor și transferurilor active. Descărcările APK se pot relua din memoria cache în cel mult 24 de ore, dacă serverul acceptă reluarea. Se verifică întregul fișier și certificatul înainte de instalare.
- Verificările cu două telefoane reale rămân separate pentru Bluetooth și USB, ecran blocat, schimbarea rețelei, Doze și consumul bateriei.

## Istoric 0.66.226

Pachetul este `org.meshchat.messenger.stable` (6826). Compilarea de verificare produce un APK nesemnat.

- După redeschiderea selectorului audio, rezultatele și apăsările din sesiunea anterioară sunt ignorate. Lista se închide dacă se schimbă starea difuzorului.
- Un cadru capturat doar pentru previzualizare rămâne local chiar dacă rețeaua se eliberează în timpul capturii. După o pauză sau o schimbare de rută, trimiterea se reia cu un cadru nou.
- Android reduce dimensiunea imaginilor JPEG la decodare pentru rezoluțiile mici. Captura JPEG adaptivă intră în pauză când aplicația nu mai cere cadre timp de peste 900 ms.
- Când SimpleX afișează temporar o invitație pentru o descărcare XFTP deja solicitată, Messenger repetă citirea stării de cel mult trei ori, la intervale de 2, 4 și 8 secunde. Comanda de acceptare nu se repetă automat.
- Verificările pe telefoane reale rămân necesare pentru Bluetooth, USB, trecerile între Wi-Fi și date mobile în apel și consumul bateriei.

## Istoric 0.66.225

Pachetul este `org.meshchat.messenger.stable` (6825). Compilarea de verificare produce un APK nesemnat.

- Apăsarea lungă pe difuzor deschide selectorul în ecranul apelului. Selectorul se închide la blocare, schimbarea sesiunii sau trecerea în fundal. Prima selecție consumă cererea.
- Când canalul video prin Tor este ocupat, previzualizarea locală folosește o rezoluție mai mică. După pierderea confirmărilor video, se așteaptă confirmarea unui singur cadru de probă înainte de reluarea ritmului obișnuit. Sunetul și comenzile își păstrează prioritatea.
- Messenger salvează local starea descărcării înainte de a cere acceptarea unui fișier XFTP. După un răspuns întârziat poate verifica același transfer fără să repete acceptarea.
- În fundal, dacă Tor rulează și nu există trafic în așteptare, temporizatorul SMP poate aștepta până la următoarea reîncercare. Schimbarea rețelei rămâne tratată separat.
- Verificările cu două telefoane rămân necesare pentru rutele audio, întreruperile de rețea, apelurile de durată și măsurarea consumului în repaus.

## Istoric 0.66.224

Pachetul este `org.meshchat.messenger.stable` (6824). Compilarea de verificare produce un APK nesemnat.

- În apelurile individuale și de grup, țineți apăsat butonul difuzorului pentru a selecta ieșirea audio Android. O selecție întârziată expiră odată cu sesiunea.
- Pe aceeași rețea, încercările de revenire la P2P se răresc progresiv cât timp apelul funcționează prin Tor. Schimbarea rețelei rămâne tratată separat. Se păstrează regulile de consimțământ și modul Tor forțat.
- La pierderea rețelei, apăsările repetate pe o descărcare XFTP activă păstrează o singură verificare. Rezultatele vechi sunt ignorate la anulare sau închiderea profilului.
- Galeria păstrează până la 2.048 de rezultate ordonate în total și folosește pagini pentru colecții mai mari. Comparația evită o a doua scanare când toate dimensiunile sunt diferite.
- Harta locală filtrează citirile identice înainte de trimiterea către Flutter. Partajarea poziției în conversații rămâne independentă.
- Verificările cu telefoane reale pentru Bluetooth, USB, apeluri cu ecranul blocat și consum în repaus rămân separate de simulări.

## Istoric 0.66.223

Pachetul Stable este `org.meshchat.messenger.stable` (6823). APK-ul de verificare este nesemnat.

- Apăsarea scurtă pe difuzor păstrează comutarea rapidă. Apăsarea lungă enumeră ieșirile audio disponibile pentru apelul individual pe Android.
- În apelurile de grup, urmărirea vorbitorului se activează opțional când există video. Nivelul de zgomot se estimează local pentru fiecare sursă.
- Verificările XFTP folosesc un temporizator comun. Pauza nativă și fragmentarea peste 999.900.000 de octeți rămân indisponibile în formatul actual.
- Galeria permite ordonarea după dimensiune, filtrarea transferurilor, urmărirea comparației și selectarea copiilor vizibile. Selecția nu șterge date. Unele mesaje au aceeași referință de stocare.
- Verificați pe telefoane reale rutele Bluetooth și USB, acordul pentru P2P, schimbările de rețea, Doze și consumul în repaus.

## Istoric 0.66.222

Pachetul Stable este `org.meshchat.messenger.stable` (6822). Compilarea din Actions produce un APK nesemnat.

- Apeluri cu protecție împotriva închiderii unei invitații noi de către un eveniment vechi. Reîncercare limitată la schimbarea intrării audio și trecere mai rapidă la ruta Tor pregătită.
- Activitatea audio din grup se estimează local din nivelul sunetului. Zgomotul poate declanșa indicatorul.
- Compararea galeriei parcurge și colecțiile mai mari de 2.048 de rezultate. Datele de comparare rămân volatile.
- Verificările de stare XFTP se adaptează la apeluri, energie, rețea și coada de mesaje. Limita protocolului rămâne 999.900.000 de octeți. API-ul integrat permite anularea, fără pauză nativă garantată.
- Verificarea statică a adreselor STUN și TURN include bibliotecile native. Verificarea traficului pe dispozitive rămâne separată.

## Istoric 0.66.221

Pachetul Stable este `org.meshchat.messenger.stable` (6821). Compilarea din Actions produce un APK nesemnat. Pentru actualizarea de la 0.66.220 este necesară semnarea cu aceeași cheie. Păstrează datele aplicației.

## Modificări 0.66.221

- Apelurile P2P nu configurează serverele STUN publice din 0.66.220. Conectarea directă poate eșua mai frecvent în spatele NAT. Verificați revenirea pe Tor și acordul pentru conectare directă.
- Verificările XFTP în fundal sunt limitate și suspendate la pierderea rețelei. Compararea fișierelor locale XFTP folosește blocuri autentificate. Amprentele rămân în memoria ecranului.
- Galeria păstrează temporar până la 2.048 de rezultate pentru comparație. Pentru volume mai mari restrângeți filtrele. Verificați și navigarea înainte și înapoi cu timestamp-uri identice.
- Ritmul video de grup depinde de numărul participanților, disponibilitate, energie și latență. Testați un participant cu legătură lentă alături de unul cu legătură bună.

### Teste pentru 0.66.221

Rulați scenariul de navigare și blocare cu `flutter test test/navigation_integration_test.dart`. Acesta folosește profiluri simulate. Pentru verificarea notificărilor și a fișierelor cu implementarea Android, folosiți un dispozitiv ARM64 de test, cu pachetul de dezvoltare separat de Stable. Din directorul android rulați `RIPPLO_DEV_BUILD=true ./gradlew -Ptarget-platform=android-arm64 :app:connectedFullDebugAndroidTest`. Compilarea testelor în CI nu înseamnă că au rulat pe un telefon.

## Validare înainte de Stable

Candidatul 0.66.221 are nevoie de verificare pe două dispozitive. Pentru fiecare scenariu, notați versiunea fiecărui dispozitiv, rețeaua, rezultatul și durata. Evitați să colectați identități, coordonate sau conținutul conversațiilor.
- Verificați filtrele, navigarea la mesaj și paginarea cu peste 60 de fișiere. Verificați compararea la cerere inclusiv între pagini și pentru fișiere XFTP mari. Marcajele de transfer din copiile restaurate nu trebuie să reia operații native vechi.
- Testați timp de 60 de minute fiecare tip de apel, inclusiv în grup, cu schimbări între Bluetooth, cască și difuzor. Comparați separat 24 de ore în repaus pe aceleași rețele.
- Verificați expirarea pornirii microfonului și reluarea apelului. În centrul de transferuri verificați că fișierele ascunse nu apar la căutare sau în totaluri. Comparați dimensiunile declarate separat de traficul de rețea.

- Răspundeți în ultimele secunde. După confirmare, verificați că apelul se poate conecta după expirarea soneriei inițiale. Dacă rețeaua se întrerupe complet, verificați că așteptarea se încheie și că butonul de închidere rămâne funcțional.
- Apelați în ambele sensuri, audio și video, cu ecranul aprins și blocat. Verificați o singură acceptare la două apăsări, dispariția soneriei și sunetul bidirecțional. Repetați cu un telefon pe 0.66.220.
- Schimbați Wi-Fi cu date mobile în timp ce sună și în timpul apelului. Verificați revenirea prin Tor când conexiunea directă e indisponibilă. În Maximum Privacy verificați că apelul direct necesită acord.
- Testați alertele private, conversațiile ascunse și blocarea aplicației. Verificați că istoricul rămâne ascuns inclusiv la închiderea apelului.
- Întrerupeți transferul unei fotografii, al unui PDF și al unui videoclip, reporniți aplicația și verificați integritatea și numărul de copii. Testați anularea, trimiterea de text în paralel și continuarea cozii XFTP după o eroare.
- Verificați vizibilitatea Radar de pe al doilea telefon la oprire manuală și la expirarea celor zece minute, inclusiv după trecerea în fundal.
- Comparați consumul și memoria cu 0.66.220 în condiții identice, în repaus, în apel și cu animațiile activate. Înregistrați separat timpul până la primul sunet și până la confirmarea fișierului.

## Verificări 0.66.218

- Compilarea Android pentru ramurile `build/messenger-smp-stable-*` păstrează candidatul numai după succesul verificărilor Flutter și al integrării native pe același commit. Semnarea și publicarea rămân separate.
- În testele de integrare, serverele SMP și XFTP comunică într-un spațiu de rețea local izolat, printr-un proxy de test. Testul Tor separat verifică administrarea locală a serviciilor onion. Aceste teste nu măsoară latența internetului.
- Testele de stres folosesc 100 de apeluri simulate, cel puțin 100 de întreruperi de rețea, 100.000 de mesaje și un flux direct criptat de 2.000.000.000 de octeți în memorie, cu verificare SHA-256. Limita XFTP rămâne 999.900.000 de octeți. Progresul, viteza și durata estimată apar numai dacă motorul furnizează contoare compatibile. Confirmarea livrării rămâne separată.
- Raportul de apel măsoară primul cadru audio recepționat după conectare, când acesta trece prin decodorul aplicației. Nu măsoară timpul de redare în difuzor.

### Măsurători pe dispozitive

Pe același telefon folosiți `python3 tool/android_observation.py --serial SERIAL` înainte și după 24 de ore de repaus, apoi separat pentru 60 de minute de apel video. Salvați local rezultatele și comparați cu `python3 tool/android_observation.py --compare start.json end.json`. Repetați intervalele pe fiecare versiune și comparați numai condiții similare. Scoateți cablul între probe. Consumul reflectă întregul telefon. Memoria PSS poate lipsi când procesul este oprit.

Verificați separat Doze, microfonul, difuzorul, Bluetooth, reconectarea cu ambii participanți în rețele mobile diferite, TalkBack și afișarea la 60, 90 și 120 Hz. Testați restaurarea unei copii de siguranță pe un profil de test, fără a suprascrie date personale. Comparați identitatea, contactele, mesajele, atașamentele și setările de confidențialitate.

[Diagnostic și recuperare SimpleX 0.66.214](RECOVERY-0.66.214.md)

[Audit tehnic SimpleX pentru 0.66.213](AUDIT-0.66.213.md)

[Audit și verificări pentru 0.66.212](AUDIT-0.66.212.md)

Mesajele online folosesc SimpleX prin Tor. Dacă Tor nu este disponibil, verifică starea conexiunii și coada de livrare. Wi-Fi local, Wi-Fi Direct, Bluetooth și LoRa rămân opțiuni locale. [Condiții SimpleX](assets/simplex-conditions.md) · [Licență AGPLv3](LICENSE)

## Asocierea contactelor

O singură invitație Messenger prin internet este suficientă pentru mesaje și semnalizarea apelurilor. La prima folosire, acceptați condițiile SimpleX pe fiecare telefon. Acordul pentru o conexiune directă rămâne separat. Codul QR local și verificarea identității funcționează și offline.

Activarea din Adaugă un contact include contactele existente și viitoare. O activare limitată anterior la anumite contacte nu se extinde automat. Pentru contactele deja autorizate, Messenger verifică rutele salvate și încearcă automat să le refacă printr-o conexiune locală autentificată, dacă setările permit. După prima sincronizare pe 0.66.207, aplicația poate recupera la distanță indexul pierdut al unei conexiuni verificate, dacă baza locală SimpleX păstrează aceeași conexiune și același contact. Datele de recuperare rămân pe dispozitiv și sunt excluse din backup. Dacă această recuperare nu este posibilă, deschideți aplicația pe ambele telefoane în apropiere. Dacă nu mai există nicio rută comună și telefoanele sunt la distanță, folosiți invitația obișnuită din Adaugă un contact. Păstrați contactul și istoricul existent.

În 0.66.208, codul QR poate include atât datele locale, cât și invitația SimpleX. Așteptați pregătirea codului online și confirmați adăugarea pe telefonul care îl scanează. Pentru un contact verificat cu o asociere incompletă, o invitație nouă cu aceeași identitate poate adăuga o rută de recuperare chiar dacă vechea conexiune încă apare activă. Nu ștergeți conversația. Un cod marcat ca local nu include invitația online.

În monitor, Tor arată starea proxy-ului local. SimpleX SMP arată disponibilitatea legăturii cu interlocutorul. Permisiunea pentru apeluri directe nu confirmă conectarea. Bifele albastre apar doar după confirmarea citirii, cu opțiunea activată pe ambele dispozitive. PQXDH rămâne neconfirmat până când sesiunea atestă folosirea unei chei de unică folosință.

## Diagnosticarea conexiunii în 0.66.209

Într-o conversație individuală, deschideți capsula de securitate și apoi **Diagnosticare conexiuni**. Monitorul separă starea locală Tor și SMP de confirmarea recentă primită de la contact. Afișează mesajele în așteptare și restricțiile Android raportate. Disponibilitatea locală a apelurilor nu garantează traversarea NAT sau calitatea audio și video.

**Repară automat** verifică starea locală și poate trimite o cerere criptată, fără a porni un apel. Pentru răspunsul de diagnostic, actualizați ambele telefoane și verificați reciproc identitatea. Un telefon offline poate răspunde mai târziu la mesajele obișnuite. Lipsa confirmării nu șterge contactul și nu dovedește pierderea mesajului.

Dacă o rută acceptă mesaje fără să le livreze, verificarea automată poate cere confirmarea pe o rută alternativă. Doar un răspuns autentificat privind lipsa mesajului permite retrimiterea lui prin acest mecanism. Când există o legătură locală autorizată cu un contact verificat, aplicația poate negocia o rută paralelă. Restricțiile profilului rămân active.

## Verificări pentru 0.66.211

- Raportul de livrare indică prin `path211` prima etapă în așteptare. O conexiune locală activă la SimpleX nu dovedește primirea mesajului. Verifică separat confirmările și istoricul la revenirea din modul avion sau după repornire.
- În apeluri, confirmarea afișării alertei este distinctă de primirea invitației. Două telefoane actualizate pot semnala și o alertă blocată. Afișarea nu garantează că soneria este audibilă.
- Verifică schimbarea Wi-Fi ↔ date mobile în apel, cu și fără căști. Măsoară autonomia pe dispozitive fizice. Modul economic se actualizează la schimbarea vizibilității aplicației.

## Verificări pentru 0.66.210

- Comută între Wi-Fi și date mobile în timpul asocierii și al livrării. Verifică reluarea prin SimpleX și Tor, inclusiv confirmările de citire în rafală.
- Verifică apelurile în ambele sensuri, cu trecere pe Tor și revenire la legătura directă. Pierderile audio se afișează numai pentru intervalele măsurate. Urmărește adaptarea video la creșterea treptată a latenței și izolarea participanților cu conexiuni lente.
- Compară contoarele timerWakes și nativeWakes din diagnostic pe intervale egale de repaus. Măsoară separat consumul pe telefoane reale cu ecranul stins. Contoarele indică activitatea aplicației, nu energia consumată.

## Verificări pentru 0.66.209

Cu ambele telefoane actualizate, verificați în ambele sensuri livrarea după schimbarea rețelei și după deblocarea telefonului la repornire. Pentru o probă în fundal, stingeți ecranul destinatarului, trimiteți un mesaj și apoi apelați. Verificați ora notificării și soneria înainte de redeschiderea conversației. Repetați după o perioadă de repaus. Android poate restricționa serviciul în fundal.

În Confidențialitate maximă se păstrează exclusiv rutele online autorizate prin Tor. Descoperirea locală nu este activată pentru a ocoli această restricție. Verificarea identității singură nu oferă adresa unei cozi SMP.

## Verificarea unui apel individual

Folosește două telefoane cu 0.66.207, contacte asociate prin SimpleX, Tor conectat și permisiuni de microfon și cameră. Pentru proba pe date mobile dezactivează Wi-Fi și Bluetooth pe ambele.

1. În Setări → Profil, criptare și diagnostic → Diagnostic apeluri, activează „Forțează apelul prin Tor”. Se aplică următorului apel individual inițiat de tine. Dacă Tor eșuează, testul nu încearcă o rută directă.
2. Vorbiți pe rând și porniți camerele. Verificați sunetul și imaginea în ambele sensuri. Folosiți „Copiază raportul apelului” pe fiecare telefon. Raportul stă în memorie, iar copierea îl trimite în clipboard.
3. Verificați `mode=Tor only`, `onionOpened=true` și creșterea contoarelor de octeți Tor în ambele sensuri, separat pentru audio și video. RTT zero indică lipsa măsurătorii. Golurile audio nu reprezintă un procent de pachete pierdute.
4. Repetați fără comutator cu o conexiune directă indisponibilă. Căutați `mode=auto` și trafic media Tor. Acest pas verifică trecerea automată. CGNAT singur nu garantează eșecul P2P. Dacă ruta directă funcționează, interlocutorul poate vedea IP-ul. Testați și schimbarea Wi-Fi → date în timpul apelului.
5. Repetați cu ecranul blocat și aplicația în fundal. Verificați soneria pe telefonul destinatar și reluarea după pierderea rețelei.

Raportul 0.66.207 păstrează `automaticFallback=true` după o trecere automată reușită prin Tor, chiar dacă ulterior apare `path=P2P`. `p2pReturns` numără revenirile directe reușite. `torSetupMs` măsoară ultima configurare reușită a canalului audio Onion, iar `torActiveMs` însumează timpul conectat prin Tor. Contoarele media arată traficul efectiv.

## Arhivă

Descrierile de mai jos sunt istorice. Opțiunile de transport și instrucțiunile de configurare vechi nu se aplică versiunii 0.66.207.

<details>
<summary>Documentație până la 0.66.186</summary>

# Messenger Stable 0.66.186 · candidat Android ARM64

<img src="public/icon_android.png" width="92" alt="Messenger">

Această ramură pregătește actualizarea pentru [Messenger Stable 0.66.185](https://github.com/lwxifer10000/Messenger-/releases/tag/v0.66.185). Versiunea stabilă folosește identificatorul `org.meshchat.messenger.stable`. Pentru actualizare, instalează APK-ul semnat peste versiunea stabilă, fără dezinstalare sau ștergerea datelor.

Mesajele online folosesc releele disponibile. Apelurile directe nu configurează servere STUN publice. Un participant cu versiune veche poate trimite un candidat public. Wi-Fi local, Wi-Fi Direct, Bluetooth și LoRa rămân disponibile. Mesajele online folosesc SimpleX prin Tor.

[Configurarea apelurilor online](#mesaje-și-apeluri-prin-internet) · [Licență AGPLv3](LICENSE)

## Setări în versiunea de dezvoltare

Profilul, confidențialitatea și aspectul rămân în partea de sus. În Comunicare găsești conversațiile, apelurile și notificările. Conexiuni grupează rețeaua și stațiile radio. Sistem include copiile de siguranță, bateria și actualizările. Opțiunile pentru dispozitive apar doar când sunt disponibile.

Pentru actualizare, deschide Setări → Actualizări și informații → Verifică acum.

## Ce se schimbă în 0.66.181

Pentru contactele verificate reciproc, aplicația poate folosi automat relee publice când conexiunea directă nu este disponibilă. Actualizați ambele telefoane. [Livrare, metadate vizibile și limite](RELEE-MESAJE.md)

## Ce se schimbă în 0.66.180

Mesageria trece la P2P fără server. Actualizați ambele telefoane. Conexiunile directe pot dezvălui adresa IP interlocutorului. [Detalii și limite](VERSIUNE-0.66.180.md)

## Ce se schimbă în 0.66.179

Diagnostic automat în monitorul de securitate și rutare adaptivă. [Detalii și limite](VERSIUNE-0.66.179.md)

## Ce se schimbă în 0.66.178

Comenzi separate pentru transporturi, asociere automată și recepție în fundal. [Detalii și limite](VERSIUNE-0.66.178.md)

## Ce se schimbă în 0.66.177

Cinci remedieri pentru apelurile directe, sincronizarea Nostr și Briar, radar și harta Live Location. [Detalii și limite](VERSIUNE-0.66.177.md)

## Ce se schimbă în 0.66.176

Șapte remedieri pentru sincronizarea Nostr, confirmările WebRTC, trasee, Live Location, radar și atlasul offline. [Detalii și limite](VERSIUNE-0.66.176.md)

## Ce se schimbă în 0.66.175

Sincronizare Nostr, confirmări WebRTC, poziții GPS, suspendarea radarului fără contacte și descărcare cu progres și anulare în Setări → Sistem → Hartă stradală offline. [Detalii și limite](VERSIUNE-0.66.175.md)

## Ce se schimbă în 0.66.159

Recuperarea mesajelor folosește mai puține rescrieri, sunetul are o cale de rezervă mai rapidă în grupuri, iar locația live filtrează variațiile GPS mici. [Detalii și limite](VERSIUNE-0.66.159.md)

## Ce se schimbă în 0.66.158

Pachetele neconfirmate pot fi recuperate după repornire. Apelurile de grup verifică separat sunetul și imaginea, iar localizarea live reduce interogările fără semnal GPS. [Detalii și limite](VERSIUNE-0.66.158.md)

## Ce se schimbă în 0.66.157

Am revizuit recepția în fundal, recuperarea apelurilor și consumul în timpul partajării locației. [Modificări și limite](VERSIUNE-0.66.157.md)

## Ce se schimbă în 0.66.156

Apelurile de grup pot schimba ruta separat pentru fiecare participant. Locația live poate continua cu ecranul stins. Am îmbunătățit recuperarea apelurilor și livrarea în fundal. Vezi [cerințele și limitele](VERSIUNE-0.66.156.md).

## Ce se schimbă în 0.66.127

- Coada Android păstrează o copie privată a fragmentului incomplet înainte de trunchiere. Dacă rescrierea e blocată, permite adăugări limitate și livrează în ordine mesajele cu confirmare de la începutul cozii.
- După o eroare la salvarea conversației, Messenger poate recupera contorul de necitite din istoricul local la repornire, fără să anuleze o citire deja salvată.
- Dezactivarea SimpleX folosește un marcaj de rezervă dacă preferința principală nu poate fi modificată. Dacă stocarea refuză toate scrierile, verifică setarea după repornire.
- În apelurile individuale, durata și detectarea întreruperilor folosesc un ceas monoton. Apelantul respinge răspunsurile primite după termen.
- Motorul SimpleX evită semnalările offline repetate între rețele nevalidate. Descrierea modului Echilibrat explică situația în care telefonul se încarcă.

## Ce se schimbă în 0.66.126

- Confirmările de livrare și citire sunt salvate înainte de actualizarea cozii. Aplicația reîncearcă salvarea contorului de necitite după erori temporare.
- La dezactivarea SimpleX, motorul primește comanda de oprire chiar dacă scrierea preferinței eșuează.
- Coada locală păstrează separat porțiunea deteriorată și poate livra înregistrările valide precedente. Compactarea amânată nu blochează mesajele cu confirmare internă.
- Apelurile individuale verifică data invitației și folosesc timpul rămas pentru sonerie. Ofertele vechi fără dată sunt respinse.
- În fundal, schimbările rapide de rețea sunt verificate în loturi. Secure Vault explică diferențele dintre istoricul individual și apelurile de grup.

## Ce se schimbă în 0.66.125

- Istoricul apelurilor exclude conversațiile ascunse, inclusiv la reapelare. Alertele de apel maschează numele și când notificările obișnuite afișează contactele.
- Apelurile individuale verifică termenul și la acceptare, chiar dacă temporizatorul întârzie.
- Mesajele locale primite direct folosesc coada criptată Android. După o eroare prelungită, rezervarea se eliberează pentru următoarea atașare. Dacă istoricul s-a salvat, reîncercarea confirmării interne nu repetă procesarea în aceeași serie.
- O activare SimpleX întârziată respectă dezactivarea ulterioară. Schimbările rapide de rețea nu mai forțează retrimiterea confirmărilor la fiecare eveniment.
- La recrearea serviciului, Android reverifică recepția în fundal și când motorul radio este deja pornit.

## Ce se schimbă în 0.66.124

- Mesajele locale blocate de o eroare temporară de salvare sunt reîncercate automat, cu intervale progresive și fără confirmare înainte de salvare.
- Dezactivarea SimpleX are un termen de așteptare. Repornirea așteaptă eliberarea instanței precedente.
- Apelurile de grup țin cont de anulările primite în timpul altui apel și verifică expirarea la acceptare. O invitație eligibilă poate primi alertă la minimizare pentru timpul rămas.
- Invitațiile individuale cu ceasul înainte cu mai mult de 45 de secunde sunt ignorate.
- Cu retransmiterea oprită, radiourile locale se suspendă după o perioadă de grație în fundal, protejând apelurile și transferurile active. SimpleX ține cont și de termenul confirmărilor destinatarului.

## Ce se schimbă în 0.66.123

- Confirmările locale de salvare și citire sunt păstrate pe disc până la procesare și pot fi preluate în fundal. Acceptarea la releu rămâne distinctă de livrare.
- Pornirea SimpleX are termen de așteptare și o singură inițializare în curs. Reluarea inboxului de către serviciul autorizat este separată de ecranul permisiunilor.
- Invitațiile locale expiră după timpul rămas. Apelurile de grup ignoră invitațiile anulate de inițiator și pot primi semnalizarea pe Wi-Fi compatibil în fundal.
- Mai puține verificări între cererile de confirmare și verificări țintite pentru contacte cu stare veche. Serviciul de retransmitere respectă dezactivarea opțiunii.
- Notificările locale de grup verifică rolurile, restricțiile temporare și generația membrilor înainte de afișare.

## Ce se schimbă în 0.66.122

- La repornirea serviciului Android, Messenger poate relua procesarea mesajelor cu identitatea locală salvată și permisiunile existente. Descoperirea locală oprită rămâne oprită.
- Verificările SimpleX au limite de timp la schimbarea rețelei. Revenirea în aplicație ține cont de rotația verificărilor pentru liste mari de contacte.
- O invitație locală întârziată sau anulată nu mai pornește o nouă sonerie. După închiderea unui apel pe ecranul blocat se anulează verificările periodice.
- Verificări mai rare ale inboxului inactiv în fundal. Evenimentele noi continuă să declanșeze sincronizarea.

## Ce se schimbă în 0.66.121

- Recuperarea mai rapidă a paginilor restante în fundal, cu limită de lucru între verificările periodice.
- Reluarea sincronizării după o cerere blocată a listei de contacte SimpleX.
- Mai puține reconectări la revenirea în aplicație și verificări mai rare pe rețele nevalidate. Expedițiile în pauză nu mai declanșează interogări individuale de stare.

## Ce se schimbă în 0.66.120

- Dacă toate abonamentele SimpleX ale contactului sunt suspendate, telefonul poate solicita prin legătura locală autorizată mesajul lipsă, inclusiv cu internet activ.
- Recepția prin evenimente se reia automat după o eroare, cu încercări distanțate. Verificarea abonamentelor acordă prioritate mesajelor în așteptare și păstrează rotația pentru restul contactelor.
- Mesajele în pauză, cele cu retrimitere manuală și atașamentele lipsă nu mai accelerează singure verificările periodice.
- În apelurile de grup, pierderea prelungită a unui participant nu mai închide automat apelul pentru ceilalți participanți conectați.

## Ce se schimbă în 0.66.119

- Monitorul de securitate se deschide prin comanda de accesibilitate în conversații și grupuri. Meniurile, taburile și selectoarele anunță fiecare etichetă o singură dată.
- Panourile au o comandă de închidere în română și engleză. Atingerea spațiului liber din interior nu declanșează o acțiune.
- Citatele și atașamentele pot fi derulate când tastatura lasă puțin spațiu. Eliminarea unui atașament are o zonă tactilă de 48 × 48 dp.
- Butonul pentru recentrarea hărții rămâne accesibil în modul peisaj.

## Ce se schimbă în 0.66.118

- Meniurile mesajelor și conversațiilor folosesc același stil pentru pictograme, selecție și acțiuni de ștergere.
- Dialogurile înguste așază acțiunile vertical când textul mărit are nevoie de mai mult loc.
- Monitorul de securitate, filtrele de reacții și radarul au selectoare uniforme. Contrastul comenzilor pentru fișiere și linkuri se adaptează accentului ales.
- Panourile de atașamente, Setări, Secure Vault și Meshtastic au fost rafinate. Comenzile de zoom sunt separate de scara și atribuirea hărții.

## Ce se schimbă în 0.66.117

- **Messenger Signature** aduce o bară de navigare cu patru destinații, contrast adaptat accentului și suprafețe mai întunecate în AMOLED.
- Butoanele, selectoarele și panourile folosesc aceleași proporții și reacții la apăsare. Avertismentele lungi pot fi derulate cu tastatura deschisă.
- Conversațiile au separatoare discrete, un antet adaptabil și comenzi de scriere mai ușor de atins. Monitorul de securitate păstrează verificările existente și separă culorile de stare de accentul personalizat.
- Setările grupează aspectul și securitatea, apoi conversațiile, apelurile și notificările. Copiile de siguranță și opțiunile avansate rămân în secțiunea Sistem.
- Actualizare din Setări → Avansate → Actualizări și informații → Verifică acum. Identificatorul Android, baza de date și protocoalele rămân neschimbate.
- Rămâne o versiune de test. Capturile sunt realizate cu date sintetice în Flutter. Testarea pe dispozitive fizice, cu TalkBack și la 60–120 Hz rămâne necesară.

## Ce se schimbă în 0.66.116

- **Înainte de actualizare**, salvează separat ce vrei să păstrezi din Decoy PIN. Profilul alternativ și serviciul său de fundal au fost eliminate. Datele lui rămân criptate, fără acces din noua interfață. Secure Vault și conversațiile ascunse rămân disponibile.
- Înregistrarea apelurilor de grup pornește numai la apăsarea butonului de către gazdă, după acordul tuturor. Înregistrările existente păstrează perioada de retenție.
- SimpleX rămâne ruta principală. Rezerva Nostr configurată explicit se reia pe același dispozitiv pentru contacte verificate. Maximum Privacy blochează ruta directă. Releul poate vedea IP-ul și metadatele.
- În codul de dezvoltare, pentru textele din grupuri comune, ambii participanți activează „Activează rezerva pentru grupuri” în profilul celuilalt, la „Rezervă SimpleX · Nostr”, după configurarea releului. Opțiunea este implicit oprită. Confirmările se înregistrează separat pentru fiecare membru.
- „Activează fișierele prin Nostr” permite atașamente Messenger până la 20 MiB per fișier, cu reluare pe loturi. Pentru grupuri sunt necesare ambele opțiuni pe fiecare telefon. Vezi [politica de transfer și limitele](docs/ULTRA_PRIVATE_ROUTES.md).
- Verificările SimpleX se răresc în repaus când lipsesc evenimentele native. Detaliile livrării apar la atingerea mesajului sau în Informații.
- Setări separate pentru apeluri și notificări. Rețelele, bateria și actualizările se găsesc în Avansate.

**Versiune de test.** Nu folosi pentru conversații sensibile.

## Ce se schimbă în 0.66.113

- **Tor nativ pe Android ARM64**, fără aplicație Tor separată. Din scutul conversației sau din Setări → Confidențialitate, selectează Maximum Privacy, activează SimpleX prin Tor și aplică profilul tuturor conversațiilor. SimpleX necesită activare separată și o rută asociată.
- **Rutare experimentală.** Messenger verifică circuitul și configurația proxy înainte de pornirea SimpleX. Când Tor nu este disponibil, mesajele fără rută permisă rămân în coadă. La reconectare, expedierea lor poate fi reluată automat.
- Maximum Privacy păstrează implicit mesageria locală. Rutele locale directe rămân permise. Apelurile, transferurile XFTP noi și actualizările automate rămân suspendate. Verificarea manuală a actualizărilor nu trece prin Tor.

Versiune de test. Tor nu garantează anonimatul. Circuitul Tor și schimbarea rețelei pe dispozitive fizice necesită validare. Nu folosi această versiune pentru conversații sensibile.

## Ce se schimbă în 0.66.112

- **Security Status Monitor Premium.** Atinge scutul din antetul conversației pentru a vedea verificarea identității, sesiunea Signal, starea Triple Ratchet și dovada folosirii unei prechei postcuantice de unică folosință. În grup sunt evaluate doar sesiunile acestui telefon cu fiecare membru.
- **Transport și confidențialitate.** Panoul separă disponibilitatea rutelor de confirmările de livrare. Atinge un rând pentru explicații în română sau engleză.
- **Trei profiluri pentru toate conversațiile de pe telefon.** Balanced rămâne implicit. Performance încearcă întâi conexiunea locală directă pentru mesajele text eligibile. Maximum Privacy permite doar mesagerie locală directă. Poți previzualiza efectele înainte de aplicare, inclusiv din Setări → Confidențialitate.

**Important pentru Maximum Privacy.** În 0.66.112 Tor nu era integrat. Acest profil suspendă SimpleX, XFTP, apelurile și actualizările automate. Mesajele fără o rută permisă așteaptă. Trecerea la alt profil poate relua trimiterea lor. Alertele rămân private, iar vizibilitatea, confirmările de citire și previzualizările automate rămân oprite. Poți verifica manual actualizările.

Versiune de test. Profilurile nu garantează anonimatul. Nu folosi această versiune pentru conversații sensibile.

## Ce se schimbă în 0.66.111

[Administrarea grupurilor](docs/ULTRA_GROUP_ROLES.md) include roluri, restricții temporare, moderare atribuită, interdicții și transferul administrării cu acceptare. După restaurarea unei copii, drepturile sunt reverificate înainte de participare.

**Funcții experimentale. Actualizați toate telefoanele din grup.** Versiunile anterioare pot ignora restricțiile. Dacă un dispozitiv se pierde în timpul transferului, grupul poate rămâne fără administrator activ. Recuperarea administratorului sau confirmarea schimbării sale cere răspunsuri concordante de la toți ceilalți membri, minimum doi. În grupurile cu două persoane, cu liste diferite sau cu toate dispozitivele restaurate simultan, verificarea poate rămâne blocată. Nu folosiți această versiune de test pentru conversații sensibile.

## Ce se schimbă în 0.66.110

[Apelurile de grup](docs/ULTRA_GROUP_INTERNET.md) sunt experimentale. Actualizați toate telefoanele participante. Din antetul grupului, selectează apel audio sau video și invită două sau trei persoane. Pentru internet, fiecare pereche trebuie să fie asociată prin SimpleX și să permită WebRTC. Modul direct poate dezvălui adresa IP celorlalți participanți.

Fila Apeluri include istoricul individual și accesul protejat la înregistrările de grup. Înregistrarea necesită acordul tuturor. [Ghidul versiunii](VERSIUNE-0.66.110.md) explică admiterea unui participant, reconectarea, Picture-in-Picture și limitele testării.

## Ce se schimbă în 0.66.109

Dacă mesajul a ajuns prin Bluetooth, dar s-au pierdut ambele confirmări, Messenger poate cere destinatarului să confirme salvarea. SimpleX reia mai repede operațiunile noi după o eroare de stocare. La deschiderea linkurilor, aplicația poate semnala local adrese înșelătoare.

Actualizează ambele telefoane din **Setări → Sistem → Actualizări și informații → Verifică acum**. Păstrează aplicația instalată și confirmă actualizarea în Android. [Notele versiunii](VERSIUNE-0.66.109.md) descriu verificările și limitele testelor.

## Ce se schimbă în 0.66.108

Dacă mesajul a ajuns prin Bluetooth, dar confirmarea s-a pierdut, Messenger poate cere dovada salvării fără retrimiterea textului. Aplicația verifică separat abonamentele SimpleX și poate relua salvarea întreruptă. [Auditul livrării](MESSAGE_DELIVERY_AUDIT.md) explică testele și limitele lor.

În **Setări → Sistem → Actualizări și informații → Verifică acum**, confirmă instalarea în Android fără a dezinstala Messenger. Actualizează ambele telefoane pentru noile cereri de confirmare. Păstrează o copie criptată și codul de recuperare separat.

## Ce se schimbă în 0.66.107

Am grupat bifa de identitate, scutul Triple Ratchet și cheia postcuantică într-un chenar lângă numele contactului. Ține apăsat pe fiecare simbol pentru explicație. În grupuri, scutul și cheia descriu sesiunile telefonului tău cu membrii grupului. [Vezi toate stările și culorile](VERSIUNE-0.66.107.md).

Lista de conversații, inclusiv secțiunile Fixate și Arhivate, nu mai afișează indicatorii de securitate. Confirmările de livrare și citire din mesaje rămân neschimbate.

Din 0.66.106, intră la **Setări → Sistem → Actualizări și informații → Verifică acum**. Confirmă instalarea în Android fără a dezinstala Messenger.

## Ce se schimbă în 0.66.106

Setările au acum un card pentru profil și trei secțiuni, **Personal**, **Conexiuni** și **Sistem**. [Ghidul setărilor](docs/SETARI-0.66.106.md) arată unde găsești comenzile existente.

În conversații, bifa verde confirmă verificarea locală a identității. Scutul verde indică dovezi Triple Ratchet în ambele sensuri, iar cheia verde indică folosirea unei prechei postcuantice de unică folosință. Fiecare simbol se afișează separat. Ține apăsat pe simbol pentru explicație sau deschide detaliile contactului.

În 0.66.105, apasă **Setări → Actualizări → Verifică acum**. Din 0.66.106, opțiunea se află în **Setări → Sistem → Actualizări și informații**. Confirmă instalarea în Android fără a dezinstala Messenger.

## Ce se schimbă în 0.66.105

Versiunea de test include corecțiile din cele două audituri de după 0.66.104. Confirmările automate de citire țin cont de mesajele vizibile, iar o miniatură deteriorată nu mai blochează istoricul. Conexiunile locale se pot relua după erori. La schimbarea rețelei, Messenger reevaluează rutele SimpleX și semnalizarea apelului. Alegerea dosarului declanșează verificarea necesității primei copii criptate, iar aplicația recitește fișierul salvat.

În Messenger, deschide **Setări → Actualizări → Verifică acum** și confirmă instalarea în Android. Păstrează o copie de siguranță criptată și codul de recuperare separat. Dacă vii de la o versiune anterioară 0.66.77, salvează separat ciornele și copiile SMS/MMS private din Messenger, deoarece migrarea le elimină.

## Ce se schimbă în 0.66.104

Chatul încarcă pagini de 80 de mesaje și permite căutarea în întregul istoric. Am corectat așteptarea confirmărilor SimpleX după schimbarea ceasului și reluarea apelurilor când prima cerere de reconectare se pierde. Aplicația verifică noua copie de siguranță înainte de a o retrage pe cea anterioară.

În Messenger, deschide **Setări → Actualizări → Verifică acum** și confirmă instalarea în Android. Păstrează o copie de siguranță criptată înainte de instalare. Dacă vii de la o versiune anterioară 0.66.77, salvează separat ciornele și copiile SMS/MMS private din Messenger, deoarece migrarea le elimină.

## Ce se schimbă în 0.66.103

Istoricul conversațiilor se încarcă în loturi de până la 128 de mesaje. Am corectat ordinea salvărilor și ștergerilor, confirmările de livrare întârziate și gestionarea permisiunilor retrase în timpul apelurilor sau al conexiunilor locale. Am actualizat Guava și am verificat pachetul semnat cu Android Build Tools.

Pentru actualizare deschide **Setări → Actualizări → Verifică acum**. Păstrează o copie de siguranță criptată înainte de instalare. [Detalii și limite](VERSIUNE-0.66.103.md) · [Rezultatele testelor](TEST_MATRIX.md)

## Ce se schimbă în 0.66.102

Actualizează ambele telefoane pentru confirmarea criptată după salvarea mesajului pe ruta locală. Pe versiunile care nu au negociat funcția, o confirmare de transport poate preceda salvarea. Citirea rămâne separată. Pentru instalare, deschide **Setări → Actualizări → Verifică acum**.

Consultați [corecțiile pentru invitații](VERSIUNE-0.66.101.md) și [cele cinci cazuri de livrare](VERSIUNE-0.66.102.md). Versiunea 0.66.103 include și corecțiile ulterioare din audit.

## Ce se schimbă în 0.66.99

[Scutul Triple Ratchet](VERSIUNE-0.66.99.md) indică datele SPQR observate local în ambele sensuri cu fiecare contact. Ține apăsat pe scut pentru explicații. Cheia verde continuă să indice separat folosirea unei prechei postcuantice de unică folosință.

## Ce s-a schimbat în 0.66.98

- **Fotografii și clipuri.** Galeria elimină locația și alte metadate din formatele compatibile. Dacă procesarea eșuează, trimiterea se oprește. Opțiunea Fișier permite trimiterea originalului după avertisment.
- **Notificări și vizibilitate.** Mesajele sunt mascate implicit. Profilul rămâne ascuns până când îl faci vizibil timp de 10 minute. Poți opri separat conexiunile locale.
- **Apeluri și linkuri.** Aplicația cere acordul înaintea primului apel direct prin internet și înainte de încărcarea clipurilor YouTube sau TikTok. Ascunderea IP-ului în apeluri necesită un releu TURN cu TLS configurat pentru fiecare contact.
- **Acces local.** Poți activa blocarea imediată. Restaurarea cere autentificarea telefonului. Diagnosticul maschează adresele, iar copiile sensibile din clipboard expiră când Android permite.

[Setări în tema închisă](https://github.com/lwxifer10000/Messenger-/blob/v0.66.98/docs/Messenger-0.66.98-RO-dark.png) · [Tema deschisă](https://github.com/lwxifer10000/Messenger-/blob/v0.66.98/docs/Messenger-0.66.98-RO-light.png)

## Ce s-a schimbat în 0.66.97

- **Cheia verde apare lângă numele grupului** în lista de conversații, în antetul chatului și în meniul grupului. Ține apăsat pe cheie pentru explicația în română sau engleză.
- **Ce confirmă cheia.** Telefonul tău a confirmat că fiecare sesiune a ta cu ceilalți membri a fost inițiată cu o cheie postcuantică de unică folosință. Fiecare telefon verifică propriile sesiuni. Telefonul tău nu poate verifica sesiunile dintre ceilalți membri.
- **Dacă lipsește o singură confirmare**, cheia grupului rămâne ascunsă. La resetarea unei sesiuni, pictograma dispare din grupurile afectate până la reconfirmare. Absența ei nu înseamnă că mesajele sunt necriptate.
- **Verificare locală.** Conversațiile vizibile care au membri comuni folosesc aceeași verificare pentru fiecare identitate. Verificarea nu trimite mesaje sau cereri către membrii grupului.

În exemplele cu date fictive, „Drumeții” are toate confirmările. În „Familie” lipsește una.

[Lista în tema închisă](https://github.com/lwxifer10000/Messenger-/blob/v0.66.97/docs/messenger-0.66.97-groups-dark.png) · [Lista în tema deschisă](https://github.com/lwxifer10000/Messenger-/blob/v0.66.97/docs/messenger-0.66.97-groups-light.png) · [Antet în tema închisă](https://github.com/lwxifer10000/Messenger-/blob/v0.66.97/docs/messenger-0.66.97-group-dark.png) · [Antet în tema deschisă](https://github.com/lwxifer10000/Messenger-/blob/v0.66.97/docs/messenger-0.66.97-group-light.png)

[Blocare RO](docs/messenger-0.66.91-lockPrompt.png) · [Blocare EN](docs/messenger-0.66.91-lockEnglish.png) · [Deblocare](docs/messenger-0.66.91-lock.png) · [Persoane](docs/messenger-0.66.91-people.png) · [Radar](docs/messenger-0.66.91-radar.png) · [Busolă](docs/messenger-0.66.91-compass.png) · [Emoji](docs/messenger-0.66.91-emoji.png) · [Personaje](docs/messenger-0.66.91-characters.png) · [Distribuire](docs/messenger-0.66.91-tiktok.png)

Imaginile sunt randări ale interfeței Flutter cu date de test și valori simulate pentru GPS, busolă, Bluetooth și LoRa.

## Ce înseamnă o singură bifă

„Preluat de releu · se așteaptă confirmarea telefonului” înseamnă că SimpleX a primit mesajul criptat. Chiar dacă telefonul este pornit, Messenger poate să nu fie conectat sau confirmarea poate întârzia. Dacă Android a oprit complet Messenger, redeschide aplicația ca să reia conexiunea. Nu e nevoie să deschizi conversația. Denumirea rețelei de sus indică legătura disponibilă acum. Pentru contactele asociate, Messenger încearcă mai întâi SimpleX.

Cu 0.66.81 sau mai nou pe ambele telefoane, Messenger poate cere și printr-o conexiune locală directă confirmarea unui mesaj text acceptat de releu. Cererea criptată conține identificatorul mesajului. Destinatarul confirmă numai după ce verifică mesajul salvat. Nu trebuie să deschidă conversația. Dacă unul dintre telefoane are o versiune veche, confirmările prin SimpleX funcționează în continuare.

[Pictogramă](public/icon_android.png) · [Revocare](docs/messenger-0.66.91-revoke.png) · [Meniu conversații](docs/messenger-0.66.91-chatMenu.png) · [Paletă](docs/messenger-0.66.91-appearance.png)

## Cum adaugi un prieten prin SimpleX

1. Actualizați ambele telefoane la **0.66.106**. Fiecare telefon are nevoie de acces la internet. Puteți folosi date mobile sau rețele Wi-Fi diferite, cu Bluetooth oprit.
2. În **Conversații**, apasă pictograma QR și alege **Codul meu → Invită un prieten**. La prima folosire, citește condițiile furnizorilor SimpleX și confirmă dacă ești de acord.
3. Trimite **în privat** mesajul complet. Invitația este pentru o singură persoană și expiră în 48 de ore. Oricine primește linkul îl poate folosi primul.
4. Pe celălalt telefon deschide invitația în Messenger sau copiază tot mesajul în **Adaugă un contact → Lipește linkul**. Verifică numele și identificatorul, apoi apasă **Adaugă** și confirmă folosirea SimpleX dacă apare solicitarea.
5. Lasă Messenger să se conecteze pe ambele telefoane până se încheie asocierea. Pentru probă, trimite un mesaj și așteaptă confirmarea livrării. Contactul rămâne **Neverificat**. Compară identitățile prin QR când vă întâlniți.

Generează o invitație nouă pentru fiecare persoană. Codurile din versiunile vechi și opțiunea **Invitație locală** păstrează schimbul local de date de contact. **Trimite linkul de instalare** distribuie pagina descărcărilor, fără codul personal.

## Acțiuni la apăsare lungă

- **Pe un mesaj** poți reacționa rapid, alege alte emoji, răspunde, copia text, redirecționa, selecta mai multe mesaje, consulta detaliile, fixa sau șterge. Apasă din nou aceeași reacție pentru a o retrage. Fixarea este locală. Clienții mai vechi pot afișa reacțiile ca răspunsuri cu emoji.
- **Șterge pentru mine** elimină mesajul de pe dispozitiv. Pentru propriile mesaje există separat opțiunea **Retrage**. Redirecționarea este disponibilă pentru text și atașamentele mici stocate în conversație. Transferurile externe sau fișierele indisponibile nu pot fi redirecționate direct.
- **Pe o conversație** poți marca drept citit sau necitit, fixa, opri notificările, selecta mai multe conversații, arhiva sau șterge. Un marcaj manual de necitit nu anulează confirmările deja trimise. Conversațiile fixate se păstrează pe acest dispozitiv.

## Aspect și setări

Sunt disponibile **20 de culori de accent** și un selector personalizat. Dimensiunea textului urmează Android. Pictogramele, chenarele și comenzile din setări au fost actualizate, inclusiv istoricul radio, starea conexiunii, alertele Meshtastic și harta offline. Lista dispozitivelor conectate se găsește în **Setări → Conexiuni → Rețea → Diagnosticare conexiuni**.

[Invitație](docs/messenger-0.66.91-invite.png) · [Lipește linkul](docs/messenger-0.66.91-paste.png) · [Mesaj](docs/messenger-0.66.91-actions.png) · [Conversații](docs/messenger-0.66.91-chatMenu.png) · [Culori](docs/messenger-0.66.91-appearance.png) · [Rețea](docs/messenger-0.66.91-network.png)

[Conexiune radio](docs/messenger-0.66.91-radioHealth.png) · [Alerte](docs/messenger-0.66.91-raTitle.png) · [Istoric](docs/messenger-0.66.91-archiveTitle.png) · [Hartă](docs/messenger-0.66.91-atlasTitle.png)

Capturile sunt randări ale interfeței Flutter în română, cu profiluri fictive.

## Restaurare și confidențialitate

Copiile noi păstrează identitatea și istoricul criptat. Sesiunile active de mesagerie, asocierile locale SimpleX și parolele TURN sunt excluse. La restaurare, Messenger verifică identitatea și reface sesiunile individual. Dacă refacerea eșuează, contactul respectiv rămâne în așteptare și aplicația reîncearcă.

**După o restaurare**, refă asocierile SimpleX și verifică setările de apel. Dacă ai configurat anterior apelurile unui contact, acestea rămân dezactivate până le configurezi din nou. O actualizare obișnuită peste versiunea anterioară păstrează asocierile și setările.

Când Messenger se blochează, închide redarea și încearcă să elimine copiile temporare decriptate audio și video. La pornire curăță și fișierele temporare rămase de la cameră și de la afișarea fotografiilor.

**Dacă vii de la o versiune anterioară 0.66.77**, salvează separat ciornele și copiile SMS și MMS pe care dorești să le păstrezi din vechiul modul. Migrarea elimină definitiv aceste date private din Messenger. Mesajele din aplicația SMS a telefonului rămân intacte.

## Fișiere offline prin SimpleX XFTP

Într-o conversație individuală asociată prin SimpleX, alege **+ → Fișier → SimpleX XFTP**. După încărcarea completă, destinatarul poate descărca fișierul când revine online, inclusiv după deconectarea expeditorului. Fișierele criptate sunt păstrate temporar de releele XFTP. Actualizează ambele telefoane la 0.66.75 sau mai nou înainte de folosire.

Pentru XFTP, alege un fișier de până la 999 MB. **Transfer direct** păstrează limitele anterioare de până la 2 GB prin internet sau Bluetooth și peste 2 GB prin Wi-Fi local. **Galerie** continuă să folosească transferul existent.

## Confirmări de citire

Activează **Setări → Personal → Conversații și media → Confirmări de citire** pe ambele telefoane. Opțiunea este oprită inițial. Două bife conturate arată livrarea. Două bife pline arată că destinatarul a deschis conversația și aplicația lui a confirmat citirea. Confirmările se aplică mesajelor noi din conversațiile individuale compatibile, prin SimpleX, Wi-Fi local și Bluetooth.

## Remedieri după audit

În 0.66.73, Messenger recuperează confirmări de livrare pierdute prin SimpleX și păstrează necitite mesajele primite în spatele ecranului de apel. Dacă salvarea unui mesaj eșuează, poți reîncerca din chat. Apelurile anulate înainte să ajungă invitația nu mai pornesc soneria în scenariul testat.

Pentru confidențialitate, o înregistrare vocală în curs se anulează când începe un apel, când se blochează aplicația sau când aceasta trece în fundal. [Raportul de audit](AUDIT-0.66.73.md) descrie și schimbările din notificări și diagnosticare.

## Butoanele de apel

În apelul video găsești, de la stânga la dreapta, microfonul, difuzorul, camera, schimbarea camerei și închiderea apelului. O linie peste microfon sau cameră înseamnă că funcția este oprită. Difuzorul activ are fundal deschis. În timpul conectării camerei, poți apăsa din nou pe indicator pentru anulare.

<p>
  <img src="test/goldens/messenger-call72-dark.png" alt="Apel video cu difuzorul activ" width="270">
  <img src="test/goldens/messenger-audio72-dark.png" alt="Apel audio cu microfonul și camera oprite" width="270">
</p>

*Exemple generate în interfața Messenger cu participanți, imagini și valori FPS simulate.*

[Pictogramele de apel](lib/ui/components/signal_call_paths.dart) sunt adaptate din [Signal Android](https://github.com/signalapp/Signal-Android/tree/a5642218c72b961f98ebc60be5b2255c04f171cb), Signal Messenger, LLC și colaboratorii proiectului, sub licența AGPL-3.0-only.

## Apeluri, livrare și fotografii

- Când pierzi Wi-Fi, Messenger încearcă să continue apelul prin date mobile. Păstrează același apel și camera aleasă dacă era pornită. Poate exista o scurtă pauză până se stabilește legătura. Ambele telefoane trebuie să permită continuarea apelului prin internet.
- A doua bifă apare după ce Messenger de pe telefonul destinatarului confirmă salvarea mesajului. Dacă prima confirmare se pierde, aplicația o poate retrimite și când conversația rămâne necitită.
- Fotografiile din **Galerie** și din cameră apar în istoricul conversației individuale pe ambele telefoane după transferul prin internet. În chatul deschis cu un contact verificat, fotografiile de până la 20 MiB se încarcă automat. Pentru imagini mai mari, apasă pictograma fotografiei pentru vizualizare sau săgeata pentru salvarea originalului.

## Bara de scriere

- Atinge camera pentru o fotografie sau ține-o apăsată pentru a filma.
- Ține apăsat microfonul și ridică degetul pentru a trimite mesajul vocal. Glisează la stânga pentru anulare sau în sus pentru a continua înregistrarea fără să ții degetul pe ecran. O atingere scurtă pornește înregistrarea cu butoane de anulare și trimitere.
- Apasă **+** pentru **Galerie**, **Fișier** și **Locație**. Când scrii, butonul de trimitere apare în dreapta, iar **+** se mută în câmpul de text.
- Alege **Arată pozele și clipurile recente** dacă vrei să apară miniaturile deasupra celor trei opțiuni. **Galerie** funcționează și fără acces la fotografiile recente.

<p>
  <img src="test/goldens/messenger-compose70-dark.png" width="270" alt="Bara de scriere, cu butonul plus în dreapta">
  <img src="test/goldens/messenger-panel70-dark.png" width="270" alt="Miniaturi și cele patru opțiuni pentru atașamente">
</p>

Capturi de test cu date simulate. Vezi și [bara](test/goldens/messenger-compose70-light.png) și [panoul](test/goldens/messenger-panel70-light.png) în tema deschisă.

[Pictogramele barei](lib/ui/components/signal_composer_paths.dart) sunt adaptate din [Signal Android](https://github.com/signalapp/Signal-Android/tree/a5642218c72b961f98ebc60be5b2255c04f171cb), Signal Messenger, LLC și colaboratori, sub [licența GNU AGPLv3](LICENSE).

## Actualizări și confirmări de livrare

Deschide **Setări → Sistem → Actualizări și informații → Verifică acum**. Alege **Actualizează** în mesajul afișat sau **Instalează** în setări. La prima instalare din aplicație, Android îți poate cere să permiți instalarea din Messenger. Confirmă actualizarea în fereastra Android. Dacă pornești din 0.66.68, după acordarea permisiunii poate fi necesar să revii și să apeși încă o dată **Instalează**.

În conversații, cercul punctat arată că trimiterea este în curs sau că mesajul așteaptă o conexiune. O bifă încercuită indică preluarea pentru livrare sau o livrare parțială în grup. Două bife apar după confirmarea livrării. Două bife pline indică citirea confirmată într-un chat individual.

Formele vectoriale pentru trimitere, preluare și livrare provin din [Signal Android](https://github.com/signalapp/Signal-Android/tree/a5642218c72b961f98ebc60be5b2255c04f171cb/app/src/main/res/drawable) de la Signal Messenger, LLC și colaboratori, sub [licența GNU AGPLv3](LICENSE). Messenger le redă în Flutter cu nuanțele temei conversației.

[Vezi exemplul de conversație cu date simulate](test/goldens/messenger-bife69-dark.png)

## Videoclipuri și apeluri

- Messenger solicită 60 FPS la 720p când camera permite acest ritm în modul Android normal. Fluxul se poate adapta la 45 sau 30 FPS. Atinge indicatorul din apel pentru ritmul camerei, limita de captură și detalii despre flux.
- Clipurile atașate au miniaturi locale. Pentru linkuri YouTube și TikTok, furnizorii externi pot vedea IP-ul la încărcare. Poți activa miniaturile externe în **Setări → Personal → Conversații și media → Previzualizări video automate**.
- Atinge clipul ca să îl pornești în Messenger. TikTok primește comanda de pornire cu sunet și repetare. Pentru YouTube, aplicația solicită interfața și subtitrările în română. Calitatea este gestionată de YouTube.
- În conversațiile individuale, **+ → Galerie** acceptă clipuri de până la 2 GB. Pentru transferurile mari, miniatura apare după ce destinatarul a acceptat și salvat clipul.

### Exemple de interfață

Capturile Flutter conțin date simulate. Paginile de redare au fost testate cu imagini locale, cu răspunsurile platformelor simulate. Conținutul și elementele afișate de site-uri pot diferi.

![Chat și apel video](docs/mostra-0.66.68-chat-apel.png)
![Comenzile de redare în Messenger](docs/mostra-0.66.68-playere.png)

## Mesaje și apeluri prin internet

Pentru contactele deja asociate, Messenger încearcă mai întâi **SimpleX SMP** la trimiterea mesajelor text prin Wi-Fi sau date mobile. Dacă releele nu pot prelua mesajul, Messenger încearcă rutele locale disponibile. Mesajele neconfirmate rămân în coadă.

**Actualizează ambele telefoane.** După asocierea prin SimpleX, deschide profilul contactului și alege **Apeluri WebRTC**. Pe fiecare telefon introdu adresa, utilizatorul și parola primite de la furnizorul TURN. Folosește `turns:gazdă:port` pentru TLS. În profilurile care permit TURN fără TLS poți folosi și `turn:gazdă:port`. Alege **Testează releul TURN** și salvează setările. Testul verifică alocarea unei adrese pe releu, fără să inițieze un apel.

SimpleX transmite invitația și semnalizarea inițială. Apelurile online individuale și de grup și transferurile WebRTC prin internet necesită TURN. Furnizorul poate vedea IP-ul tău. APK-ul nu include date de acces la un releu. Dacă acesta nu este disponibil, aplicația nu încearcă o conexiune directă prin internet. Apelurile prin Wi-Fi local funcționează fără TURN.

Pe Wi-Fi local, apasă camera când dorești să pornești video. Dacă motorul video se oprește, poți încerca din nou în același apel. Pe internet, după acceptare, telefoanele actualizate pot repeta o dată negocierea inițială WebRTC.

La actualizare, configurațiile TURN valide sunt păstrate, inclusiv cele care permiteau anterior conexiuni directe. Pentru un contact fără releu configurat, apelurile online rămân oprite până la configurare.

Camera folosește profilul **HD 720p la maximum 60 FPS**. Messenger adaptează ritmul în funcție de cameră, procesor și conexiune. Vocea are prioritate când banda disponibilă scade.

[Wi-Fi](docs/webrtc-0.66.68-compact.png) · [Date mobile](docs/webrtc-0.66.68-mobile.png) · [Tabletă](docs/webrtc-0.66.68-tablet.png)

[Verificări și limite](AUDIT-0.66.98.md) · [WebRTC pentru Android](https://github.com/webrtc-sdk/android)

## Mesaje și setări

<p>
<img src="test/goldens/meshtastic-setup-light.png" width="270" alt="Alegerea unei stații prin Bluetooth, Wi-Fi sau USB">
<img src="test/goldens/meshtastic-chat-dark.png" width="270" alt="Canalul activ și destinatarul în chatul Meshtastic">
<img src="test/goldens/settings-radio-dark.png" width="270" alt="Setări LoRa cu stația oprită">
<img src="test/goldens/settings-radio-connected-light.png" width="270" alt="Setări LoRa cu stația conectată">
<img src="test/goldens/messenger-handover-dark.png" width="270" alt="Mesaje de test livrate prin Wi-Fi, date mobile, LoRa și Bluetooth">
<img src="test/goldens/messenger-documents-dark.png" width="270" alt="Transfer de documente într-o conversație simulată">
<img src="test/goldens/meshtastic-power-dark.png" width="270" alt="Reconectare Meshtastic și căutare economică cu date simulate">
<img src="test/goldens/messenger-outbox-dark.png" width="270" alt="Mesaje în așteptare cu date simulate">
<img src="test/goldens/meshtastic-alerts-dark.png" width="270" alt="Alerte Meshtastic și ore de liniște">
<img src="test/goldens/meshtastic-unread-dark.png" width="270" alt="Mesaje radio necitite cu noduri simulate">
<img src="test/goldens/meshtastic-photos-dark.png" width="270" alt="Fotografii prin Meshtastic cu date simulate">
<img src="test/goldens/meshtastic-atlas-dark.png" width="270" alt="Hartă cu noduri simulate în zona Brașov">
<img src="test/goldens/meshtastic-metrics-dark.png" width="270" alt="Semnal și baterie cu date simulate">
<img src="test/goldens/meshtastic-compass-dark.png" width="270" alt="Busola către un punct de test">
</p>

APK-ul este semnat cu o cheie de test. Fă o copie de siguranță înainte de instalare. Scripturile GitHub Actions moștenite sunt arhivate în [docs/workflows-upstream](docs/workflows-upstream) pentru a evita declanșarea publicării automate a proiectului original.


Vezi [editorul de canale și confirmările](VERSIUNE-0.65.1.md), [opțiunile de chat, telemetrie și USB](VERSIUNE-0.65.0.md) și [noutățile Meshtastic și verificările versiunii 0.64.3](VERSIUNE-0.64.3.md).

Vezi [ghidul versiunii 0.64.2 și limitele funcțiilor](VERSIUNE-0.64.2.md).

Messenger este o variantă independentă a [Ripplo v0.64.0](https://github.com/Nahida4479/Ripplo/releases/tag/v0.64.0), commit `6bec185b90b9ccffbbca88b218f37b265bbd92eb`, distribuită sub [GNU AGPLv3](LICENSE). Modificările din 16 decembrie 2026 includ numele, traducerea română, identificatorul Android, eliminarea variantei Google Play și separarea pachetelor de actualizare. Autorii și istoricul proiectului original sunt indicați în [documentația originală](README.upstream.md).

## Istoricul versiunilor

<details>
<summary>Arhivă pentru versiunile anterioare, inclusiv funcțiile retrase</summary>

Ghidurile din această secțiune descriu versiunile istorice. Începând cu 0.66.62, aplicația folosește exclusiv SimpleX pentru mesajele și invitațiile prin internet.

## Apeluri video pe Wi-Fi și date mobile în 0.66.57

Messenger evită schimbările repetate de rezoluție când semnalul oscilează. Pe telefoanele compatibile pregătește următoarea rezoluție în timp ce transmite imaginea curentă. Receptorul poate recupera primul cadru al noii rezoluții când fragmentele ajung în altă ordine.

[Cum verifici apelul](VERSIUNE-0.66.57.md) · [Comparația cu 0.66.56 și limitele simulărilor](AUDIT-0.66.57.md)

## Imaginea interlocutorului în 0.66.56

Orientarea se aplică la redarea fiecărui cadru. La trecerea pe Full HD și între rezoluțiile superioare, Messenger poate păstra camera deschisă și imaginea vizibilă. Am adăugat recuperarea mai rapidă după pierderea unui fragment video.

[Verificarea pe două telefoane](VERSIUNE-0.66.56.md) · [Teste și limite](AUDIT-0.66.56.md)

## Pornirea camerei pe Wi-Fi în 0.66.55

Apasă o dată pe cameră chiar dacă apelul afișează „Audio · 12 kbps”. Messenger afișează conexiunea locală folosită și repetă măsurătoarea înainte să renunțe la video. Poți anula verificarea apăsând din nou. Dacă verificarea expiră, apelul continuă cu sunet.

[Cum testezi pe două telefoane](VERSIUNE-0.66.55.md) · [Verificări și limite](AUDIT-0.66.55.md)

## Frecvență video adaptivă în 0.66.54

În modul Automat, Messenger poate trece de la 30 la 60 FPS în timpul apelului. Aplicația verifică separat fiecare rezoluție, telefonul care transmite, cel care redă și starea legăturii. Indicatorul din dreapta sus arată cadrele primite ↓ și trimise ↑ pe secundă.

[Ghid pentru apeluri](VERSIUNE-0.66.54.md) · [Testele și limitele versiunii](AUDIT-0.66.54.md)

## Video adaptiv până la 4K UHD în 0.66.53

În apelurile video, indicatorul din dreapta sus arată conexiunea, rezoluția transmisă și cadrele pe secundă în ambele direcții. Modul Automat poate urca la Full HD, QHD și UHD pe două telefoane compatibile, cu accelerare hardware H.264 și o legătură stabilă. Calitatea efectivă diferă între telefoane și rețele.

[Ghid și capturi](VERSIUNE-0.66.53.md) · [Verificări și limite](AUDIT-0.66.53.md)

## Cameră și apeluri Wi-Fi în 0.66.52

Messenger orientează automat imaginea după senzor și ecran. În modul Automat, camera poate reveni la HD în același apel după ce se îmbunătățește conexiunea Wi-Fi locală. Pentru contactele cu apeluri SimpleX configurate, continuarea prin internet este activată implicit și poate consuma date mobile.

[Ghid și capturi](VERSIUNE-0.66.52.md) · [Verificări și limite](AUDIT-0.66.52.md)

## Apeluri HD între date mobile și Wi-Fi în 0.66.51

Messenger urmărește stabilitatea întârzierii pe MQTT și WebRTC. Rotația fixă de 180° din această versiune a fost eliminată în 0.66.52. Închiderea ferestrei flotante oprește camera și păstrează apelul audio. Folosește butonul roșu pentru a încheia apelul.

[Ghid pentru apeluri](VERSIUNE-0.66.51.md) · [Măsurători comparative](AUDIT-0.66.51.md)

## Apeluri pe conexiuni fluctuante în 0.66.50

Messenger poate recupera pachetele de voce sosite în ordine inversă și adaptează compresia camerei la ritmul transmisiei prin WebRTC sau MQTT. Apasă pe durata apelului pentru a vedea pachetele recuperate și cele lipsă.

[Ghid și capturi](VERSIUNE-0.66.50.md) · [Măsurători și limite](AUDIT-0.66.50.md)

## Apeluri HD prin WebRTC și MQTT în 0.66.49

[Ghid pentru calitate și consum de date](VERSIUNE-0.66.49.md) · [Rezultate și limite](AUDIT-0.66.49.md)

Modul Automat este activ implicit. Pe legături rapide, apelurile pot ajunge la 720p și aproximativ 24 fps prin WebRTC sau 20 fps prin MQTT. Vocea folosește Opus cu o țintă de până la 48 kbps. Apasă durata apelului video pentru a vedea câte cadre trimiți și primești. Poți selecta Economic pentru a reduce traficul.

## Continuarea apelurilor prin MQTT în 0.66.48

[Configurare pe ambele telefoane](VERSIUNE-0.66.48.md) · [Verificări tehnice](AUDIT-0.66.48.md)

Dacă WebRTC pierde legătura într-un apel activ început prin SimpleX, Messenger poate continua conversația prin MQTT fără o nouă sonerie. Activați amândoi **Apeluri prin MQTT** în profilul contactului și folosiți un releu TLS comun. Modul exclusiv TURN blochează transferul automat.

## De la Wi-Fi local la internet în 0.66.47

[Activare și test pe două telefoane](VERSIUNE-0.66.47.md) · [Verificări tehnice](AUDIT-0.66.47.md)

Dacă Wi-Fi se întrerupe în timpul unui apel local, Messenger poate continua același apel audio sau video prin internet. Activați amândoi **Continuă apelurile Wi-Fi prin internet** în profilul contactului, la **Apeluri prin SimpleX**. Opțiunea este oprită implicit. Se pot aplica tarife de date.

## Reconectarea apelurilor în 0.66.46

[Cum testezi trecerea de pe Wi-Fi pe date mobile](VERSIUNE-0.66.46.md) · [Verificări tehnice](AUDIT-0.66.46.md)

Dacă se pierde legătura WebRTC în timpul unui apel prin SimpleX, două telefoane actualizate pot restabili sunetul și imaginea în același apel. Poți urmări reconectarea inclusiv în Picture-in-Picture. Camera pe care ai oprit-o rămâne oprită.

## Apeluri prin SimpleX și MQTT în 0.66.45

[Configurarea ambelor telefoane](VERSIUNE-0.66.45.md) · [Verificări tehnice](AUDIT-0.66.45.md)

## Transferuri și apeluri în 0.66.44

[Apeluri între date mobile și Wi-Fi](VERSIUNE-0.66.44.md) · [Verificări tehnice](AUDIT-0.66.44.md)

Dacă apeși pe telefon în timpul reconectării sau ai activate doar mesajele, în chat vezi ce trebuie configurat pentru SimpleX. La transferurile mari poți urmări viteza și timpul rămas. Două telefoane actualizate pot recupera blocuri pierdute cât timp sesiunea rămâne deschisă.

## Fișiere prin internet în 0.66.43

[Cum trimiți un fișier](VERSIUNE-0.66.43.md) · [Verificările efectuate](AUDIT-0.66.43.md)

Pe ambele telefoane Android ARM64, configurează SimpleX și TURN pentru contact. Folosește **+ → Fișier** în conversația directă. Dacă nu există o legătură locală, aplicația afișează **Internet** înainte să confirmi. SimpleX transmite invitația criptată. WebRTC transferă fișierul după ce destinatarul alege unde îl salvează.

Limita este 2 GB prin internet sau Bluetooth. Prin Wi-Fi local poți trimite și fișiere mai mari. Pentru transferuri prin internet ține ambele aplicații deschise. Se pot aplica tarife de date. Transferurile WebRTC online folosesc TURN.

## Apeluri, fișiere mari și conversații

[Ce aduce 0.66.42](VERSIUNE-0.66.42.md) · [Audit și verificări rămase](AUDIT-0.66.42.md) · [Exemple de emoji animate](docs/emoji-0.66.42.gif)

Actualizează ambele telefoane. Pentru fișiere mai mari de 2 GB folosește **+ → Fișier** într-o conversație directă prin Wi-Fi. Bluetooth acceptă până la 2 GB. Pentru apeluri pe Android ARM64, opțiunea **Apeluri prin SimpleX** din profilul contactului folosește SMP pentru invitație și WebRTC pentru media.

<img src="test/goldens/messenger-attachments-dark.png" width="245" alt="Meniu de atașamente">

## Primire mai rapidă prin SimpleX

Actualizează ambele telefoane Android ARM64. Messenger reacționează la evenimentele SimpleX și în fundal cât timp procesul rulează. Vezi [rezultatele probei locale și limitele versiunii 0.66.41](VERSIUNE-0.66.41.md).

## Relee automate pe Android

Pe ambele telefoane Android ARM64, activează **Setări → Rețea → Date mobile de rezervă** și **MQTT după SimpleX**. La prima asociere ține telefoanele conectate local și la internet. Dacă SimpleX era deja activ, pornește doar noua opțiune. Asocierile existente se păstrează.

Pentru texte, Messenger încearcă Wi-Fi local, Bluetooth și LoRa, apoi rutele SimpleX și în final MQTT. Opțiunea pregătește automat conexiunile MQTT pentru contactele cu SimpleX activ și păstrează releele configurate manual. Mosquitto, EMQX și HiveMQ sunt servicii publice de test. Operatorii pot vedea adresa IP, orele și volumul traficului.

Vezi [configurarea și limitele versiunii 0.66.40](VERSIUNE-0.66.40.md) și [capturile cu opțiunile din profilul contactului](VERSIUNE-0.66.39.md).

Pentru compilare rulează mai întâi `bash tool/simplex/android.sh`. Biblioteca ARM64 provine din [SimpleX Chat v7.1.7, AGPLv3](https://github.com/simplex-chat/simplex-chat/tree/v7.1.7).

## Video HD prin internet și apeluri cu ecranul blocat

Într-un apel prin internet, pornește camera și apasă **Economic** pentru a selecta **Automat**. Pe o conexiune stabilă, Messenger poate trimite până la 720p la maximum 10 cadre pe secundă. Dacă blochezi ecranul, camera se oprește. Un serviciu Android ajută conversația audio să continue și afișează butonul **Încheie apelul**. Vezi [configurarea, captura și limitele versiunii 0.66.36](VERSIUNE-0.66.36.md).

## Apeluri pe conexiuni mobile instabile

În apel, apasă pe rândul cu durata pentru a vedea întârzierea dus-întors. Dacă aceasta crește, Messenger reduce traficul video pentru a acorda prioritate vocii. La revenirea din fundal, aplicația verifică rețeaua și poate grăbi reconectarea. Vezi [captura de ecran, verificările și limitele versiunii 0.66.35](VERSIUNE-0.66.35.md).

## Apeluri primite în fundal pe Android

Când Messenger și conexiunea la releu rămân active în fundal, poți răspunde sau respinge un apel prin internet din notificarea **Apeluri**. Unele telefoane pot suspenda aplicația sau conexiunea. Vezi [configurarea, testele și limitele versiunii 0.66.34](VERSIUNE-0.66.34.md).

## Apeluri audio și video prin internet mobil

Pentru varianta prin MQTT folosiți aceeași versiune pe ambele telefoane. În conversație, apăsați pe numele contactului, configurați același releu MQTT cu TLS și porniți **Apeluri prin internet** pe ambele dispozitive. La conectarea prin releu, camera pornește în modul Economic dacă alegi să o activezi. Vezi [pașii de configurare, capturile și limitele versiunii 0.66.33](VERSIUNE-0.66.33.md).

## Video HD pe Wi-Fi local

Începe un apel audio și apasă pe cameră. Butonul din dreapta sus arată rezoluția imaginii tale. Apasă-l ca să reduci traficul sau să revii la calitatea automată. Pentru 720p, ambele telefoane au nevoie de 0.66.32, iar camera și legătura trebuie să permită această rezoluție. Vezi [capturile de ecran și limitele versiunii 0.66.32](VERSIUNE-0.66.32.md).

## Apeluri locale cu video opțional

Începe cu un apel audio. Când ambele telefoane au versiunea 0.66.31 și o legătură Wi-Fi stabilă, fiecare persoană poate porni separat camera. Dacă treci pe Bluetooth, Messenger păstrează doar vocea. După o întrerupere, camera rămâne oprită până când o pornești din nou. Vezi [comenzile, limitele și testele pentru 0.66.31](VERSIUNE-0.66.31.md).

## Transferuri între Wi-Fi și Bluetooth

Când legătura se schimbă în timpul trimiterii, Messenger verifică ce fragmente are deja destinatarul și reia transferul cu cele lipsă. Într-un grup, fiecare telefon confirmă separat salvarea fișierului. Vezi [scenariile de test și limitele versiunii 0.66.30](VERSIUNE-0.66.30.md).

## Schimbarea conexiunii în timpul trimiterii

Dacă Wi-Fi nu mai răspunde și ai deja o legătură Bluetooth cu același telefon, Messenger poate continua pe Bluetooth. Când Wi-Fi revine, aplicația verifică dacă legătura este stabilă înainte de a o prefera din nou. Vezi [scenariile pentru Wi-Fi, Bluetooth și Meshtastic din 0.66.29](VERSIUNE-0.66.29.md).

## Funcționarea cu ecranul stins

În modurile „Echilibrat” și „Economic”, Messenger rărește căutările automate Wi-Fi Direct și anunțurile Bluetooth. Verificarea conexiunii cu stația Meshtastic continuă separat. Dispozitivele noi pot fi găsite mai târziu. Vezi [intervalele, testele și limitele versiunii 0.66.28](VERSIUNE-0.66.28.md).

## Reluarea transferurilor

După reconectare, Messenger verifică ce fragmente a păstrat destinatarul. Dacă telefonul a primit toate datele înainte de închidere, poate termina salvarea la pornire chiar și când expeditorul este offline. Vezi [verificările și limitele versiunii 0.66.27](VERSIUNE-0.66.27.md).

## Recuperarea textelor după repornire

Pentru textele noi procesate în fundal de serviciul Android, Messenger păstrează o copie criptată până la confirmarea salvării. Dacă aplicația se închide în timpul importului, reia la pornire mesajele neconfirmate. Vezi [scenariile de recuperare și limitele versiunii 0.66.26](VERSIUNE-0.66.26.md).

## Notificări și livrare în fundal

Messenger ține cont de alertele setate pentru fiecare grup și când aplicația este în fundal. Dacă activezi blocarea aplicației, notificările de chat ascund numele și conținutul mesajului. Vezi [verificările și limitele versiunii 0.66.25](VERSIUNE-0.66.25.md).

## Bluetooth și reconectare Meshtastic

Dacă oprești Bluetooth, Messenger păstrează stația aleasă. La reactivare, încercările de conectare respectă profilul de consum. Vezi [scenariile de test și limitele versiunii 0.66.24](VERSIUNE-0.66.24.md).

## Mesaje în așteptare și atașamente

Dacă Messenger nu poate citi un fișier la retrimitere, vei vedea „Atașament indisponibil”. Mesajul rămâne în listă și poți reîncerca după ce fișierul devine disponibil. Vezi [detaliile versiunii 0.66.23](VERSIUNE-0.66.23.md).

## Videoclipuri în conversații

Dacă derulezi rapid de mai multe ori, playerul folosește ultima poziție aleasă. O pauză manuală se păstrează. Vezi [detaliile versiunii 0.66.22](VERSIUNE-0.66.22.md).

După o eroare de derulare, poți reîncerca de la poziția aleasă sau apăsa **Redă de la început**. Vezi [capturile și detaliile versiunii 0.66.20](VERSIUNE-0.66.20.md).

Dacă playerul nu mai răspunde, apasă **Reîncearcă** pentru a redeschide clipul de la ultima poziție aleasă. Vezi [capturile și detaliile versiunii 0.66.19](VERSIUNE-0.66.19.md).

Pe pauză, vezi poziția curentă și durata clipului deasupra barei. Poți derula la momentul dorit și atinge imaginea pentru a continua de acolo. Vezi [detaliile versiunii 0.66.18](VERSIUNE-0.66.18.md).

Dacă derulezi și schimbi imediat aplicația, redarea continuă din poziția aleasă când revii la player. Pauza manuală se păstrează. Vezi [detaliile versiunii 0.66.17](VERSIUNE-0.66.17.md).

Ține apăsat cursorul pentru a vedea poziția aleasă și durata clipului. Când ridici degetul, redarea continuă din poziția aleasă. Dacă ai pus pauză manual, atinge imaginea pentru a continua. Vezi [detaliile versiunii 0.66.16](VERSIUNE-0.66.16.md).

Messenger generează miniaturile pe telefon și afișează durata atunci când este disponibilă. Vezi [captura și detaliile din 0.66.14](VERSIUNE-0.66.14.md).

Apasă pe miniatura unui videoclip sau pe numele unui document video ca să îl vezi pe tot ecranul. Săgeata din dreapta documentului salvează o copie. Atinge imaginea pentru pauză sau reluare. Poți derula folosind bara de jos. Apasă **×** sau **Înapoi** pentru a reveni la conversație.

Vezi [capturile și formatele recunoscute în 0.66.13](VERSIUNE-0.66.13.md).

## Setări LoRa și Meshtastic

În **Setări → LoRa → Configurează stația** poți apăsa **Reîmprospătează** dacă apare o stație nouă. Verifică numele și tipul de conexiune, apoi apasă pe rândul stației dorite. Vezi [ghidul și capturile 0.66.10](VERSIUNE-0.66.10.md).

În **Setări → LoRa** apasă pe rândul dorit pentru hartă, conexiune, alerte sau istoric. Cu stația conectată, ai și acces la chat, canale și noduri. Vezi [capturile și ghidul 0.66.9](VERSIUNE-0.66.9.md).

## Schimbarea conexiunii în timpul conversației

Messenger preferă legătura directă. Dacă ai configurat relee pentru contact, aplicația le reconectează când Android trece de pe Wi-Fi pe date mobile sau invers. Când revine stația Meshtastic, aplicația poate reîncerca un text către un contact confirmat și văzut recent prin LoRa. Vezi [cum se alege ruta și ce se întâmplă cu mesajele în curs](VERSIUNE-0.66.1.md).

## Internet prin Wi-Fi și date mobile

SimpleX poate păstra temporar textul criptat când destinatarul este offline. Dacă rutele SimpleX nu pot prelua mesajul, Messenger încearcă MQTT printr-un releu comun cu destinatarul online. Poți folosi și o singură opțiune. Modul exclusiv radio oprește rutele prin internet.

## Fișiere în conversații și grupuri

Apasă **+ → Alege un fișier** pentru a trimite un document de până la 20 MiB. Cu Messenger 0.65.9 pe ambele telefoane, aplicația poate relua transferul de la fragmentele păstrate de fiecare destinatar. Documentele necesită o rută Messenger prin Wi-Fi sau Bluetooth. Vezi [ghidul pentru fișiere și limitele LoRa](VERSIUNE-0.65.9.md).

## Reconectare Meshtastic și consum de energie

În **Setări → LoRa → Conexiunea cu stația** poți vedea întreruperile și reconectările reușite. Când stația lipsește, poți suspenda căutările automate timp de 30 de minute sau le poți relua imediat. Vezi [profilurile de consum și proba de reconectare](VERSIUNE-0.65.8.md).

## Mesaje în așteptare

Când un mesaj rămâne nelivrat, deschide **Mesaje în așteptare** din lista de conversații. Poți pune pe pauză retrimiterea, o poți relua sau poți încerca manual. În grupuri, Messenger reia automat livrarea către membrul care a revenit în rețea și încă nu a confirmat. Vezi [cum funcționează coada și ce limite are prin LoRa](VERSIUNE-0.65.7.md).

## Notificări locale Meshtastic

În **Setări → LoRa → Alerte Meshtastic**, activează notificările pentru mesaje directe, fotografii și, opțional, difuzări pe canale. Poți stabili ore de liniște. Când stația selectată este conectată, găsești conversațiile radio necitite în **Chat Meshtastic** pe pagina principală. [Ghidul versiunii 0.65.6](VERSIUNE-0.65.6.md) explică funcționarea în fundal, permisiunile și limitele.

## Fotografii prin Meshtastic

În **Setări → LoRa → Chat Meshtastic**, alege un nod și apasă **Fotografie prin Meshtastic**. Imaginea radio poate avea până la 80 × 60 de pixeli în format 4∶3. Ambele telefoane au nevoie de Messenger compatibil. Originalul poate fi cerut separat, cu acordul expeditorului, printr-o conversație Messenger cu un contact verificat. Vezi [timpii, confidențialitatea și limitele](VERSIUNE-0.65.5.md).

## Hartă și telemetrie

Deschide **Setări → LoRa → Hartă și telemetrie**. Harta de bază este inclusă în aplicație. Selectează manual o stație pentru pozițiile nodurilor. Butonul **GPS-ul meu** citește o singură poziție, folosită local pentru direcție și distanță. [Ghidul versiunii 0.65.4](VERSIUNE-0.65.4.md) explică importul GeoJSON, semnalul, datele de la senzori și limitele de precizie. Harta folosește date [Natural Earth și © GeoNames, CC BY 4.0 pentru datele GeoNames](assets/maps/README.md).

## Reconectarea Meshtastic

În **Setări → LoRa → Conexiunea cu stația**, apasă **Reîncearcă acum** în timpul pauzei. Aplicația mărește treptat pauza până la cinci minute când legătura rămâne instabilă. Panoul folosește date locale și nu pornește scanări. [Ghidul versiunii 0.65.3](VERSIUNE-0.65.3.md) explică verificările pentru Bluetooth, USB și Wi-Fi.

## Poziții în Chat Meshtastic

În **Setări → LoRa → Chat Meshtastic** alege canalul și destinatarul. Când editorul este gol, atinge pictograma de locație și verifică cine va primi punctul înainte de a apăsa **Trimite**. Butonul folosește portul standard POSITION_APP. Deschide **În apropiere** pe un punct primit pentru a calcula local direcția și distanța. [Ghidul versiunii 0.65.2](VERSIUNE-0.65.2.md) explică diferențele dintre pachetele GPS temporare și textele păstrate în arhiva locală.

## Locație în conversațiile Messenger

Într-o conversație individuală, alege **+ → Locație → Locație live** și confirmă destinatarul și durata. Poți alege 15 minute, 30 de minute, o oră, 24 de ore sau până la oprirea manuală. O singură partajare poate fi activă la un moment dat. O poți opri din chat, din harta live din Contacte sau din notificarea Android.

Partajarea pornește cu aplicația vizibilă și cu permisiunea pentru poziție precisă. Serviciul Android de tip location continuă după închiderea chatului și cu ecranul stins. Nu cere permisiunea permanentă ACCESS_BACKGROUND_LOCATION. O poziție nouă se trimite numai destinatarului ales. Dacă rețeaua lipsește, Messenger încearcă din nou cu o poziție recentă. Destinatarul poate păstra pozițiile primite. În lipsa actualizărilor, punctul live expiră după circa 30 de secunde. Economisirea bateriei, lipsa semnalului GPS și restricțiile Android pot întârzia actualizările. Oprirea forțată sau repornirea telefonului încheie sesiunea.

În **Contacte → Radar**, direcția și distanța se actualizează automat cât timp radarul GPS este vizibil. Deschiderea radarului nu trimite poziția ta. În **Contacte → Locație live** apropie sau depărtează harta cu două degete ori cu butoanele + și −.

Pentru **un singur punct** într-un chat individual sau de grup, folosește **+ → Locație** și alege poziția curentă sau un punct pe harta offline. Verifică poziția înainte de trimitere. Anularea nu trimite nimic.

Coordonatele rămân în istoric ca mesaj text `geo:latitudine,longitudine`, inclusiv pe versiunile care nu afișează butonul pentru hartă. Se aplică aceleași reguli de livrare și notificare ca la mesajele text. Destinatarii văd poziția trimisă, fără actualizări în timp real. Acest format nu implică interoperabilitate automată cu aplicația oficială Meshtastic.

Pe Android, **Deschide harta** transmite punctul către aplicația aleasă pentru linkuri geo. Pentru hărți libere, fără internet, poți folosi Organic Maps cu regiunea descărcată. Pe iOS, opțiunea deschide OpenStreetMap în browser. Coordonatele se transmit aplicației externe sau site-ului doar când alegi această acțiune. **Copiază** plasează coordonatele în clipboardul sistemului.

</details>

## Utilizare pe Android

Aplicația folosește româna când telefonul este în română. Pentru celelalte limbi pornește în engleză. Poți alege manual **Settings → Personal → Appearance → Română**. Notificările Android folosesc limba sistemului.

Identificatorul este `org.meshchat.messenger`. Poți păstra Ripplo instalat. Cele două aplicații au date separate. Pentru a muta istoricul, creează în Ripplo o copie criptată, păstrează codul de recuperare și restaurează copia în Messenger. Restaurarea înlocuiește datele existente în Messenger. Păstrează originalul până când verifici rezultatul.

Varianta Android `full` folosește Bluetooth, Wi-Fi și LoRa fără Google Play Services. Nu include transportul proprietar Nearby Connections sau actualizările Play. Fluxurile de actualizare și verificare a integrității folosesc GitHub. Invitațiile noi folosesc schema messenger-mesh://add/. Linkul separat de instalare deschide pagina de versiuni Messenger pe GitHub. Pentru schimbul direct de contacte poți utiliza codul QR.

## Compilare din surse

Proiectul folosește Flutter 3.50.1, JDK 21, Android SDK 36 și NDK compatibil cu Flutter. Aceste instrumente sunt necesare pentru compilarea obișnuită. Aplicația instalată nu cere cont Google. Numele intern al pachetului Dart, formatul copiilor de siguranță și identificatorii de protocol rămân compatibili cu Ripplo.

```sh
flutter pub get
bash tool/simplex/android.sh
TZ=Europe/Warsaw flutter test
flutter build apk --release --flavor full --target-platform android-arm64
```

Pentru o distribuție proprie configurează semnarea prin variabilele din `android/app/build.gradle`. Folosește aceeași cheie privată pentru actualizările viitoare. Nu include cheia în arhiva surselor. Pentru un fork modifică depozitul de actualizări în `lib/services/app_updater.dart`, `UpdateEngine.kt` și `ReleaseSource.java`. Formatul metadatelor este descris în [ghidul versiunii 0.64.4](VERSIUNE-0.64.4.md).

## APK de test

Versiunea 0.66.106 este pentru Android ARM64. Am verificat APK-ul semnat față de 0.66.105 cu `tool/verify_signed_update.py`. [Notele versiunii](VERSIUNE-0.66.106.md) includ rezultatele și limitele testării. [Workflow-ul Android](.github/workflows/android-arm64.yml) compilează fără cheia de semnare și rulează testele JVM pe ramurile de compilare. Semnarea și publicarea se fac separat.

Pentru 0.66.98 am recompilat Dart și modulul Android Java/Kotlin, am restrâns accesul camerei și am folosit bibliotecile pachetului anterior verificat. [Inventar de componente](docs/Messenger-0.66.98.cdx.json) · [Verificări și limite](AUDIT-0.66.98.md). Scriptul `bash tool/verify_android.sh` automatizează separat compilarea completă din surse într-un mediu fără date de semnare.

Pentru 0.66.97 am recompilat codul Flutter pentru ARM64. Pachetul păstrează modulul Android Java/Kotlin și resursele versiunii 0.66.96 și bibliotecile de bază din [APK-ul full original](https://github.com/Nahida4479/Ripplo/releases/download/v0.64.0/Ripplo-v0.64.0.apk). SHA-256 al fișierului de bază este `d54cfbe6e3478b70d287699abc9588c1a5ebe4051c75c3d33a0702d108f3d52f`.

Pentru versiunile 0.64.1–0.64.4 am înregistrat ChatLocationPlugin în MainActivity, am compilat modulul Java cu Eclipse ECJ și Dalvik DX folosind clasele Android din Robolectric și am inclus rezultatul în classes6.dex. Am folosit Flutter pentru compilarea kernelului și gen_snapshot pentru bibliotecile libapp.so. Cu Apktool 2.12.1 am adaptat manifestul, resursele și textele native conform modificărilor din surse, am eliminat referința opțională a selectorului foto la GMS și clasele Flutter neutilizate pentru livrarea prin Play. Am eliminat profilurile dexopt ale versiunii originale, în 0.64.4 am comprimat bibliotecile native pentru extragere la instalare și am semnat cu o cheie locală de test. Compilarea obișnuită din surse generează un fișier diferit. APK-ul de test nu este semnat de autorul Ripplo și nu a fost verificat pe un telefon fizic.

În 0.64.4 am compilat și `ReleaseSource.java` în `classes7.dex` și am adaptat apelurile native din `UpdateEngine` pentru verificarea adreselor de descărcare.

Începând cu 0.64.5 recompilăm codul Kotlin și Java al aplicației din surse. [Detalii despre compilare și limitele pachetului de test](VERSIUNE-0.64.5.md).


## Apeluri de grup cu schimbarea automată a conexiunii (în testare)

Modul ales la inițiere stabilește cum pleacă invitația. După acceptare, fiecare pereche compatibilă poate utiliza Wi-Fi local, Wi-Fi Direct, Bluetooth sau internet. Comutarea cere activarea opțiunii de trecere automată la ambele capete, asociere SimpleX, TURN configurat și acces la conexiuni din apropiere. Setarea globală de confidențialitate care impune TURN prin TLS sau dezactivarea comutării împiedică migrarea. Participanții cu versiuni vechi rămân pe ruta inițială.

O conexiune WebRTC de rezervă poate consuma date și baterie chiar în timpul apelului local. Furnizorul TURN îți poate vedea adresa IP. Messenger verifică ruta locală în ambele sensuri și suprapune scurt transmisiile la revenire. Pachetele duplicate se redau o singură dată. Pe Bluetooth, imaginile sunt mai mici și mai rare pentru a lăsa loc sunetului. Dacă ambele rute devin indisponibile, sunetul și imaginea pot avea pauze. Pentru perechile cu migrare negociată, fereastra obișnuită de recuperare este de aproximativ 65 de secunde.

</details>
