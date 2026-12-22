# Model de amenințări Messenger — prima etapă Ultra

Activele protejate sunt identitatea, sesiunile, istoricul, atașamentele, localizarea, datele apelurilor, arhivele și relațiile dintre contacte. Limitele de încredere sunt procesul Android, stocarea locală, puntea nativă, dispozitivul corespondent, transporturile intermediare și aplicațiile externe.

| Situație | Control și verificare | Limită rămasă |
|---|---|---|
| Pierderea ambelor confirmări locale | După un timeout direct, savedCheckV1 întreabă despre ID. savedV1 necesită identitatea contactului și dovada stocării din partea aplicației pereche. ACK-ul de transport singur nu finalizează această cale | Necesită capabilitatea savedV1, o rută locală și un peer cooperant. Confirmarea nu atestă citirea de către o persoană |
| Mesaj repetat pe rute diferite | Se păstrează ID-ul și se caută rândul expeditorului. Confirmarea SMP este distinctă de acceptarea la releu | Un releu poate întârzia traficul. Ora, volumul și IP-ul pot fi observabile |
| Stocare temporar indisponibilă | Inbox local criptat, reprogramare pe termenul cel mai apropiat, jurnalizarea confirmării înainte de expediere | Dacă prima scriere a inboxului eșuează, recuperarea poate depinde de expeditor. Nu există garanție de stocare pe un disc indisponibil |
| Link potențial înșelător | Inspecție locală a schemei, domeniului, caracterelor mascate și extensiei. Se cere acordul înaintea încărcării unui link semnalat în chat | Poate produce alarme false și poate omite fraude. Nu inspectează destinația finală după redirect, fișierul sau reputația. Accesarea poate dezvălui IP-ul |
| Compromiterea unui membru sau dispozitiv | Verificare identitate și stare locală a sesiunilor, control al datelor din backup | Nicio garanție pentru sesiunile dintre terți, un sistem compromis, copii externe sau capturi ale participanților |
| Schimbarea rețelei | Teste de failover pe SMP privat și stări WebRTC controlate. Modul exclusiv TURN nu trebuie relaxat | Doze, lipsa unui relay, oprirea forțată sau politici OEM pot întrerupe serviciul |

Nu se asumă anonimat, livrare universală sau ștergere fizică garantată. Session, Tor, Nostr, profiluri noi, roluri extinse, seifuri alternative și acces extern AI necesită model separat înainte de activare. Nu transmite automat conținut către servicii de analiză.

### Restaurarea unei stări mai vechi

O arhivă autentică poate preceda consumarea unei invitații, trimiterea unei confirmări sau actualizarea componenței unui grup. La import, Messenger invalidează local invitațiile emise încă în așteptare și elimină acțiunile restante de acceptare, citire și distribuire a listei de membri. Starea importată a rutelor SimpleX și permisiunile individuale de apel sunt resetate chiar dacă motorul nativ lipsește. Marcajul needsSessionReset rămâne până la terminarea acestor scrieri. Importul nu revocă starea dispozitivului sursă și nu certifică actualitatea componenței recuperate.

Prima pornire și ecranul de backup folosesc împreună protecția ferestrei Android. FLAG_SECURE limitează capturile pe sisteme conforme. Nu protejează împotriva unei camere externe, a unei tastaturi compromise sau a unui sistem de operare compromis.

## Apeluri de grup locale experimentale

Participanții își pot observa adresele din rețeaua locală. Politica TURN exclusiv exclude această funcție. Controlul gc1 trece prin canalele Signal individuale ale contactelor. Verificările leagă apelul de grupul local, lista inițială, identități și inițiator. Cadrele au chei direcționale separate, număr de secvență și autentificare prin mecanismul de apel existent. Nu există consens distribuit asupra listei. O deconectare poate fi observată la momente diferite, iar pierderea mesajului de eliminare poate întârzia oprirea unor legături între participanți.

Inițiatorul colectează acordurile. Fiecare client oficial verifică propriul acord înainte de a marca REC. Retragerea se propagă prin mesaje și semnale periodice, cu întârzierea rețelei. Conținutul deja înregistrat rămâne la inițiator. Un client modificat sau un dispozitiv extern poate copia media și poate ignora acordul. Expirarea depinde de ceasul dispozitivului și de rularea aplicației. Nu există garanție de ștergere fizică pe flash.

## Extinderea experimentală prin internet

Semnalizarea gcNet1 intră numai prin canalul SimpleX asociat după deschiderea pachetului Signal și verificarea identității. Nu acceptăm acest format din pachetele APP locale. Fiecare pereche utilizează politica WebRTC configurată pentru contact. Politica TURN exclusiv împiedică selectarea directă în lipsa unei configurații compatibile. Ruta directă poate dezvălui adresa IP celorlalți participanți. Serverele pot observa trafic și metadate temporale. Media circulă pe legături individuale, fără server de conferință.

Admiterea se bazează pe inițiator și pe clienți care respectă protocolul. Fiecare client existent cere aprobare pentru persoana propusă și verifică asocierea cu propunerea înainte de a extinde propria listă. Nu există un jurnal global de consens. Mesajele de control pierdute pot lăsa temporar liste diferite. Un participant ostil poate redistribui conținutul pe care îl primește. O schimbare a legăturii nu transferă acordul pentru înregistrare la o nouă sesiune. Fereastra mică poate fi vizibilă peste alte aplicații. Folosiți-o doar într-un mediu adecvat.

## Ce atestă monitorul de securitate

Scutul verde necesită verificarea locală a identităților, sesiunile Signal cu dovadă de precheie unică, observațiile SPQR în ambele direcții și absența avertismentelor cunoscute. Starea de sesiune provine din SignalEvidence. Schimbarea unei chei, a componenței sau a stării aplicației invalidează rezultatele vechi. În grup, dispozitivul poate evalua doar legăturile proprii cu fiecare membru. O eroare de citire nu constituie dovadă pozitivă. Un conflict de identitate blochează trimiterea și apelarea până la clarificare.

Disponibilitatea locală, asocierea SMP, contactul radio recent și configurarea TURN nu confirmă livrarea ori utilizarea unei rute. Un profil de rutare nu schimbă algoritmii Signal. Maximum Privacy limitează rutele de mesagerie existente, fără a garanta anonimat sau oprirea traficului altor aplicații. Nu poate retrage date deja depuse pe releu. Dezactivarea lui poate debloca mesaje în așteptare. Vezi MASTER_PLAN.md pentru limitele de testare.

## Extensie experimentală pentru SimpleX prin Tor

Cu consimțământ separat, Maximum Privacy permite și SMP prin proxy-ul Tor local. La lipsa unui circuit sau la o configurație SOCKS neconfirmată, Messenger nu autorizează SMP direct. Rutele locale directe rămân permise conform setărilor. Portul SOCKS este dinamic pe loopback. Alte aplicații locale pot încerca să utilizeze portul. Verificarea periodică prin socketul privat nu demonstrează anonimatul, izolarea sistemului sau absența atacurilor locale asupra unui dispozitiv compromis. Limitările și probele necesare pe telefon sunt descrise în [ghidul Tor](docs/ULTRA_TOR.md).

### Onion P2P și punți

Un serviciu onion efemer poate corela contactele care compară adresele. Identificatorul de rutare separat pentru fiecare contact nu înlocuiește autentificarea Signal. Listenerul local limitează numărul conexiunilor, lungimea cadrelor și durata schimbului. Un participant poate totuși afecta disponibilitatea. Snowflake expune informații de rețea participanților WebRTC și serviciilor de descoperire. O punte privată poate rămâne în fișierul privat torrc după o oprire brutală. Vezi [limitele](docs/ULTRA_TOR.md).

## Camere private și PIN alternativ

Un contact asociat poate iniția camere private și poate consuma capacitatea disponibilă. Limitele per dispozitiv reduc volumul, dar nu asigură echitate între contacte. Un proces compromis poate citi baza de date deschisă. Un PIN previzibil rămâne expus încercărilor offline dacă datele și cheia bazei sunt compromise. Ceasul local, tastatura și clientul destinatar sunt limite de încredere. [Detalii](docs/ULTRA_VAULT.md).

Ascunderea unui fir existent este un control de acces la interfață, dependent de versiunea clientului. Contactele și apelurile pot rămâne observabile. Profilul alternativ folosește altă bază SimpleX în același proces Android. Accesul direct la relee poate expune adresa IP. Biblioteca nativă poate păstra controlerul după oprire. Revocarea unui membru într-o cameră de grup devine efectivă la recepția reviziei pe fiecare dispozitiv.

### Profil alternativ, apeluri și seif

Alertele opționale țin controlerul SimpleX alternativ deschis în proces după blocarea interfeței. Canalul Android, activitatea de rețea și existența bazei pot dezvălui profilul. Blocarea nu garantează ștergerea fizică a memoriei. Nu activa alertele dacă acest risc este inacceptabil.

Semnalizarea Messenger-AV1 circulă în istoricul SimpleX individual. Clienții incompatibili pot afișa textul tehnic. După acceptare, datele SDP pot include adrese de rețea. Conexiunea directă poate expune IP-ul interlocutorului și serviciului STUN. Nu se folosește pentru politica exclusiv TURN, Maximum Privacy sau radio exclusiv. Media folosește canalul WebRTC DTLS. Nu sunt aplicate sesiunile Signal ale contului principal.

### Grupuri și monitorizare Decoy PIN

Messenger-GroupAV1 folosește identitatea membrului din chatDir SimpleX și lista locală de membri eligibili. Ofertele și răspunsurile sunt adresate logic unei perechi, dar sunt citibile în istoricul grupului. Adresele ICE pot deveni vizibile inclusiv membrilor neparticipanți. Nu există izolare a semnalizării în cadrul grupului. Politicile care interzic legăturile directe blochează apelurile. Verificarea locală a componenței nu garantează revocare instantanee când dispozitivul este deconectat.

Menținerea profilului în memorie continuă cât timp serviciul opțional funcționează, fără termen fix. Notificarea vizibilă și canalele Android pot divulga existența monitorizării. Serviciul nu păstrează PIN-ul pentru relansare și nu pornește microfonul sau camera.

### Recepție Decoy PIN și Picture-in-Picture

Când alertele sunt activate, motorul alternativ poate citi textele recente în memorie pentru recunoașterea semnalizării în conversațiile schimbate. Mesajele și identitățile nu trec în notificarea de apel. Canalul public poate dezvălui existența aplicației și momentul apelului. Accesul la conversații necesită PIN-ul. PiP expune imaginile primite oricui privește ecranul și poate menține captura activată de utilizator. Închide apelul înainte de a preda telefonul. Reconectarea folosește sesiunea acceptată, cu generații distincte pentru înlocuirea canalelor și fără acceptare automată a unei noi invitații.

### Continuitate la blocarea ecranului

În timpul unui apel Decoy conectat, blocarea interfeței revocă cheia caietului. Motorul SimpleX și starea apelului rămân în proces. Pentru semnalizare motorul citește încă istoricul recent al firului activ. Controlerul restrânge prelucrarea la identificatorul apelului și interlocutorul sau grupul în curs. Această separare nu apără împotriva compromiterii procesului.

Microfonul poate rămâne activ cu ecranul blocat. Camera poate transmite în afara aplicației numai după activarea explicită în apel, asociată sesiunii audio în serviciul Android. Notificarea vizibilă poate dezvălui existența apelului și utilizarea camerei. Oricine are acces la ecranul de control protejat poate opri captura sau încheia apelul, dar nu poate activa microfonul ori camera de acolo.

## Nostr experimental

Un releu WSS ales manual vede adresa IP, cheia destinatarului, dimensiuni și timpi. NIP-42 îi dezvăluie și cheia de autentificare. Poate întârzia, suprima, reda sau păstra pachete. Verificarea reciprocă a cheilor publice limitează asocierile greșite. Un dispozitiv deblocat, memoria procesului, tastatura și clipboardul rămân limite de încredere. Cheia de transport este distinctă de identitatea Messenger și nu este transferată prin backup. Vezi [limite și probe](docs/ULTRA_PRIVATE_ROUTES.md).

## Componente native Session și Bramble în evaluare

Rutele necesită asociere manuală. Verificați amprentele printr-un canal autentificat. Bramble expune un port local și IP-ul. Session expune IP-ul serverelor de inițializare și primului nod. Directorul de noduri, ceasul rețelei, identitatea Session, cheia backend, asocierea Bramble, tagurile, cheile direcționale și numerele fluxurilor trebuie să provină din surse autentificate și să rămână distincte pentru fiecare identitate. Nu accepta un director primit într-un mesaj sau printr-un link. Nu reutiliza numere de flux după restaurare. O confirmare BSP sau un hash de stocare Session nu poate modifica starea de livrare în Messenger. Înainte de distribuție sunt obligatorii verificarea interoperabilității, termene de expirare pentru fluxuri, controlul consumului de resurse și o politică explicită pentru pachete invalide, fără avansarea prematură a cursorului.

### Primul salt Session și Bramble prin Tor

Un operator care furnizează amprente incorecte sau un canal de distribuție compromis pot submina autentificarea TLS. Fixarea primului salt facilitează corelarea conexiunilor. Un certificat expirat, schimbat sau absent din asocierea verificată trebuie să oprească ruta configurată. Nu se învață certificate la prima conectare.

Adresa onion temporară permite încercări de conectare până la închidere. TLS reciproc și dovezile Bramble sunt necesare înainte de stocare. Un cod de asociere înlocuit poate direcționa conexiunea către un terț. Verificați întregul cod printr-un canal independent. Aceleași chei publice de contact pot corela asocierile LAN și Tor între participanți. Testul SOCKS local nu probează anonimatul, izolarea circuitelor ori disponibilitatea serviciilor onion publice.

### Test de contact Briar și distribuție TLS Session

Testul de handshake nu folosește TLS Messenger pe portul onion 80. Fluxul este protejat de mecanismele Bramble pentru contacte în așteptare. Nu admite trafic de conversație, nu schimbă indicatorii de securitate și nu acordă acces unui contact. Ambele părți cunosc materialul de rendezvous, deci adresa onion nu constituie o identitate. O tentativă poate fi întreruptă de o conexiune prematură. Linkul este de unică folosință, iar închiderea interfeței nu garantează anularea imediată a operațiunii native deja pornite. Copiile din clipboard pot persista.

Un furnizor de documente TLS vede IP-ul solicitantului, momentul și calea. Folosiți doar un operator autorizat și nu includeți secrete în URL. Semnătura Ed25519 leagă amprenta de nodul așteptat, nu garantează disponibilitatea sau siguranța operatorului. Se acceptă doar un document neexpirat și cel puțin la fel de nou ca ultima versiune acceptată pe disc, cu același conținut la egalitate. Cache-ul unei rute existente poate folosi versiunea anterioară până la 15 minute, în limita expirării. Protecția depinde de ceasul dispozitivului și de integritatea stocării locale. Pierderea stocării șterge istoricul de rotație.

### Contact Briar semnat și flux inițial

Modul de conversație necesită o acțiune separată. Identitatea Ed25519 pseudonimă per contact, protejată local prin Android Keystore, poate fi corelată de același interlocutor între sesiuni. ContactExchange v1 semnează un nonce derivat din cheia sesiunii și rol. Numele și proprietățile sunt transportate în fluxul autentificat. Se acceptă o adresă onion3 validată din schimbul autentificat și nu se utilizează numele extern ca autoritate. Încrederea inițială depinde de verificarea linkului. O substituție la prima asociere rămâne un risc. Schimbarea identificatorului salvat oprește fluxul de text. Asocierea poate lăsa un contact în aplicația celeilalte persoane chiar dacă negocierea BSP eșuează ulterior.

Mesajele noi introduse explicit trec în clar între UI și codul nativ din proces înainte de criptarea Bramble. Nu folosesc protocolul Signal al conversațiilor Messenger și nu conferă garanții postcuantice. Nu sunt rutate prin SimpleX, LAN sau Session. Istoricul separat este salvat în Db criptat. Confirmarea BSP pentru textul primit urmează salvării. Retrimiterea folosește aceeași dată BSP, același grup și aceiași octeți pentru a reproduce identificatorul. Confirmările BSP nu sunt confirmări de citire.

Reluarea păstrează cheile curente de transport, contoarele, grupurile, autorul și materialul serviciului onion într-un fișier atomic AES-GCM separat per contact, protejat prin Android Keystore și exclus din backupul Android. Nu persistă rădăcina handshake-ului. Adresa onion stabilă permite corelarea sesiunilor de către contact. Numărul de flux emis se rezervă înainte de transmisie. Numărul primit avansează după schimbul de versiuni pe fluxul autentificat. Nu se garantează protecție la restaurarea forțată a întregii stări locale pe același dispozitiv. Fișierul nativ și istoricul Dart nu sunt o singură tranzacție. O întrerupere în timpul asocierii inițiale poate necesita un nou schimb verificat.

Resincronizarea voluntară oferă doar texte proprii confirmate pe asocierea activă. O cerere BSP nu autentifică independent expeditorul. Încrederea depinde de fluxul Bramble și autorul asociat. Un ACK de ofertă indică o declarație de posesie, fără dovada citirii. Nu se persistă acordul pentru sesiuni viitoare. Un partener poate păstra copii.

### Mesaje Briar cu durată și conținut binar

Înregistrările BSP ale pieselor se corelează numai în fluxul autentificat al asocierii. Un antet cu alt tip MIME sau alt ID nu este suficient pentru salvare. MIME nu constituie o analiză antivirus. Atașamentele complete sunt salvate în istoricul local criptat, iar exportul voluntar al unui fișier permanent produce o copie în afara protecției aplicației. Nu se oferă export pentru mesaje temporare. Ștergerea logică depinde de ceas și de execuția procesului. Nu implică ștergerea fizică a paginilor SQLite, a tuturor copiilor din RAM sau a copiilor deținute de altă persoană.

### Grupuri Briar și fragmente
Creatorul este contactul asociat. Aderarea altui membru necesită dovada creatorului și semnătura membrului. Numele afișat nu este o identitate unică. Creatorul poate omite mesaje. Verificarea lanțului nu garantează consens, disponibilitate sau detectarea tuturor bifurcațiilor. Coada de dependențe și istoricul sunt limitate. Un partener poate epuiza cota sau abandona fragmente incomplete. Transferurile dezvăluie dimensiunea și digestul partenerului. SHA-256 validează reasamblarea în canalul asociat, fără a garanta siguranța conținutului.

### Limitele verificării locale a fișierelor

Fișierele pot conține date active și când numele sau antetul par valide. Inspecția ZIP nu dezarhivează și nu execută conținut. Examinează cel mult 2 048 de intrări, 2 MiB de director central și impune limite pentru dimensiunile declarate. Nu validează recursiv elemente imbricate. Verificarea PDF caută un set limitat de marcaje în primii 256 KiB. Lipsa unui avertisment nu demonstrează că fișierul este sigur. Blocarea exportului păstrează datele în stocarea privată existentă. Nu izolează parserele altor aplicații.

Exportul XFTP recitește fișierul criptat în două treceri folosind același descriptor. Prima validează conținutul înainte de deschiderea fluxului public, iar a doua autentifică fiecare bloc în timpul scrierii. Operația presupune mai mult I/O. Un furnizor de documente poate crea un fișier gol la selecție sau păstra date parțiale la o eroare ulterioară. Marcajul de ștergere din seif permite reluarea la listarea autentificată. Nu garantează ștergerea fizică sau eliminarea copiilor externe.
