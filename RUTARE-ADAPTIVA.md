# Rutare adaptivă în Messenger

Modificări locale, fără publicare. Validarea pe Android și pe rețele publice rămâne deschisă.

## Preferințe

La prima instalare este selectat Balanced. Fiecare profil are câte un comutator pentru SimpleX, Nostr și Briar. Toate nouă pornesc activate. În monitor, alegerea unui profil permite editarea preferințelor lui înainte de aplicare. Butonul de resetare modifică doar cele trei comutatoare din profilul afișat.

Preferințele sunt stocate în baza de date criptată a telefonului, în spațiul identității locale. La prima migrare, opțiunile globale explicite sunt preluate de toate profilurile. Unele versiuni vechi ștergeau cheia SimpleX la dezactivare. Absența ei nu permite diferențierea de o instalare fără asociere. În acel caz comutatorul poate indica ON, iar motorul SMP rămâne oprit până la înscriere. Aplicația nu acceptă în numele utilizatorului condițiile unui operator.

## Rute eligibile

| Transport | Performance și Balanced | Maximum Privacy |
| --- | --- | --- |
| SimpleX | SMP după înscriere și asociere | SMP cu proxy Tor verificat și fallback direct interzis |
| Nostr | Relee WSS autorizate, după verificarea contactului | Aceleași relee prin Tor, cu rezoluția numelui delegată proxy-ului |
| Briar | Bramble prin Onion când Tor este disponibil sau în rețeaua locală compatibilă | Bramble prin Onion, între parteneri compatibili |

Un profil activat nu garantează acces la un destinatar. Asocierea automată are nevoie de o cale autentificată inițială. Adresele Onion temporare pot necesita o nouă asociere dacă se schimbă simultan la ambele capete. Releele Nostr curente sunt servicii WSS prin nod de ieșire în Maximum Privacy. Ele pot observa metadate. Izolarea Tor după autentificare și destinație nu dovedește izolarea fiecărei conversații la același releu.

## Decizie și confirmare

Pentru text, lista candidaților se formează separat pentru fiecare destinatar. Motorul folosește timpii până la confirmarea autentică, variațiile, eșecurile, starea rutelor și penalizări temporare. Explorează rutele fără istoric pe mesaje succesive. La schimbarea rețelei elimină observațiile vechi. Când nu există măsurători, timpul rămâne necunoscut. Prima alegere poate fi suboptimă.

Pentru text individual, o confirmare întârziată poate declanșa o singură încercare suplimentară, folosind aceeași coadă și același ID. Pragurile minime sunt 4,5 s, 15 s și 45 s, cu variație aleatorie. În fundal, Balanced și Maximum Privacy cer un istoric recent pentru această încercare. Reîncercările obișnuite la erori rămân separate. Un transport care a primit deja date nu le poate retrage.

Confirmarea de la releu păstrează mesajul în coadă. Confirmarea autentificată a salvării pe dispozitiv permite finalizarea. Citirea depinde de opțiunile contactului și ale profilului. Eticheta Tor a mesajelor directe folosește politica de la încercarea de trimitere. Dacă o retrimitere pe același transport a traversat politici diferite, eticheta Tor este omisă.

## Grupuri și fișiere

În Performance și Balanced, inițializarea Tor pentru Bramble se face separat de SimpleX și Nostr. Când Tor este disponibil, asocierea Onion omite adresa LAN. O schimbare a rețelei invalidează asocierea LAN și cere reverificarea circuitului înainte de reutilizarea conexiunii Onion. În Maximum Privacy sunt acceptate numai legături Tor verificate.

Pentru grupuri, fiecare membru primește un pachet separat. Invitațiile, confirmările salvării listei de membri și comenzile de moderare folosesc canalele autorizate. O confirmare târzie poate debloca trimiterea după expirarea așteptării inițiale. Acordul pentru grupuri Nostr și acordul pentru fișiere Nostr sunt independente. Un fișier de grup prin Nostr le necesită pe amândouă.

Transferul între instanțe Messenger compatibile păstrează aceleași date criptate și același identificator la schimbarea transportului. Fereastra cuprinde cel mult patru bucăți de 6144 de octeți. Pentru SMP, bucățile prea mari sunt fragmentate suplimentar în pachete autentificate. La reluare se pornește de la ultima fereastră confirmată. Confirmarea finală cere existența mesajului și a fișierului salvat. Ruta afișată pentru fișier este cea a confirmării finale. XFTP păstrează fluxul separat pentru documentele compatibile.

## Limite

- Livrarea media și în grupuri păstrează verificările, formatele și acordurile specifice adaptoarelor. XFTP și apelurile rămân restricționate în Maximum Privacy. Briar nu oferă o cutie poștală offline universală. Mesajele de grup și fișierele Messenger prin Bramble folosesc formatul Messenger, care necesită un partener compatibil. Testele de codec Briar nu validează întregul flux cu aplicația oficială.
- Performance și Balanced păstrează și rutele locale autorizate. Oprirea tuturor celor trei protocoale păstrează mesajele în coadă. În Maximum Privacy nu există rezervă prin Bluetooth sau Wi-Fi Direct pentru mesaje.
- Nu sunt măsurate direct energia consumată, congestia, debitul fiecărui transport, pierderile de pachete sau generația celulară. Nu există un test comparativ permanent pe toate punțile Tor. Se păstrează selecția autorizată și reluarea prin ultima punte funcțională pe tip de rețea.
- Rămân de validat pe dispozitive independente livrarea în Doze, repornirea telefonului, restricțiile Android ale producătorului, tranzițiile între rețele mobile, traficul IP și DNS, consumul bateriei, circuitele Tor și compatibilitatea cu aplicația oficială Briar.

## Verificarea conexiunilor publice și a compatibilității Briar

- `tool/private_routes/check_public_nostr.py` deschide abonamente temporare de citire. Ambele relee au răspuns EOSE în ultima probă. Damus a răspuns inițial cu HTTP 503. Provocarea AUTH de pe nos.lol a fost urmată de EOSE fără autentificare.
- `tool/private_routes/NostrPublicRead.kt` folosește adaptorul Messenger și identități temporare. Verifică separat cele două relee și configurația combinată. Toate cele trei încercări au eșuat la conectarea SDK-ului pe gazda de test. Sonda WebSocket are acces la proxy-ul HTTP al mediului. Rezultatul ei nu demonstrează conectivitatea SDK-ului. Nu s-au publicat evenimente Nostr.
- După un eșec de conectare, adaptorul Nostr preferă timp de 30 s celelalte relee pentru trimitere. Dacă toate cele preferate eșuează, reîncearcă imediat și releele amânate. Citirea continuă pe toate releele autorizate. O conexiune reușită anulează pauza.
- Tor public a ajuns la 5% direct, 2% cu obfs4 și 10% cu Snowflake. Niciuna dintre probe nu a produs un circuit utilizabil. WebTunnel nu a avut o punte configurată pentru probă.
- Verificările locale au acoperit două relee Nostr cu primul oprit, deduplicare, paginare, NIP-42, NIP-59 și SOCKS5. În Bramble, un anunț de versiune trunchiat sau cu revizie negativă este ignorat fără confirmare. O eroare la salvarea reviziei rămâne vizibilă și împiedică confirmarea.
- Suita JVM BrambleExchangeTest și probele cu clase din sursele Briar au trecut. Rămân de verificat pe Android asocierea și sincronizarea cu aplicația oficială printr-un circuit Tor public.

### Probe suplimentare de interoperabilitate

Cu proxy-ul HTTP al mediului de test, Tor a ajuns la 14% și s-a oprit în timpul negocierii cu releul. Proba SDK Nostr a indicat expirarea conexiunii la Damus, refuz la nos.lol și rețea inaccesibilă în proba combinată. Diagnosticul păstrează categorii fixe de eroare, fără textul brut al SDK-ului. Rezultatele caracterizează această rețea de test.

Scriptul `tool/private_routes/check_briar_sync.sh` compilează și clasele oficiale GroupMessageValidator și GroupInvitationValidator. Verifică mesajele Messenger pentru aderare, postare, răspuns, invitație și ieșire, inclusiv relațiile dintre mesaje și respingerea unei ore modificate după semnare. Adaptoarele de test furnizează grupuri în memorie, decodare BDF și verificarea semnăturilor cu JDK. Aceste probe nu rulează baza de date, sincronizarea în fundal sau interfața aplicației oficiale Android.

### Trecerea de la Bramble local la Onion și recuperarea Nostr

Pentru o asociere automată LAN, disponibilitatea Tor opțional declanșează negocierea adresei Onion inclusiv când există deja ambele rute locale configurate. Messenger înlocuiește conexiunea LAN după deschiderea identificatorului nativ Onion și verificarea ambelor chei ale contactului. Deschiderea identificatorului nu garantează accesibilitatea telefonului la distanță. Comportamentul privește două instanțe Messenger.

Dacă toate încercările Nostr eșuează, releele care au răspuns HTTP 503 la negocierea WebSocket primesc încă o încercare după 2,5–3,5 secunde, în limita bugetului operației. Proba locală NostrProxyLoop reproduce refuzul inițial și verifică recuperarea prin SOCKS5. În proba publică de citire, ambele relee au răspuns EOSE prin clientul Python. SDK-ul nativ a raportat expirări și rețea inaccesibilă. Nu s-au publicat evenimente Nostr în această probă.

În 100 de secunde, Tor direct a ajuns la 5%, obfs4 la 2% și Snowflake la 10%. Niciuna dintre probe nu validează un circuit public complet.

### Verificare independentă a identificatorilor Briar

Asocierea unui contact și invitațiile folosesc acum aceleași funcții Messenger pentru identificatorii autorilor și canalelor. Scriptul de interoperabilitate compilează din sursele oficiale AuthorFactoryImpl, GroupFactoryImpl, ContactGroupFactoryImpl și PrivateGroupFactoryImpl și extrage metoda hash din CryptoComponentImpl. Compară identificatorii autorilor, ai grupului privat și ai canalelor de mesagerie și invitații în ambele ordini ale participanților. Aceste verificări JVM folosesc date sintetice și nu confirmă conectivitatea între două telefoane.

La repetarea probei publice, nos.lol a încheiat interogarea WebSocket cu EOSE, iar Damus a răspuns HTTP 503 la ambele încercări. SDK-ul nativ a raportat expirări la ambele relee. Proba Tor direct a rămas la 5% după 95 de secunde.

### Diagnosticarea conexiunilor publice și recuperarea

Pentru Tor direct, termenul inițial de 180 de secunde se poate prelungi de două ori cu câte 60 de secunde dacă progresul raportat la termen este între 15 și 99% și crește la următoarea verificare. Eșecul comenzii de control și lipsa progresului nu acordă prelungiri. Un procent de progres nu autorizează trimiterea.

La reconectarea Briar, un refuz SOCKS 5 înainte de schimbul Bramble poate fi temporar. Se reîncearcă în termenul existent de 120 de secunde și se verifică în continuare validitatea rutei în timpul așteptărilor lungi. Erorile de autorizare rămân definitive pentru încercarea curentă.

La citirea căsuței Nostr, ecranul contactului poate afișa categoria erorii de conectare. Interfața filtrează lista de categorii și nu afișează mesajele brute ale SDK-ului. În testul separat cu proxy-ul HTTP al mediului, ambele cereri CONNECT au primit 200, dar certificatele prezentate au fost emise de infrastructura mediului. SDK-ul a respins ambele conexiuni la negocierea TLS. S-a folosit doar o probă de citire, fără trimitere de evenimente. Aplicația nu conține adaptorul de test și nu acceptă certificate suplimentare.

Verificările locale cu modificările curente au inclus 50 de teste Flutter, 8 teste JVM pentru Bramble și SOCKS, 10 probe Nostr locale și 15 verificări cu surse oficiale Briar. La proba publică de 110 secunde, Tor direct, obfs4 și Snowflake au rămas la 5%, 2% și respectiv 10%. Acest test al procesului Tor nu exercită termenul de 180 de secunde din aplicație. Lipsesc confirmarea unui circuit public, citirea publică prin SDK și testul complet cu aplicația oficială Briar pe Android.

### Reluarea sesiunilor și citirea Nostr

Pentru o sesiune Bramble deja asociată, receptorul mai acceptă o conexiune după un identificator de flux incomplet sau necunoscut. După patru asemenea refuzuri, încercarea curentă se încheie. Erorile de după identificarea fluxului rămân terminale pentru acea sesiune. Testul local de reconectare introduce două conexiuni invalide înainte de schimbul de mesaje cu atașament și confirmare. Testul folosește un controler Tor local de test.

Citirea Nostr utilizează metoda SDK a releului individual. O limită externă de 5 secunde expiră înaintea celei interne de 10 secunde, pentru a evita tratarea unui rezultat parțial drept o pagină completă. La expirare, poziția de citire a releului rămâne neschimbată. Pentru reproducere, se compilează NostrMailbox.kt împreună cu NostrTransport.kt și se rulează `python3 tool/private_routes/check_nostr_mailbox.py "<classpath JVM>"` cu biblioteca websockets. Proba folosește numai localhost și acoperă CLOSED, lipsa răspunsului, EOSE și două relee cu rezultate diferite.

În proba publică de 185 de secunde, Tor direct a rămas la 5%, obfs4 la 2% și Snowflake la 10%. Proba Python a primit EOSE de la nos.lol și două răspunsuri HTTP 503 de la Damus. Probele locale nu validează interoperabilitatea cu aplicația oficială pe Android.

### Confirmări Briar și recuperare Nostr în sesiuni lungi

Messenger transferă către Flutter cel mult 128 de confirmări Bramble la o verificare. Flutter întoarce poziția procesată după ce a finalizat salvările locale. Dacă procesarea este întreruptă, confirmările rămân disponibile în sesiune. Poziția se resetează la deschiderea altei sesiuni. O fotografie primește confirmarea mesajului numai după confirmarea ambelor înregistrări, în orice ordine. Probele JVM acoperă 130 de confirmări și ambele ordini pentru atașamente.

În timpul recuperării istoricului, după patru citiri reușite din pagini vechi, următoarea cerere Nostr verifică pagina recentă fără a pierde poziția anterioară. Se folosește bugetul existent de verificări pentru fiecare releu. Testul SDK cu 180 de mesaje a inclus reactivarea unor mesaje amânate de pe prima pagină și reluarea recuperării.

### Negociere Briar și schimbarea portului Tor

Testele compilează acum și PrivateMessageFactoryImpl din Briar. Messenger a citit mesaje generate de această clasă în format vechi și modern, cu temporizator absent și cu fotografie fără text cu temporizator. Pentru un mesaj primit înainte de anunțul de versiune, Messenger menține sesiunea deschisă și nu confirmă înregistrarea. Proba verifică retrimiterea aceluiași mesaj de către partener după negociere.

Pentru Nostr prin Tor, Messenger reverifică portul SOCKS după conexiunea WebSocket, înaintea citirii sau trimiterii. Proba locală reproduce schimbarea portului, verifică absența evenimentului pe releu și confirmă reluarea cu portul corect. Proba publică Python a primit EOSE de la ambele relee, iar SDK-ul direct a întâmpinat expirări și refuzuri. În 110 secunde Tor direct a atins 5%, obfs4 2% și Snowflake 10%. Nu s-a validat livrarea publică sau sesiunea cu aplicația oficială Android.

### Reconectare după schimbarea portului SOCKS

Messenger urmărește separat portul verificat al serviciului Tor și portul configurat în clientul SMP. Când portul verificat se schimbă, Messenger invalidează adresele Onion temporare și reia negocierea pentru contactele autorizate. Android verifică portul înainte de reutilizarea unei adrese pregătite și înainte și după conectarea prin SOCKS. Dacă se schimbă numai rețeaua și portul rămâne valid, adresa se păstrează. Comparația porturilor singură nu detectează o repornire pe același port.

Testele Flutter cu două instanțe și transporturi simulate verifică schimbarea adresei unui singur participant și livrarea după renegociere. Testele JVM verifică și respingerea unei adrese pregătite pentru vechiul port. Proba publică de citire a primit EOSE de la nos.lol și HTTP 503 de două ori de la relay.damus.io. SDK-ul direct nu a stabilit conexiunea, iar Tor direct s-a oprit la 5% în 95 de secunde. Rămân de verificat livrarea publică și schimbul cu aplicația oficială Briar pe Android.

### Reutilizarea aceluiași port după reconectarea serviciului Android

Android asociază fiecărei legături cu serviciul Tor o generație locală. Înainte de a reutiliza adresele Onion, Messenger verifică și această generație pentru portul confirmat. O legătură nouă pe același port invalidează adresele temporare și impune reconectarea SMP prin Tor. Dacă legătura nu mai corespunde portului verificat, verificarea eșuează. Generația identifică legătura Android pe durata instanței pluginului și nu este un identificator al circuitului Tor.

Testele cu două instanțe Flutter simulează păstrarea legăturii în Performance, schimbarea portului în Balanced și înlocuirea legăturii pe același port în Maximum Privacy. Testul JVM verifică respingerea unei adrese vechi chiar dacă portul coincide. Au trecut 103 teste Flutter, 27 de teste JVM și 17 verificări cu sursele Briar/Bramble.

La repetarea probei publice de citire, ambele relee au răspuns EOSE în Python, relay.damus.io după un HTTP 503. SDK-ul direct a eșuat la toate cele trei probe, iar Tor direct a rămas la 5% în 95 de secunde. Nu s-au trimis mesaje publice. Nu s-au validat livrarea publică și conectarea aplicației oficiale pe telefon.

### Continuitatea sesiunilor Nostr și Briar

SDK-ul Nostr verifică împreună portul și generația serviciului Tor înainte și după negocierea WebSocket. O negociere eșuată pe o legătură înlocuită nu pune releul în pauză și nu declanșează reîncercarea destinată erorilor HTTP 503. Probele locale verifică atât schimbarea portului, cât și schimbarea serviciului pe același port. Verificarea nu retrage date deja transmise.

În Android, asocierea și reluarea Briar folosesc o referință la serviciul Tor care a pornit operația. La schimbarea serviciului, ascultarea în așteptare se oprește. Curățarea unei sesiuni vechi nu trimite comenzi de ștergere serviciului nou, chiar dacă acesta a republicat aceeași adresă Onion a contactului.

Pentru a compara citirile publice, se pot rula separat `python3 tool/private_routes/check_public_nostr.py` și `python3 tool/private_routes/check_public_nostr.py --direct`. Prima probă afișează dacă folosește proxy-ul sistemului. A doua testează accesul direct, cu validarea TLS activă. Niciuna nu publică evenimente. În mediul de test, prin proxy nos.lol a încheiat răspunsul cu EOSE și relay.damus.io a dat HTTP 503 la două încercări. Fără proxy nu a funcționat niciunul dintre relee, atât în Python, cât și în SDK. Nu există confirmare de livrare publică.

În laboratorul izolat `tool/private_routes/tor_lab.py`, doi clienți Tor au atins 100%. Probele au verificat schimbul OnionLink, reconectarea, revocarea, asocierea Bramble, mesaje și confirmări în ambele sensuri, reluarea sesiunii cu 96 de secunde de inactivitate, atașamentul temporizat, invitația cu notă, intrarea în grup, postarea, răspunsul și ieșirea. Partenerii au fost două instanțe de test Messenger. Separat, au trecut 23 de teste JVM Bramble, 5 teste JVM Tor, 18 probe locale SDK Nostr și 17 verificări cu sursele oficiale Briar/Bramble. Laboratorul nu validează accesul la Tor public sau aplicația oficială Android.

### Recuperarea în fundal și albumele întârziate

Când ultima verificare Tor expiră în timpul unei verificări noi, o sesiune Briar opțională poate rămâne deschisă fără trafic până la rezultat. O schimbare explicită de rețea are prioritate. Un eșec confirmat închide sesiunea. Pentru un album sosit după o fotografie separată, Messenger poate reutiliza în aceeași sesiune până la zece părți recente fără temporizator, în limita existentă de 64 de părți. Recuperarea nu este garantată după evacuare sau repornire.

Pentru negocierea WebSocket Nostr, clientul reîncearcă o singură dată la HTTP 502, 503 și 504 dacă nicio rută încercată nu a reușit. Un port sau o durată numerică nu sunt tratate drept coduri HTTP. Dacă SDK-ul transmite un indiciu Retry-After, clientul omite reîncercarea imediată. Erorile după transmitere nu declanșează această reîncercare.

Au trecut 121 de teste Flutter selectate, 24 JVM Bramble, 5 JVM Tor, 20 de probe locale SDK Nostr și 18 verificări cu surse oficiale Briar/Bramble. Analiza Dart și compilarea AOT ARM64 au reușit. Nu s-a construit APK-ul. Tor direct a atins 5% în 110 secunde. Cu Lyrebird și lista de punți din laborator, obfs4 a atins 2% și Snowflake 10% în 185 de secunde. WebTunnel nu a avut o punte configurată pentru probă. SDK-ul direct nu a putut citi releele publice. Proba Python prin proxy a primit EOSE pe nos.lol și două răspunsuri HTTP 503 pe relay.damus.io. Nu s-au publicat evenimente. Nu a fost disponibil un telefon pentru testarea clientului oficial Briar Android.

### Confirmări la limita istoricului și programarea citirilor

După verificarea autorului, Messenger salvează împreună confirmările Briar ale mesajelor și fragmentelor de fișier înainte de a prelucra mesajul primit în aceeași rundă. Proba la limita de 256 de intrări verifică păstrarea confirmărilor și a termenului de expirare. Mesajul nou rămâne neconfirmat dacă nu poate fi salvat.

Când Briar așteaptă Tor și Nostr nu a ajuns la următoarea citire, Messenger evită să pornească o verificare fără rute eligibile. Astfel nu aplică o penalizare de reconectare pentru o încercare care nu a avut loc. Disponibilitatea rutei se verifică din nou după citire. SDK-ul Nostr raportează separat expirarea propriului termen și propagă anulările externe. Diagnosticul permite afișarea categoriilor HTTP 502, 503, 504 și backoff fără detalii brute ale releului.

Fișierul de punți folosit în laborator are amprenta SHA-256 cerută de tool/simplex/tor.sh. Tor public direct a rămas la 5% după 180 de secunde. Ambele relee au răspuns EOSE prin proxy-ul sistemului, dar SDK-ul direct a eșuat la citire pe ambele și pe configurația combinată. Probele publice nu au transmis mesaje. Nu există validare pe dispozitive Android cu clientul oficial.

### Citiri independente pentru Briar și Nostr

Pentru același contact, fiecare canal nativ își păstrează intervalul de citire și starea de eroare. Verificarea locală Briar poate continua cât timp Nostr așteaptă un releu. Citirile concurente intră în coada comună de procesare Messenger, iar confirmarea folosește ruta pe care a sosit pachetul. O singură citire poate fi în curs pe fiecare canal. La înlocuirea canalului, rezultatele vechi sunt ignorate. O citire locală întreruptă de schimbarea rețelei nu impune o penalizare de reconectare noii rețele.

Proba Flutter folosește două instanțe Messenger cu adaptoare native simulate. În Maximum Privacy, citirea Nostr de la destinatar este ținută în așteptare până la livrarea și confirmarea prin Briar. Același pachet este apoi oferit prin Nostr. Proba verifică o singură apariție în conversație și păstrarea etichetei Briar. Nu verifică disponibilitatea releelor publice sau a clientului oficial pe un telefon.

### Confirmarea la încărcarea Nostr pe mai multe relee

Fiecare releu primește un înveliș NIP-59 distinct. După primul răspuns pozitiv la EVENT, SDK-ul mai are la dispoziție timpul scurs până la acel răspuns pentru copiile rămase, limitat la 0,5–2 s direct și 1–3 s prin Tor, în limita termenului operației. Apoi încercările rămase sunt anulate. O copie întârziată poate lipsi de pe acel releu. Acceptarea nu înlocuiește confirmarea autentificată de la destinatar. Citirea continuă să verifice toate releele.

Proba locală check_nostr_mailbox.py folosește SDK-ul real cu servere WebSocket de test. Verifică acceptarea în prezența unui releu blocat, refuz urmat de acceptare, refuz total, întrerupere în timpul replicării și retrimitere pe aceeași rută. Toate evenimentele sintetice rămân pe interfața locală.

### Citire Nostr prin Tor și termenul de conectare Briar

Citirea Nostr așteaptă finalul paginii (EOSE) până la 12 s prin Tor și 5 s la conectarea directă. Întreaga operație prin Tor rămâne limitată la 40 s. Testul NostrProxyLoop întârzie răspunsul WebSocket cu 6 s după negociere și verifică primirea ambelor pachete fără reconectare. Serverul SOCKS este local.

La conectarea la un serviciu onion Briar, fiecare citire din răspunsul SOCKS ține cont de timpul rămas până la termenul inițial. OnionDeadlineTest verifică închiderea conexiunii în cazul unui răspuns fragmentat incomplet.

În ultima probă publică Tor direct a ajuns la 5%, obfs4 la 2%, Snowflake la 10%. Prin proxy-ul sistemului nos.lol a răspuns EOSE, iar relay.damus.io a răspuns HTTP 503 inclusiv la reîncercare. Citirile directe ale SDK-ului au eșuat. Probele locale nu validează conectarea aplicației Android la rețeaua publică sau interoperabilitatea cu o instalare Briar pe telefon.

### Schimbarea instanței Tor în timpul unei operații

La asocierea sau reluarea unui contact Briar, Messenger păstrează sesiunea Tor inițială pentru verificările ulterioare. Dacă serviciul este înlocuit, fluxul vechi se închide chiar când portul SOCKS este reutilizat. Aplicația poate prelua în continuare mesajele deja primite din coada veche. Verificarea periodică folosește temporizatorul existent. Testul liveStreamRetiresEvenWhenReplacementReusesSocksPort acoperă înlocuirea înainte și în timpul verificării.

Pentru citiri Nostr prin Tor, după răspunsul releului și înaintea prelucrării paginii, Messenger verifică din nou instanța și portul. Dacă acestea s-au schimbat, citirea eșuează fără a avansa cursorul. Proba NostrProxyLoop verifică recitirea ambelor pachete după schimbarea instanței.

În această rundă ambele relee au răspuns EOSE prin proxy-ul sistemului. Citirea directă a SDK-ului a expirat pe relay.damus.io și a fost refuzată pe nos.lol. Tor public direct a ajuns la 5%. Nu s-au trimis evenimente publice.

Într-o probă cu răspuns întârziat, cele două pachete au sosit, dar serverul SOCKS de test a numărat șapte conexiuni. Messenger controlează acum reîncercările explicit, cu reconectarea internă a SDK-ului oprită pe fiecare releu și proxy-ul Tor specificat inclusiv în opțiunile releului. După schimbare, proba a trecut de patru ori consecutiv cu o conexiune pentru citirea întârziată. La ultima încercare publică SDK-ul a depășit timpul de conectare pe ambele relee.

Au trecut 31 de teste JVM și 18 verificări cu sursele Briar. Laboratorul izolat cu doi clienți Tor a verificat inclusiv reluarea după 96 s de inactivitate, confirmări bidirecționale și operații de grup între instanțe Messenger.

### Recuperare după întreruperea citirii sau pierderea confirmării

Proba locală NostrMailbox trimite un eveniment sintetic NIP-59 către un releu de test, care returnează evenimentul și închide WebSocket înainte de EOSE. SDK-ul poate restitui o pagină parțială în această situație. Messenger verifică starea conexiunii înainte de a accepta pagina. O conexiune închisă lasă poziția în istoric neschimbată, inclusiv în cazul închiderii imediat după EOSE. Acest control conservator poate necesita o recitire. Testul verifică recuperarea evenimentului și omiterea lui la recitirea după confirmarea salvării.

În Bramble, retransmiterea directă a unui mesaj deja stocat pentru contact urmează aceeași regulă ca o ofertă BSP, inclusiv pentru alte grupuri decât cel de mesaje private. Negocierea versiunilor rămâne separată. Pentru o fotografie trimisă, interfața primește doar confirmarea mesajului complet după confirmarea ambelor componente. Probele verifică ambele ordini de sosire și retransmiterea după pierderea confirmărilor.

### Invitațiile temporare Briar 0.1

Dacă refuzul a fost pus în coadă înainte de expirare, la expirare se elimină numele și nota invitației. Pentru reconstruirea răspunsului LEAVE după restart, în istoria criptată rămân tipul înregistrării, identificatorii grupului și invitației și momentul inițial. La confirmarea refuzului sau anularea acestuia prin închiderea grupului, înregistrarea auxiliară se elimină. Identificatorul din lista de deduplicare urmează regulile existente. O invitație expirată nu poate genera o decizie nouă.

Testul Flutter cu un canal nativ simulat verifică două porniri și curățarea la confirmare. Separat, GroupInvitationValidator din sursele oficiale validează invitația cu temporizator de un minut și răspunsul refăcut de codul Kotlin. Aceste verificări nu includ un telefon cu aplicația oficială.

### Pornirea Tor fără SimpleX și verificarea releelor

Când SimpleX este oprit, lipsa unui port Tor verificat sau dispariția asocierii native intră în mecanismul de reîncercare al rutelor private. Testul Flutter cu un gateway simulat verifică lipsa conexiunilor directe în Maximum Privacy, limitarea reîncercărilor și revenirea după schimbarea rețelei.

Proba de citire se pornește cu `python3 tool/private_routes/check_sdk_public_read.py "<classpath JVM cu NostrPublicReadKt>"`. SDK-ul rulează pe interfața locală, iar Python folosește WSS prin proxy-ul de sistem. Adaptorul de test admite numai o interogare NIP-59 pentru o identitate temporară pe fiecare conexiune, către unul dintre cele două relee fixe. Verificarea a primit EOSE de două ori pe fiecare releu, separat și în pereche. Adaptorul nu este inclus în aplicație. Citirea directă a SDK-ului a eșuat, iar Tor direct s-a oprit la 5% în fereastra probei.

Briar tratează ABORT în canalul de invitații independent de ordinea temporală JOIN/LEAVE. Messenger închide acum grupul identificat în sesiunea asociată chiar dacă ceasul partenerului este în urmă. Testul JVM verifică ambele roluri, iar validatorul oficial confirmă că ABORT nu are dependențe. Acest test nu rulează aplicația Android oficială.

### Răspunsuri Tor întârziate la schimbarea rețelei

În testele pentru Tor direct și punți, un raport întârziat de progres de pe Wi-Fi oprea circuitul deja verificat pe date mobile. Fiecare verificare are acum propria revizie. O nouă verificare, schimbarea rutei sau înlocuirea controlerului invalidează răspunsurile rămase în curs. Această invalidare nu resetează termenul de pornire. SimpleX verifică politica și portul înainte și după configurarea proxy-ului.

Proba Flutter cu gateway și transporturi simulate pornește cu SimpleX dezactivat, pune un mesaj în coadă în lipsa Tor, pierde asocierea la schimbarea rețelei și verifică transmiterea prin Nostr după revenirea Tor. Mesajul rămâne în coadă în lipsa confirmării destinatarului. Proba nu confirmă livrarea publică pe Android.

### Recuperare parțială la relee și retransmiterea în grupuri

Când cel puțin un releu Nostr a răspuns, dar toate paginile primite sunt goale sau deja consumate, Messenger mai încearcă o dată releele care au eșuat la negociere cu HTTP 502, 503 ori 504. Reîncercarea respectă timpul rămas, anularea și verificarea Tor. Nu se repetă scrierile ambigue. Testul local cu SDK-ul real a recuperat un pachet NIP-59 disponibil numai pe releul care a răspuns inițial cu 503.

Adaptorul de diagnostic negociază WSS înainte de acceptarea conexiunii locale. Astfel SDK-ul vede erorile de negociere separat de întreruperea unei citiri. Cu proxy-ul de sistem, relay.damus.io a răspuns 503, apoi EOSE la reîncercare. Ambele relee au răspuns EOSE în proba combinată. Testul nu transmite evenimente publice.

Pentru retransmiterea între invitați, Messenger reține în istoria locală referința verificată din mesajul semnat la înregistrarea anterioară sau la JOIN. Dacă lipsește părintele unui răspuns, fragmentele independente pot fi transmise în continuare. Postările vechi fără această referință păstrează ordinea conservatoare. Formatul transmis prin Bramble nu s-a schimbat. Testul Flutter acoperă repornirea, sosirea ulterioară a părintelui și evitarea copiilor duplicate. Transferurile de fișiere în grup folosesc extensia negociată între clienți Messenger.

### Închiderea și reluarea sesiunilor Bramble

La închiderea conversației, Messenger retrage dreptul sesiunii vechi de a salva asocierea înainte de a elibera identificatorul. La detașarea motorului Flutter, retragerea este sincronă, iar închiderea socketurilor continuă pe un fir de lucru. Citirea și scrierea asocierii folosesc aceeași blocare. O asociere nouă devine disponibilă pentru reluare după ce stocarea criptată confirmă scrierea prin recitire.

Au trecut 35 de teste JVM, inclusiv înlocuirea sesiunii pentru același autor, anularea în timpul citirii și eșecul scrierii, și 20 de verificări cu surse Briar/Bramble. Aceste verificări nu includ aplicația Android oficială.

În ultima probă publică Tor, conexiunea directă s-a oprit la 5%, obfs4 la 2% și Snowflake la 10%. Nu a fost disponibilă o punte WebTunnel pentru probă. SDK-ul Nostr nu a reușit citirea directă. Prin adaptorul de diagnostic cu proxy, nos.lol a încheiat citirea cu EOSE, iar relay.damus.io a răspuns individual de două ori cu HTTP 503. Ambele au răspuns cu EOSE în proba combinată. EOSE indică sfârșitul rezultatelor stocate pentru interogare. Proba nu a publicat evenimente și nu confirmă livrarea. Cele 18 probe locale Nostr din ProxyLoop și Loop au trecut.

În rețeaua Tor izolată au trecut opt probe, cu două instanțe Messenger, stare de laborator în memorie și servicii onion reale. S-au verificat reconectarea, revocarea, schimbul bidirecțional cu confirmări înainte și după reluare, 96 de secunde de inactivitate, un atașament temporizat și operațiile de grup. Proba a inclus primele două remedieri ale reluării. Protecțiile suplimentare la detașarea Flutter și anularea în timpul citirii au fost adăugate ulterior și au intrat în compilarea JVM.

### Albume temporizate și reluarea citirii Nostr

Am reprodus cazul în care o imagine comună unui mesaj temporizat și unui album incomplet revenea în memoria de reutilizare după completarea albumului. Acum restricția se păstrează până la eliberarea ultimei dependențe. Albumele care sosesc ulterior nu pot prelua acea copie temporară. Au trecut 36 de teste JVM și 20 de verificări cu sursele oficiale Briar/Bramble.

La citirea unei pagini Nostr cu evenimente, Messenger verifică din nou serviciul Tor după decodare, înainte de a salva progresul. La schimbarea serviciului, pagina poate fi recitită. Pentru o pagină goală se păstrează o singură verificare după citire. Aplicația eliberează explicit resursele native ale evenimentelor transmise și citite, inclusiv la anulare. Au trecut cele 28 de probe locale cu SDK-ul Nostr din Mailbox, ProxyLoop și Loop.

Citirea directă a releelor publice a eșuat. Prin proxy-ul de diagnostic, nos.lol a încheiat interogările cu EOSE. relay.damus.io a recuperat inițial conexiunea după HTTP 503, apoi a rămas indisponibil la repetarea probei. Citirea combinată a reușit prin nos.lol. Niciuna dintre aceste probe nu a publicat evenimente.

Am repetat laboratorul cu ultimele modificări Bramble. Toate cele opt probe Tor izolate au reușit, inclusiv reluarea cu 96 de secunde de inactivitate, confirmările în ambele sensuri și atașamentul temporizat. În rețeaua publică, Tor direct a raportat conexiuni refuzate la 5% în 95 de secunde. obfs4 a ajuns la 2%, iar Snowflake la 10% în 110 secunde. Lista de test nu conține WebTunnel. Nu a fost disponibil un dispozitiv Android pentru Briar oficial.
