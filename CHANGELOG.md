# Istoric Messenger

## 0.66.181 · Android ARM64 · 6781 · Test

Semnalizare automată, relee criptate, corecții Wi-Fi și optimizarea spațiului instalat. [Modificări și limite](VERSIUNE-0.66.181.md)

## 0.66.180 · Android ARM64 · 6780 · Test

Rutare P2P prin Wi-Fi, date mobile, Bluetooth și LoRa Meshtastic. [Modificări și compatibilitate](VERSIUNE-0.66.180.md)

## 0.66.179 · Android ARM64 · 6779 · Test

- În conversație, deschide monitorul de securitate și derulează la Transporturi. Diagnosticul local distinge între un protocol oprit, o rețea neconfirmată, lipsa unei rute eligibile, așteptarea Tor și o verificare recentă. Raportul se copiază numai la cerere și exclude numele, mesajele, adresele și cheile.
- Rutare adaptivă pentru SimpleX, Nostr și Briar, cu preferințe independente pe profil. Disponibilitatea depinde de asociere, suportul destinatarului și tipul mesajului. Verificarea unei rute nu confirmă livrarea.
- Recuperare Nostr după întreruperi, verificarea sesiunii Tor și îmbunătățiri Bramble pentru reluarea sesiunilor, grupuri și atașamente.

## 0.66.178 · Android ARM64 · 6778 · Test

- În Setări → Rețea, SimpleX, Nostr, Briar și Tor Onion au comutatoare și pictograme animate distincte. Animațiile respectă preferința de reducere a mișcării.
- Contactele Messenger verificate pot asocia automat Nostr și Bramble prin SimpleX, fără introducerea cheilor sau a adreselor. Ambele telefoane trebuie să accepte. Releele Nostr văd IP-ul și metadatele. Bramble local comunică adresa Wi-Fi contactului.
- Recepția în fundal rămâne activată pentru transporturile permise, inclusiv după actualizare. Android poate întârzia notificările. După instalare, deschide aplicația o dată.
- Tor Onion activează Maximum Privacy după confirmare. Nostr și Bramble local sunt suspendate. Oprirea Onion păstrează profilul și SimpleX prin Tor.
- Am îmbunătățit recuperarea mesajelor, verificările pentru apeluri și grupuri, sincronizarea Briar, Live Location și gestionarea zonelor din atlas.

## 0.66.177 · Android ARM64 · 6777 · Test

- Apelurile directe verifică dacă semnalele de prezență și comenzile de oprire aparțin conexiunii WebRTC active. Protecția necesită două telefoane compatibile. Cu versiunile anterioare se păstrează formatul vechi.
- După o citire eșuată în fundal, Nostr poate reîncerca imediat o singură dată la schimbarea rețelei sau revenirea în aplicație.
- O citire Briar reușită nu mai anulează pauza după erori repetate pe Nostr.
- La trecerea între radar și harta Live Location, ultimul punct local se păstrează până la expirarea lui inițială.
- Dacă fluxul GPS continuu nu pornește, harta și radarul reîncearcă după 2, 4, 8, 16 și apoi 30 de secunde.

## 0.66.176 · Android ARM64 · 6776 · Test

- Nostr reia o singură dată sincronizarea imediat dacă revenirea în aplicație sau schimbarea rețelei coincide cu o citire eșuată.
- Apelurile directe verifică dacă o confirmare WebRTC aparține negocierii active. Protecția necesită două versiuni compatibile. Telefoanele mai vechi folosesc formatul anterior.
- Traseul rămâne disponibil când GPS-ul repetă aceeași măsurătoare. Dacă poziția sau precizia se schimbă la confirmare, aplicația cere reconfirmarea înainte de a trimite coordonatele.
- Live Location păstrează ultimul punct valid la o citire lipsă, fără să îi prelungească valabilitatea.
- Radarul mărește treptat pauza dintre încercări dacă fluxul GPS nu pornește.
- Contactul selectat pe radar rămâne vizibil la corectarea ceasului cât timp poziția live este validă.
- Atlasul redeschide zona salvată în centrul corect și la limitele nordică și sudică ale hărții.

## 0.66.175 · Android ARM64 · 6775 · Test

- La revenirea în aplicație sau la schimbarea rețelei, o citire Nostr aflată în curs păstrează cererea de sincronizare.
- Nostr continuă verificarea istoricului când cursorul avansează chiar dacă o pagină conține doar evenimente deja procesate. Se limitează numărul de pagini și timpul pentru începerea unei noi citiri.
- Apelurile directe confirmă semnalizarea după ce WebRTC aplică descrierea primită. Închiderea sau expirarea anulează confirmarea în așteptare.
- Radarul și harta țin cont de vechimea măsurătorilor GPS primite de la Android.
- Dacă serviciul de partajare pornește lent, vizualizarea locală rapidă reîncearcă de până la patru ori cât timp ecranul rămâne activ.
- În modul tuturor locațiilor live, radarul suspendă localizarea proprie când dispare ultimul contact și o reia când apare o locație activă.
- Descărcarea hărții stradale are progres pe segmente, anulare manuală și o limită totală de 60 de secunde pentru transfer. Zona anterioară se păstrează dacă descărcarea eșuează.
- Linia traseului evită redesenarea când punctele și stilul rămân identice.

## 0.66.174 · Android ARM64 · 6774 · Test

- Apelurile directe confirmă semnalizarea WebRTC numai după acceptarea de către Android, inclusiv la retransmitere.
- Rezerva Nostr citește până la cinci loturi consecutive de câte opt mesaje. Citirea se oprește dacă nu mai face progres.
- Radarul elimină distanța și direcția când poziția proprie expiră.
- Harta live poate continua să primească poziții aproximative prin furnizorii disponibili în Android.
- În timpul partajării live, radarul și harta vizibile solicită local poziția la o secundă, fără să mărească frecvența trimiterilor către contact.
- Atlasul evită redesenarea la aceeași poziție și același zoom când conținutul rămâne identic.
- Gestionarea zonei stradale este în Setări → Sistem → Hartă stradală offline. Descărcarea verifică din nou permisiunea înainte de a trimite cererea către OpenFreeMap.

## 0.66.173 · Android ARM64 · 6773 · Test

- Radarul și harta live primesc poziții locale de la Android la un interval solicitat de o secundă. Dacă există o măsurătoare recentă și precisă, poziția apare imediat. Prima încercare durează cel mult 12 secunde după acordarea permisiunilor.
- În Contacte, o apăsare lungă pe harta live readuce punctele în cadru. Indicatorul de localizare este animat.
- Atlasul permite descărcarea opțională a unei zone stradale OpenFreeMap cu date OpenStreetMap și zoom până la nivelul 20. Furnizorul vede IP-ul și zona la descărcare. Harta de bază funcționează offline. În profilul de confidențialitate maximă se folosesc doar date locale.
- Cardurile de locație disting punctele alese manual de pozițiile GPS și afișează precizia disponibilă. Setările sunt regrupate.
- Transportul Tor gestionează separat procesul de conectare și starea punților.

### Limite

Precizia și viteza localizării depind de telefon și semnal. Atlasul păstrează o singură zonă detaliată criptată. Detaliile disponibile variază în funcție de acoperirea OpenStreetMap. Conectarea prin toate tipurile de punți Tor și interoperabilitatea completă cu Briar nu sunt confirmate. Versiunea păstrează statutul de test.

## 0.66.172 · Android ARM64 · 6772 · Test

- Rezerva Nostr permite recuperarea mesajelor de grup și a transferurilor eligibile în fundal.
- Grupurile Briar acceptă mai mulți invitați. Messenger gestionează istoricul primit în altă ordine și fragmentele sosite înaintea aderării.
- Transportul Tor raportează progresul conectării și gestionează punțile obfs4, Snowflake și WebTunnel.

### Limite

Versiune de test cu aceeași cheie. Fișierele în grupuri sunt o extensie între utilizatorii Messenger. Interoperabilitatea completă cu aplicația oficială Briar rămâne neverificată. În mediul de testare, obfs4 și Snowflake nu au finalizat conectarea la Tor public. WebTunnel nu a fost verificat cu o punte publică.

## 0.66.171 · Android ARM64 · 6771 · Test

- Un vecin LAN inactiv nu mai provoacă o retrimitere automată prin SimpleX înainte de expirarea așteptării Nostr.
- Live Location poate relua transmiterea după o conexiune lentă fără să prelungească valabilitatea coordonatelor.
- Dacă recepția nu a pornit în fundal, Android verifică din nou după apeluri și localizare. Încercările se răresc după primele două eșecuri.
- Messenger citește mesajele și semnalizarea primită înainte de verificarea încărcărilor SimpleX. Interogările de stare împart un buget de o secundă pe ciclu.
- Restaurarea elimină identificatorii și termenele vechilor transporturi din mesajele în așteptare. Retrimiterea rămâne manuală.
- Apelurile de grup evită retrimiterea prin internet a cadrelor audio deja confirmate, expirate sau retransmise.
- Copiile automate reîncearcă de până la două ori după erori temporare de scriere. Aplicația înregistrează refuzul Android de a programa copia.
- Verificările de fundal pot fi mai rare în timpul așteptării confirmării Nostr.

## 0.66.170 · Android ARM64 · 6770 · Test

- Messenger păstrează în coada locală termenul următoarei încercări pentru mesajele trimise prin Nostr care așteaptă confirmarea destinatarului.
- Repornirea aplicației și schimbarea rețelei nu mai declanșează o retrimitere prematură prin Nostr. După expirarea intervalului, aplicația poate relua automat livrarea la revenirea în prim-plan.
- Confirmarea livrării sau preluarea mesajului de către SimpleX ori Briar elimină termenul Nostr. Verificarea folosește ciclurile existente, fără un serviciu suplimentar.

## 0.66.169 · Android ARM64 · 6769 · Test

- La revenirea în aplicație și în timpul verificărilor periodice, Messenger reia mesajele text blocate pe legături locale. Pauzele cresc până la 30 de minute dacă legătura rămâne indisponibilă.
- O eroare de reconectare SimpleX nu mai oprește verificarea restului cozii. După o respingere explicită, Messenger încearcă o rută SimpleX alternativă sau, pentru conversații individuale eligibile, rezerva Nostr autorizată.
- Deschiderea unei conexiuni Nostr are o limită de 20 de secunde. Aplicația închide conexiunile care sosesc prea târziu.
- Mesajul rămâne în coadă până la confirmarea destinatarului. Mesajele suspendate sau marcate pentru retrimitere manuală își păstrează starea.

## 0.66.168 · Android ARM64 · 6768 · Test

- Serviciul Android așteaptă confirmarea inițializării Messenger și poate relua pornirea în fundal dacă profilul este autorizat.
- Citirea unei arhive criptate folosește un fir separat de procesarea Signal. Dacă închiderea profilului eșuează, importul este abandonat înaintea unei noi încercări de închidere și recuperare.
- La prima accesare a stocării după repornire, Messenger curăță baza temporară a unui import întrerupt.
- Apelurile audio și video de grup rezervă timp pentru retransmiterea sunetului pe ruta alternativă.
- Live Location reduce solicitările GPS după eșecuri repetate pe rute lente. Mesajele mesh nu mai țin procesorul activ pentru o trimitere refuzată de toate legăturile.
- Cu backupul activat și dosarul ales, Android poate verifica în fundal dacă este necesară o copie criptată. Verificarea la revenirea în aplicație rămâne activă. Copiile automate sunt limitate la una pe zi.

## 0.66.167 · Android ARM64 · 6767 · Test

- Messenger verifică arhiva criptată și posibilitatea de a redeschide cheile pe telefonul nou înainte de înlocuirea profilului.
- Dacă importul eșuează înainte de confirmarea internă, aplicația revine la datele anterioare. După o oprire forțată, recuperarea se reia la redeschidere. După confirmare, aplicația finalizează importul.
- Profilul importat se deschide local înainte de pornirea comunicațiilor. Pentru restaurare folosește fișierul criptat și codul de 30 de cifre. Salvează separat profilul de pe telefonul destinație dacă dorești să îl păstrezi și alege din nou dosarul pentru copii automate după import.
- Serviciul Android poate relua recepția SimpleX autorizată la pornire înainte de afișarea interfeței, în limitele impuse de sistem.

## 0.66.166 · Android ARM64 · 6766 · Test

- Când jurnalul Android este plin și o confirmare întârzie, Messenger poate elibera spațiu procesând copii deja deschise, păstrând înregistrarea neconfirmată.
- Live Location tolerează o întârziere temporară la verificarea serviciului Android și oprește sesiunea dacă erorile persistă.
- În apelurile de grup, Messenger așteaptă până la 300 ms pentru confirmările locale lente, reducând copiile audio inutile prin internet.
- Live Location mărește progresiv intervalul dintre încercările eșuate, până la 30 de secunde, și cere o poziție nouă la reapariția rutei.
- Pe rute lente, Messenger cere actualizări GPS mai dese dacă poziția ar expira în tranzit. Limita de prospețime rămâne 15 secunde.
- În apelurile individuale, Android anunță schimbările ieșirii audio. Messenger păstrează o verificare de rezervă la 15 secunde.

## 0.66.165 · Android ARM64 · 6765 · Test

- Dacă lipsește confirmarea internă de salvare, Messenger poate relua procesarea de două ori, cu același identificator.
- Când jurnalul Android este plin, copiile intermediare neconfirmate își păstrează prioritatea și după primul minut.
- Apelurile de grup așteaptă mai mult confirmările locale întârziate pentru a evita retransmisiile inutile prin internet.
- La recuperarea sunetului pe ruta secundară, redarea ține cont de timpul deja petrecut în tranzit.
- Live Location acceptă confirmarea contactului chiar dacă Android încă așteaptă finalizarea trimiterii locale, evitând o copie prin internet.
- Live Location detectează erorile repetate ale serviciului chiar dacă între ele apar citiri fără poziție. Lipsa semnalului GPS nu oprește singură sesiunea.
- După dialogul de permisiuni, Messenger verifică starea cererii și a sesiunii pentru a recupera un răspuns Android pierdut.

## 0.66.164 · Android ARM64 · 6764 · Test

- Dacă lipsește confirmarea internă de salvare, Messenger reia o singură dată procesarea mesajului după cinci minute, cu același identificator.
- La repornire cu jurnalul plin, Messenger recuperează mai întâi copiile intermediare. Comenzile de transfer lasă 16 locuri pentru mesaje text.
- În apelurile de grup, Messenger ajustează momentul retransmiterii și întârzierea redării pentru a recupera sunetul când ruta secundară este lentă.
- Live Location se oprește și solicită retragerea poziției după cinci expirări consecutive ale cererilor către serviciul GPS. Lipsa temporară a semnalului GPS permite continuarea căutării.
- La schimbarea orei telefonului, harta și radarul păstrează vechimea poziției primite fără a-i prelungi valabilitatea.
- Messenger compactează jurnalul mai rar în timpul traficului continuu, reducând volumul de date rescrise.

## 0.66.163 · Android ARM64 · 6763 · Test

- Jurnalul Android păstrează locuri pentru pachete de mesagerie și control când fragmentele de fișiere umplu coada.
- Dacă lipsește o confirmare internă, după 60 de secunde procesarea poate continua cu alte mesaje. Înregistrarea neconfirmată rămâne disponibilă pentru recuperare.
- La apelurile de grup, fereastra audio ține cont și de latența rutei de rezervă.
- Live Location verifică pornirea întârziată și trimite oprirea către contact independent de răspunsul serviciului Android.
- Citirile GPS sunt reluate gradual după erori temporare, în limita a patru reîncercări consecutive.
- Messenger păstrează o referință de timp locală la schimbarea orei și indică pozițiile fără confirmare locală.
- O măsurare GPS identică și încă valabilă se poate confirma local fără trimitere suplimentară prin internet și fără prelungirea valabilității.

## 0.66.162 · Android ARM64 · 6762 · Test

- Apelurile de grup adaptează timpul de așteptare pentru audio la întârzierea retransmiterilor, inclusiv când se pierd pachete.
- La revenirea cheii, Messenger reia procesarea pachetelor blocate în fundal și a mesajelor sigilate amânate la pornire.
- În timpul unei rafale de mesaje, sosirile noi păstrează cel mai apropiat termen de procesare.
- Jurnalul se compactează mai rar când există fragmente de fișiere în așteptare.
- Live Location solicită confirmarea criptată a poziției pe ruta locală. În lipsa ei, poate încerca o dată ruta de internet permisă.
- Ritmul actualizărilor și vechimea poziției locale folosesc timpul scurs, independent de schimbarea orei telefonului.
- Dacă citirea GPS nu răspunde în trei secunde, aplicația poate relua citirile fără să aștepte rezultatul blocat.

## 0.66.161 · Android ARM64 · 6761 · Test

- Apelurile de grup recuperează separat loturile audio lipsă și le reordonează într-o fereastră de 95 ms când există două rute autorizate.
- Confirmările întârziate ajustează timpul de retransmitere pentru a limita traficul redundant.
- Pachetele noi solicită procesarea în fundal dacă există deja un consumator activ.
- Mesajele amânate din cauza cheii indisponibile pot fi reluate când aplicația obține din nou cheia.
- Jurnalul atribuie identificatori la salvare pentru a reduce rescrierile în timpul recuperării.
- Live Location poate folosi ruta de internet permisă după refuzul trimiterii locale.
- Harta și radarul folosesc vechimea măsurării GPS la expedierea poziției live.
- Durata partajării nu mai depinde de schimbarea orei telefonului.

## 0.66.160 · Android ARM64 · 6760 · Test

- Harta păstrează contactul și zoomul după o întrerupere scurtă. Dacă poziția expiră sau identitatea se schimbă, alegi din nou destinația.
- Harta și radarul din chat reîncearcă localizarea după erori temporare, la 5, 10 și 20 de secunde. Nu repetă automat solicitarea unei permisiuni refuzate.
- După oprirea partajării live, butonul „Poziția mea” permite folosirea radarului local fără reluarea partajării.
- Când Android oferă ora rețelei sau a sateliților, Messenger o folosește pentru a corecta diferențele dintre ceasuri. Pozițiile expiră după 30 de secunde.
- Pe conexiuni lente, timpul de trimitere este inclus în intervalul dintre citiri. Radarul poate afișa deplasarea locală în timp ce cardul trimis arată ultima poziție acceptată de transport.
- Aplicația verifică din nou contactul și poziția înainte de deschiderea hărții externe sau solicitarea indicațiilor.

## 0.66.159 · Android ARM64 · 6759 · Test

- În apelurile de grup, un lot audio fără confirmare locală după 70 ms poate fi retransmis prin conexiunea WebRTC deja deschisă și autorizată, cu același număr de secvență.
- Jurnalul plin permite temporar suprapunerea a până la 32 de înregistrări în timpul predării mesajelor brute pentru salvare.
- La erori repetate de citire sau rescriere, recepția reîncearcă la intervale crescătoare de până la cinci minute.
- Dacă accesul la cheie este temporar indisponibil, aplicația reia verificarea pachetelor în așteptare fără a ocoli blocarea.
- Jurnalul atribuie identificatori pachetelor eligibile într-o singură trecere, reducând rescrierile la procesarea pe pagini.
- Locația live filtrează variațiile GPS mici în funcție de precizie și păstrează actualizările periodice.

## 0.66.158 · Android ARM64 · 6758 · Test

- Jurnalul Android păstrează pachetele de mesaje și control al transferurilor până la confirmarea procesării sau predarea către o înregistrare persistentă. După repornire, pachetele neconfirmate pot fi reluate cu expeditorul original.
- La erori repetate de salvare, aplicația poate relua încă o dată operația fără redeschiderea conversației. Numărul încercărilor automate este limitat.
- În apelurile de grup, recepția audio pe legătura locală se confirmă separat de video. Dacă lipsesc confirmările, aplicația poate folosi și conexiunea WebRTC de rezervă autorizată pentru acel participant.
- Apelurile individuale iau în calcul rapoartele audio rare și pot asocia raportul prin identificatorul fluxului local. Lipsa completă a rapoartelor nu declanșează singură reconectarea.
- Când GPS-ul nu oferă o poziție, intervalul dintre citiri crește treptat până la 10 secunde. După revenirea poziției, ritmul obișnuit se restabilește.

## 0.66.157 · Android ARM64 · 6757 · Test

- Recepția în fundal reîncearcă deschiderea mesajelor după erori repetate și procesează în ordine loturi de pachete de mesaje și control al transferurilor când există un consumator activ și cheia locală este disponibilă.
- O notificare eșuată poate fi reluată la procesarea mesajului. Deblocarea poate grăbi recuperarea serviciului după erori temporare.
- Apelurile de grup confirmă separat recepția cadrelor video pe ruta locală. Dacă lipsesc confirmările, aplicația poate transmite și prin conexiunea WebRTC autorizată. Verificările rutei de rezervă sunt mai rare când legătura locală funcționează.
- Apelurile individuale detectează întârzierea primului cadru când camera interlocutorului este activă. Statisticile video identice nu mai declanșează actualizări repetate.
- Partajarea live reduce frecvența solicitărilor GPS și a transmisiilor când telefonul staționează.

## 0.66.156 · Android ARM64 · 6756 · Test

- Apelurile de grup compatibile pot trece între Wi-Fi Direct, Bluetooth și internet pentru fiecare pereche de participanți. Comutarea cere acordul ambelor aplicații prin setările de apel, asociere SimpleX și WebRTC permis. Pe Bluetooth, imaginea este mai mică și se actualizează mai rar.
- Apelurile individuale verifică progresul cadrelor video și al pachetelor audio când WebRTC furnizează statisticile necesare. Recuperarea păstrează sesiunea și limitează încercările repetate.
- Partajarea locației live pornită din chat poate continua în fundal cu ecranul stins. O poți opri din chat, din hartă sau din notificarea Android. Harta din Contacte permite zoom. Radarul actualizează direcția automat cât timp este vizibil.
- Recepția în fundal poate procesa mesajele salvate din spatele fragmentelor de atașamente. Notificările de mesaj așteaptă salvarea locală. Pornirea are o reîncercare suplimentară la erori temporare. Buzz respectă opțiunile de vibrație.

## 0.66.155 · Android ARM64 · 6755 · Test

- În Contacte, radarul și busola sunt reunite. Harta Locație live afișează contactele care îți partajează poziția. Poți deschide harta mare din cardul live al conversației individuale active.
- „Poziția mea” afișează local punctul tău albastru, distanța în linie dreaptă și direcția. Butoanele animate respectă tema și preferința pentru mișcare redusă.
- „Traseu auto” cere confirmare înainte de a trimite cele două poziții către serviciul public OSRM, care vede și adresa IP. Folosește-l cu acordul contactului. Traseul se recalculează la cerere și este indisponibil în Maximum Privacy.
- Buzz are un nou efect vizual și trei serii a câte trei vibrații scurte, în funcție de setările Android. Limita rămâne un Buzz la cinci secunde pentru fiecare contact.
- Am eliminat bulele plutitoare Android. Notificările obișnuite rămân disponibile.
- La apăsarea butonului de previzualizare video, cererea se face fără dialogul suplimentar. Platforma poate vedea IP-ul, identificatorul clipului și ora solicitării.

## 0.66.154 · Android ARM64 · 6754 · Test

- Buzz în chatul individual transmite trei vibrații scurte când setările permit. Simbolul se mișcă în interiorul butonului. Poți trimite un Buzz la 5 secunde per contact și poți dezactiva alertele din Notificări.
- În conversația individuală deschisă poți partaja locația live. Actualizările depind de menținerea chatului activ și de permisiunile Android. Am rafinat harta, radarul și selectorul de emoji.
- În Setări → Conversații poți activa acceptarea automată a atașamentelor compatibile de până la 100 MiB. Opțiunea este dezactivată în Maximum Privacy. Fișierele directe salvate local nu migrează automat la restaurare.
- Bulele Android permit accesul la istoricul recent și răspuns în sesiunea deblocată, în funcție de setările de confidențialitate.
- Am ajustat recuperarea apelurilor individuale la schimbarea rețelei. Pot exista pauze dacă se pierde conectivitatea.
- Rutele experimentale includ modificări de reconectare Briar, publicare onion și livrare Nostr prin mai multe relee. Interoperabilitatea și comportamentul pe telefoane fizice necesită verificări suplimentare.

## 0.66.153 · Android ARM64 · 6753 · Test

- În conversațiile individuale, pozele, videoclipurile și fișierele compatibile pot primi bife pline când ambele persoane au activat confirmările de citire. La albume se ține cont și de paginile vizualizate prin glisare. Bifa indică afișarea mesajului, fără a garanta redarea completă sau deschiderea unui document extern.
- Atinge locația pentru a extinde harta offline în chat. Poți copia coordonatele, folosi radarul, deschide OpenStreetMap sau alege o aplicație de hărți compatibilă. Serviciul extern primește coordonatele numai dacă îl deschizi.
- Bulele Android pot recupera asocierea conversației în sesiunea activă. Am adăugat descrieri pentru atașamentele fără text și avatarul în scurtătura de conversație. Android poate păstra această scurtătură. Blocarea aplicației și notificările private limitează accesul la previzualizare și răspuns.

## 0.66.152 · Android ARM64 · 6752 · Test

- SimpleX reia mai devreme citirea unui istoric lent. La stocare blocată, aplicația verifică mai multe semnale recente și amână apelurile mai vechi dacă ar putea lipsi o anulare. Cel mai recent apel are loc în coadă și după opt anulări.
- Apelurile audio și video încearcă să refacă mai repede conexiunea când treci între Wi-Fi și date mobile. Recuperarea depinde de rețea și de telefonul interlocutorului.
- Evenimentele simultane de revenire din Doze sunt grupate. Wi-Fi Aware verifică permisiunea și disponibilitatea înainte de pornire. Radar poate relua partajarea cu acordul tău chiar dacă o trimitere anterioară întârzie.
- Poți selecta mai multe fotografii, videoclipuri recente și fișiere. Albumele trimise și primite folosesc tema conversației și se pot răsfoi prin glisare.
- Cardurile de locație includ o hartă locală și un link OpenStreetMap. Bulele de chat pot afișa fotografia contactului dacă setările de confidențialitate și Android permit acest lucru.

## 0.66.151 · Android ARM64 · 6751 · Test

- Poți selecta mai multe fotografii și videoclipuri pentru conversații individuale și grupuri. Versiunile compatibile le afișează împreună în albume. Fișierele se livrează separat.
- În Contacte, Radar și Busolă poți vedea distanța în linie dreaptă și direcția către persoanele care îți partajează poziția live. Nu este navigare rutieră.
- Partajarea GPS către un contact individual necesită confirmare și o versiune compatibilă pe ambele telefoane. Durează maximum 15 minute și se oprește la ieșirea din Radar și Busolă, la blocarea aplicației sau la trecerea în fundal. Pozițiile fără actualizări expiră după 30 de secunde.
- Am reorganizat Contacte, eliminat umbrele de la marginile ecranelor Apeluri, Contacte și Setări și eliminat schimbarea taburilor principale prin glisare.

## 0.66.150 · Android ARM64 · 6750 · Test

- La revenirea online, ofertele de apel așteaptă verificarea anulărilor din paginile următoare ale aceleiași cozi. O schimbare de rețea poate relua verificarea.
- Dacă istoricul și jurnalul nu pot fi scrise, Messenger caută semnalizarea recentă într-o fereastră limitată fără să confirme mesajele nesalvate. Cozile extreme pot întârzia în continuare apelurile.
- Recuperarea SimpleX folosește paginarea înainte după primul cursor valid. Prima căutare lentă își poate continua parcurgerea la următorul ciclu.
- Dacă pornirea Flutter eșuează repetat, serviciul Android încă activ reîncearcă la cinci minute cât timp recepția în fundal este autorizată. Android poate amâna execuția.

## 0.66.149 · Android ARM64 · 6749 · Test

- La trecerea de pe Wi-Fi pe date mobile, apelul poate aștepta revenirea fluxului media până la limita de 30 de secunde. Camera activă este suspendată temporar în timpul reconectării.
- La ieșirea din Doze, Messenger reia verificarea mesajelor din fundal. Bluetooth LE și Wi-Fi Direct reduc frecvența încercărilor când sunt indisponibile.
- La blocarea stocării, aplicația permite procesarea semnalizării în limita spațiului rezervat și verifică anulările din același lot înainte de sonerie.
- Recuperarea verifică referințele reacțiilor și recitește jurnalul înainte de eliberarea memoriei. Confirmarea livrării rămâne condiționată de salvarea în istoric.

## 0.66.148 · Android ARM64 · 6748 · Test

- Când stocarea refuză scrierile, Messenger păstrează mai compact mesajele în memorie pentru ca semnalizarea apelurilor să poată continua în timpul unui val de mesaje. La saturarea cozii, apelurile pot întârzia în continuare.
- La recuperarea mesajelor, o reacție cu format invalid în jurnalul principal nu mai blochează citirea unei copii valide. Livrarea se confirmă după salvare.

## 0.66.147 · Android ARM64 · 6747 · Test

- Când Messenger reia o ștergere întreruptă, conversația rămâne în listă dacă a primit între timp mesaje noi.
- Mesajele în curs de ștergere sunt excluse și din rezultatele căutării, inclusiv în conversația deja deschisă.
- Recepția prin SimpleX verifică și celelalte copii locale când citirea unei înregistrări eșuează. Confirmările se trimit după salvare.
- La revenirea conexiunii în apelurile locale de grup, Messenger acordă timp suplimentar pentru reconfirmarea autentificată a participanților.
- În timpul unei erori de stocare, Messenger comprimă local mesajele mari din memoria temporară când este util. Rezerva suplimentară ajută semnalizarea apelurilor. Recepția se poate opri temporar la saturarea memoriei.
- La schimbarea stării Bluetooth sau Wi-Fi Direct, Messenger evită încercările imediate de pornire dacă lipsesc permisiunile.

## 0.66.146 · Android ARM64 · 6746 · Test

- La reluarea ștergerii unei conversații, Messenger păstrează mesajele noi sosite în jurnal după începerea operației.
- Dacă ștergerea eșuează repetat la pornire, aplicația ascunde rândurile vizate și reîncearcă operația la intervale crescătoare.
- Recuperarea mesajelor SimpleX verifică și copia de rezervă când înregistrarea principală este invalidă și nu poate fi rescrisă.
- Rezerva temporară pentru mesajele nesalvate folosește mai puțină memorie și lasă loc semnalizării apelurilor după o rafală de mesaje mari. În cazul unei avarii prelungite de stocare, recepția se poate opri la atingerea limitei.
- La întârzieri mari în apelurile locale de grup, participanții au timp suplimentar pentru reconfirmarea autentificată a prezenței.
- Evenimentele repetate de activare Bluetooth și Wi-Fi Direct nu mai declanșează verificări imediate pentru fiecare anunț identic.

## 0.66.145 · Android ARM64 · 6745 · Test

- La recuperarea mesajelor SimpleX, o înregistrare locală nevalidă nu mai anulează o copie de rezervă validă.
- Ștergerea conversației pregătește toate marcajele înainte de eliminarea mesajelor. Operația întreruptă după salvarea planului se reia la pornire.
- În apelurile de grup, participanții compatibili pot reconfirma prezența când întârzierea rețelei crește brusc. Cadrele vechi rămân filtrate.
- Semnalizarea apelurilor SimpleX are mai mult spațiu în timpul rafalelor de mesaje mici când stocarea este temporar indisponibilă. Rezerva din memorie rămâne limitată.
- Bluetooth și Wi-Fi Direct reiau verificările la activarea adaptorului relevant sau la acordarea permisiunilor necesare.
- Marcajele pentru mesajele șterse se grupează în până la 16 înregistrări criptate. Numărul amprentelor păstrate crește în continuare cu istoricul.

## 0.66.144 · Android ARM64 · 6744 · Test

- Mesajele deja primite și șterse local nu reapar la recuperarea unei confirmări pierdute. Se păstrează un marcaj local fără conținut.
- Dacă jurnalele SimpleX sunt indisponibile, Messenger încearcă imediat salvarea în istoricul criptat și verifică rezultatul înaintea confirmării.
- O intrare locală cu date nevalide este izolată la recuperare și nu mai blochează ștergerea altui chat.
- Apelurile de grup între versiuni compatibile filtrează loturile media întârziate folosind timpul relativ autentificat.
- La pornirea la rece, Messenger poate revalida identitatea pentru recepția în fundal după o eroare temporară de acces la cheie.
- Bluetooth și Wi-Fi Direct verifică mai rar disponibilitatea când lipsesc permisiunile sau adaptorul este oprit. Verificarea se reia la schimbarea stării radio sau a permisiunilor.

## 0.66.143 · Android ARM64 · 6743 · Test

- Ștergerea conversației neutralizează intrările locale restante chiar dacă eliminarea lor eșuează.
- La salvarea unui mesaj retrimis, SimpleX curăță și copiile de recuperare ale aceluiași mesaj.
- Android păstrează eticheta validată pentru aceeași identitate la o eroare temporară de resigilare și reîncearcă limitat.
- Apelurile video de grup așteaptă progres nou după expirarea imaginii, inclusiv după întreruperi parțiale.
- La saturarea jurnalelor SimpleX, aplicația încearcă salvarea directă în istoricul criptat pentru a putea procesa confirmări și apeluri dacă istoricul încă permite scrierea.
- Modul Echilibrat reduce menținerea procesorului activ și căutările de dispozitive când Messenger este inactiv în fundal, pe baterie.

## 0.66.142 · Android ARM64 · 6742 · Test

- SimpleX salvează local mesajele într-o zonă de recuperare criptată dacă jurnalul principal refuză scrierea. Confirmările și apelurile pot continua și la 129 de mesaje în așteptare dacă zona de recuperare permite scrierea.
- După repornire, Messenger reia salvările din această zonă chiar dacă expeditorul nu mai este online. Dacă toate scrierile eșuează, memoria rămâne limitată și poate fi necesară retransmiterea.
- Citirea unei conversații actualizează și informația de recuperare când salvarea metadatelor eșuează.
- După o întrerupere totală în apelurile de grup, reluarea imaginii expirate așteaptă un semnal autentificat mai nou.
- Verificarea de proximitate semnalează conflictele nerezolvate. Pentru contactele vechi verificate anterior prin QR, reverificarea explicită a aceleiași identități poate rezolva un conflict fără motiv salvat. Dovezile eșuate rămân blocate.
- Modul Economic limitează repornirile anunțurilor Bluetooth când treci des între aplicații.
- Testul de recuperare distinge mesajul urmărit de confirmările altor mesaje.
- Dacă treci de la 0.66.133 sau mai vechi, salvează separat conținutul dorit din Secure Vault înainte de actualizare. Începând cu 0.66.134, conținutul vechi rămâne criptat pe dispozitiv, fără acces din aplicație.

## 0.66.141 · Android ARM64 · 6741 · Test

- SimpleX poate procesa confirmări și apeluri la 128 de mesaje în așteptare. Mesajele suplimentare folosesc un jurnal local criptat. Dacă toate scrierile eșuează, preluarea se oprește la epuizarea rezervei. Închiderea procesului poate necesita retransmitere.
- După un conflict nou de nume, verificarea QR corectă permite reluarea comunicării. Conflictele vechi cu motiv necunoscut și dovezile de identitate eșuate rămân blocate.
- La revenirea în aplicație și sincronizare se reiau salvările în așteptare pentru contactele autorizate.
- Numărul de mesaje necitite și previzualizarea se refac după repornire inclusiv când conversația a fost citită între două salvări eșuate.
- În apelurile video de grup, cadrele întârziate anterioare ultimului semnal autentificat nu mai readuc imaginea expirată.
- Modul Economic limitează repornirile scanării Bluetooth la schimbări rapide între aplicații.
- Dacă treci de la 0.66.133 sau mai vechi, salvează separat conținutul dorit din Secure Vault înainte de actualizare. Începând cu 0.66.134, conținutul vechi rămâne criptat pe dispozitiv, fără acces din aplicație.

## 0.66.140 · Android ARM64 · 6740 · Test

- SimpleX păstrează temporar până la 128 de mesaje autentificate când jurnalul nu poate fi scris și amână preluarea la atingerea limitei. Oprirea procesului înainte de salvare poate necesita retransmitere.
- Conversațiile își refac previzualizarea și numărul de necitite după erori de salvare, inclusiv pentru mesaje sosite în ordine inversă.
- În apelurile de grup, imaginea blocată a unui participant dispare până la primirea unui cadru nou. Sunetul rămâne independent.
- Comenzile de pornire și oprire a camerei de grup au limite de timp și permit reîncercarea după o eroare.
- Invitațiile SimpleX neacceptate permit verificări mai rare în fundal când funcționează ascultarea evenimentelor.
- Modul Economic reduce activitatea rețelei locale când Messenger este în fundal și ecranul este aprins, cu excepții pentru apeluri și transferuri active.
- Dacă treci de la 0.66.133 sau mai vechi, salvează separat conținutul dorit din Secure Vault înainte de actualizare. Începând cu 0.66.134, conținutul vechi rămâne criptat pe dispozitiv, fără acces din aplicație.

## 0.66.139 · Android ARM64 · 6739 · Test

- SimpleX reîncearcă local salvarea mesajelor autentificate când jurnalul este indisponibil temporar, cât timp procesul rămâne activ.
- În apelurile video de grup, camera se oprește după patru secunde fără cadre valide, pentru a evita afișarea unei imagini înghețate.
- Mesajele recuperate mai vechi decât previzualizarea sau cu aceeași oră refac contorul de necitite fără să înlocuiască mesajul mai nou.
- Bluetooth LE și Wi-Fi Direct verifică disponibilitatea înainte de pornire și răresc încercările după erori repetate.
- Panoul Briar suspendă actualizările vizuale când este ascuns sau aplicația trece în fundal.
- Dacă treci de la 0.66.133 sau mai vechi, salvează separat conținutul dorit din Secure Vault înainte de actualizare. Începând cu 0.66.134, conținutul vechi rămâne criptat pe dispozitiv, fără acces din aplicație.

## 0.66.138 · Android ARM64 · 6738 · Test

- În apelurile video de grup, cadrele întârziate nu mai readuc imaginea după oprirea camerei.
- Dacă apare o eroare la captură, aplicația elimină ultima imagine și semnalează oprirea camerei celorlalți participanți.
- Dacă semnalul de oprire se pierde, aplicația retransmite starea camerei la următoarele semnale periodice de prezență, fără pachete suplimentare.
- La reluarea recepției locale după repornire, mesajele din jurnalul criptat păstrează ora primei sosiri.
- Mesajele SimpleX recuperate după repornire păstrează și ele ora primei sosiri, când aceasta există în jurnal.
- În Aspect, animațiile fundalurilor ascunse se opresc și după redimensionarea ferestrei, fără să fie nevoie de derulare.
- Dacă treci de la 0.66.133 sau mai vechi, salvează separat conținutul dorit din Secure Vault înainte de actualizare. Începând cu 0.66.134, conținutul vechi rămâne criptat pe dispozitiv, fără acces din aplicație.

## 0.66.137 · Android ARM64 · 6737 · Test

- În apelurile de grup, trimiterea cadrelor audio și video este gestionată separat pentru fiecare participant. Un participant lent nu mai blochează expedierea către ceilalți.
- După o eroare temporară la pornire, serviciul Android poate reîncerca de până la patru ori inițializarea recepției în fundal. Restricțiile Android rămân valabile.
- La reîncercarea salvării în aceeași sesiune, mesajele păstrează ora primei recepții și nu înlocuiesc în listă previzualizarea unui mesaj mai nou.
- Alertele de grup pentru mențiuni verifică numele întreg, inclusiv în fundal.
- Codul QR multipart se oprește când aplicația intră în pauză și reia afișarea la revenire.
- Fundalurile animate din Aspect se opresc când ies din zona vizibilă.
- Dacă treci de la 0.66.133 sau mai vechi, salvează separat conținutul dorit din Secure Vault înainte de actualizare. Începând cu 0.66.134, conținutul vechi rămâne criptat pe dispozitiv, fără acces din aplicație.

## 0.66.136 · Android ARM64 · 6736 · Test

- Alege dintre 60 de caricaturi originale animate, câte 12 pentru filme, seriale, anime, jocuri și desene animate. Ține apăsat pentru previzualizare și mărește cu două degete. Personajul ales apare primul, cu bifă.
- Galeria se adaptează ecranelor înguste. Animațiile se opresc în afara zonei vizibile și respectă reducerea mișcării. Versiunile mai vechi pot afișa o imagine statică.
- Grupurile au 12 embleme animate distincte. Fotografiile existente se păstrează.
- În Aspect găsești separat limba, tema, culoarea de accent și cele 22 de fundaluri simple, animate sau super animate.
- Adăugarea contactelor are o interfață nouă pentru codul QR, scanare și linkuri. Evenimentele întârziate ale scanerului închis sunt ignorate.
- Previzualizările video automate se amână cât timp chatul este acoperit sau aplicația este inactivă.
- Dacă treci de la 0.66.133 sau mai vechi, salvează separat conținutul dorit din Secure Vault înainte de actualizare. Începând cu 0.66.134, conținutul vechi rămâne criptat pe dispozitiv, fără acces din aplicație.

## 0.66.135 · Android ARM64 · 6735 · Test

- Profilul are 48 de personaje originale animate. Atinge poza pentru a o mări. În Aspect găsești zece fundaluri noi, dintre care șase animate.
- Administratorul poate alege o fotografie sau una dintre cele 12 embleme animate pentru grup. Actualizați aplicația pe dispozitivele tuturor membrilor pentru afișarea pozei de grup.
- Creionul pentru o conversație nouă este în dreapta jos. Grupurile au căutarea și apelurile aliniate ca în chatul individual. Istoricul din chat indică tipul apelurilor noi, inclusiv al celor anulate.
- Playerul ține cont de barele Android. Previzualizările păstrează titlul disponibil când miniatura nu se încarcă și permit reîncercarea. Platformele externe pot limita accesul.
- Secțiunea de emoji 18+ a fost eliminată. Rămân 192 de emoji.
- Dacă treci de la 0.66.133 sau mai vechi, salvează separat conținutul dorit din Secure Vault înainte de actualizare. Începând cu 0.66.134, conținutul vechi rămâne criptat pe dispozitiv, fără acces din aplicație.

## 0.66.134 · Android ARM64 · 6734 · Test

- **Înainte de actualizare**, salvează separat ce dorești să păstrezi din Secure Vault. Accesul la seif, importuri, conversații ascunse și înregistrări private este eliminat. Datele vechi rămân criptate pe telefon, fără acces din aplicație.
- Paleta de mesaje și reacții include 216 emoji animate, cu secțiunile Flirt 18+, Obraznice și România. Pentru reacțiile noi se recomandă actualizarea ambilor participanți.
- Căutarea conversațiilor se deschide din antet. Am actualizat filtrele apelurilor și acțiunile de căutare, fixare și arhivare din chat. La atingerea unui mesaj trimis apar separat starea livrării și opțiunea de retragere, când este disponibilă.
- Am remediat trunchierea adreselor miniaturilor și reîncercarea după o imagine invalidă. Playerul include Înapoi și Pagină video, cu redare încorporată pentru linkuri compatibile YouTube, TikTok, Instagram și Facebook. Platformele pot limita redarea, sunetul și previzualizările.
- La atingerea unui clip, Messenger contactează direct platforma, care poate vedea IP-ul. Confirmarea pentru miniaturi și verificările pentru destinații suspecte și Maximum Privacy rămân separate.

## 0.66.133 · Android ARM64 · 6733 · Test

- Setările includ acces rapid la profil, confidențialitate și aspect. Opțiunile de comunicare și de sistem sunt grupate separat.
- În Setări → Notificări poți activa bulele de chat și le poți permite în Android. Disponibilitatea depinde de telefon și de permisiunile pentru notificări.
- Bula permite deschiderea conversației și, când sesiunea și permisiunile o permit, previzualizarea ultimului mesaj și un răspuns scurt. Blocarea aplicației și notificările private ascund conținutul și răspunsul rapid.
- Tabul Apeluri folosește tema și navigarea comună. Antetul conversației este mai compact. Am simplificat căutarea, profilul contactului și selectarea profilului de securitate.
- Am corectat aplicarea protecției ecranului la afișarea codului de recuperare și gestionarea verificărilor întârziate la activarea copiilor de siguranță.

## 0.66.132 · Android ARM64 · 6732 · Test

- Tabul Apeluri are căutare, filtre în meniu și un buton pentru apel nou. Înregistrările private se accesează din setările de confidențialitate, cu autentificare.
- Conversațiile individuale au buton pentru apel video. Camera destinatarului rămâne oprită până când o activează.
- Monitorul de securitate afișează mai compact verificările și rutele relevante. Am eliminat textul despre activarea apelurilor WebRTC din antetul conversației.
- Activarea copiilor de siguranță afișează progresul și erorile. Configurarea întreruptă poate fi reluată cu același cod de recuperare.
- Apelurile de grup țin cont de refuzul unui invitat chiar dacă pierderea conexiunii este procesată prima.
- Anularea inițiatorului rămâne valabilă când o invitație întârziată sosește după reconectare.
- La o eroare de deschidere a mesajelor salvate, Messenger poate continua cu următorul lot și programează o reîncercare după 15 secunde pentru fiecare mesaj afectat, cât timp serviciul este autorizat și disponibil.
- În fundal, înregistrările de apel rămân pentru prim-plan fără să blocheze recuperarea mesajelor persistente din spatele lor.
- Când Tor nu este disponibil, temporizatorul SimpleX respectă pauza dintre reîncercări. Schimbarea rețelei poate declanșa în continuare o verificare.

## 0.66.131 · Android ARM64 · 6731 · Test

- Dacă ecranul se blochează între două loturi, Messenger poate continua prelucrarea mesajelor salvate în coada criptată cât timp serviciul de fundal este activ și autorizat.
- La apelurile de grup, deconectarea unui invitat care a refuzat deja apelul nu mai împiedică primirea invitației de către ceilalți. Refuzul se aplică doar invitației respective.

## 0.66.130 · Android ARM64 · 6730 · Test

- SimpleX acordă mai mult timp răspunsului pentru rețeaua curentă și eliberează verificarea când ruta se schimbă.
- În apelurile de grup, un refuz primit înaintea invitației se aplică numai participantului și invitației corespunzătoare.
- Dacă salvarea unui lot eșuează repetat, aplicația poate procesa următoarele mesaje fără să confirme lotul amânat.
- Recuperarea cozii mixte ia în calcul primul mesaj disponibil, inclusiv când un mesaj anterior este încă în procesare.
- După confirmarea unui lot, pauza programată până la următorul scade de la 1.500 la 40 ms. Erorile de rescriere păstrează o pauză mai lungă.

## 0.66.129 · Android ARM64 · 6729 · Test

- La apelurile de grup, refuzul unui invitat nu mai închide invitația celorlalți. Anularea inițiatorului rămâne valabilă.
- Android citește coada în loturi de maximum 1 MiB de conținut și compactează fișierul în flux. Dacă fișierul temporar este blocat, poate folosi o cale temporară alternativă în același director privat.
- SimpleX limitează așteptarea semnalărilor de rețea la 1,5 secunde. Redeschiderea necesită în continuare oprirea efectivă a motorului.
- Schimbările rapide de validare sunt grupate în fundal. Motorul oprit nu pornește automat pe o rută nevalidată. O rută necunoscută nu mai anulează un rezultat explicit negativ.

## 0.66.128 · Android ARM64 · 6728 · Test

- După confirmarea stării offline de către motorul SimpleX, Messenger suspendă verificările periodice pe rețele fără internet validat. La validare, aplicația verifică imediat mesajele în așteptare.
- Dacă salvarea unui mesaj din coada Android eșuează repetat, aplicația poate reîncerca o dată după cinci minute de activitate a sistemului, cât timp procesul rămâne disponibil. Mesajul rămâne criptat în coadă până la confirmarea procesării.

## 0.66.127 · Android ARM64 · 6727

- Coada Android păstrează o copie privată a fragmentului incomplet înainte de trunchiere. Dacă rescrierea e blocată, permite adăugări limitate și livrează în ordine mesajele cu confirmare de la începutul cozii.
- După o eroare la salvarea conversației, Messenger poate recupera contorul de necitite din istoricul local la repornire, fără să anuleze o citire deja salvată.
- Dezactivarea SimpleX folosește un marcaj de rezervă dacă preferința principală nu poate fi modificată. Dacă stocarea refuză toate scrierile, verifică setarea după repornire.
- În apelurile individuale, durata și detectarea întreruperilor folosesc un ceas monoton. Apelantul respinge răspunsurile primite după termen.
- Motorul SimpleX evită semnalările offline repetate între rețele nevalidate. Descrierea modului Echilibrat explică situația în care telefonul se încarcă.

## 0.66.126 · Android ARM64 · 6726

- Confirmările de livrare și citire sunt salvate înainte de actualizarea cozii. Aplicația reîncearcă salvarea contorului de necitite după erori temporare.
- La dezactivarea SimpleX, motorul primește comanda de oprire chiar dacă scrierea preferinței eșuează.
- Coada locală păstrează separat porțiunea deteriorată și poate livra înregistrările valide precedente. Compactarea amânată nu blochează mesajele cu confirmare internă.
- Apelurile individuale verifică data invitației și folosesc timpul rămas pentru sonerie. Ofertele vechi fără dată sunt respinse.
- În fundal, schimbările rapide de rețea sunt verificate în loturi. Secure Vault explică diferențele dintre istoricul individual și apelurile de grup.

## 0.66.125 · Android ARM64 · 6725

- Istoricul apelurilor exclude conversațiile ascunse, inclusiv la reapelare. Alertele de apel maschează numele și când notificările obișnuite afișează contactele.
- Apelurile individuale verifică termenul și la acceptare, chiar dacă temporizatorul întârzie.
- Mesajele locale primite direct folosesc coada criptată Android. După o eroare prelungită, rezervarea se eliberează pentru următoarea atașare. Dacă istoricul s-a salvat, reîncercarea confirmării interne nu repetă procesarea în aceeași serie.
- O activare SimpleX întârziată respectă dezactivarea ulterioară. Schimbările rapide de rețea nu mai forțează retrimiterea confirmărilor la fiecare eveniment.
- La recrearea serviciului, Android reverifică recepția în fundal și când motorul radio este deja pornit.

## 0.66.124 · Android ARM64 · 6724

- Mesajele locale blocate de o eroare temporară de salvare sunt reîncercate automat, cu intervale progresive și fără confirmare înainte de salvare.
- Dezactivarea SimpleX are un termen de așteptare. Repornirea așteaptă eliberarea instanței precedente.
- Apelurile de grup țin cont de anulările primite în timpul altui apel și verifică expirarea la acceptare. O invitație eligibilă poate primi alertă la minimizare pentru timpul rămas.
- Invitațiile individuale cu ceasul înainte cu mai mult de 45 de secunde sunt ignorate.
- Cu retransmiterea oprită, radiourile locale se suspendă după o perioadă de grație în fundal, protejând apelurile și transferurile active. SimpleX ține cont și de termenul confirmărilor destinatarului.

## 0.66.123 · Android ARM64 · 6723

- Confirmările locale de salvare și citire sunt păstrate pe disc până la procesare și pot fi preluate în fundal. Acceptarea la releu rămâne distinctă de livrare.
- Pornirea SimpleX are termen de așteptare și o singură inițializare în curs. Reluarea inboxului de către serviciul autorizat este separată de ecranul permisiunilor.
- Invitațiile locale expiră după timpul rămas. Apelurile de grup ignoră invitațiile anulate de inițiator și pot primi semnalizarea pe Wi-Fi compatibil în fundal.
- Mai puține verificări între cererile de confirmare și verificări țintite pentru contacte cu stare veche. Serviciul de retransmitere respectă dezactivarea opțiunii.
- Notificările locale de grup verifică rolurile, restricțiile temporare și generația membrilor înainte de afișare.

## 0.66.122 · Android ARM64 · 6722

- La repornirea serviciului Android, Messenger poate relua procesarea mesajelor cu identitatea locală salvată și permisiunile existente. Descoperirea locală oprită rămâne oprită.
- Verificările SimpleX au limite de timp la schimbarea rețelei. Revenirea în aplicație ține cont de rotația verificărilor pentru liste mari de contacte.
- O invitație locală întârziată sau anulată nu mai pornește o nouă sonerie. După închiderea unui apel pe ecranul blocat se anulează verificările periodice.
- Verificări mai rare ale inboxului inactiv în fundal. Evenimentele noi continuă să declanșeze sincronizarea.

## 0.66.121 · Android ARM64 · 6721

- Recuperarea mai rapidă a paginilor restante în fundal, cu limită de lucru între verificările periodice.
- Reluarea sincronizării după o cerere blocată a listei de contacte SimpleX.
- Mai puține reconectări la revenirea în aplicație și verificări mai rare pe rețele nevalidate. Expedițiile în pauză nu mai declanșează interogări individuale de stare.

## 0.66.120 · Android ARM64 · 6720

- Dacă toate abonamentele SimpleX ale contactului sunt suspendate, telefonul poate solicita prin legătura locală autorizată mesajul lipsă, inclusiv cu internet activ.
- Recepția prin evenimente se reia automat după o eroare, cu încercări distanțate. Verificarea abonamentelor acordă prioritate mesajelor în așteptare și păstrează rotația pentru restul contactelor.
- Mesajele în pauză, cele cu retrimitere manuală și atașamentele lipsă nu mai accelerează singure verificările periodice.
- În apelurile de grup, pierderea prelungită a unui participant nu mai închide automat apelul pentru ceilalți participanți conectați.

## 0.66.119 · Android ARM64 · 6719

- Monitorul de securitate se deschide prin comanda de accesibilitate în conversații și grupuri. Meniurile, taburile și selectoarele anunță fiecare etichetă o singură dată.
- Panourile au o comandă de închidere în română și engleză. Atingerea spațiului liber din interior nu declanșează o acțiune.
- Citatele și atașamentele pot fi derulate când tastatura lasă puțin spațiu. Eliminarea unui atașament are o zonă tactilă de 48 × 48 dp.
- Butonul pentru recentrarea hărții rămâne accesibil în modul peisaj.

## 0.66.118 · Android ARM64 · 6718

- Meniurile mesajelor și conversațiilor folosesc același stil pentru pictograme, selecție și acțiuni de ștergere.
- Dialogurile înguste așază acțiunile vertical când textul mărit are nevoie de mai mult loc.
- Monitorul de securitate, filtrele de reacții și radarul au selectoare uniforme. Contrastul comenzilor pentru fișiere și linkuri se adaptează accentului ales.
- Panourile de atașamente, Setări, Secure Vault și Meshtastic au fost rafinate. Comenzile de zoom sunt separate de scara și atribuirea hărții.

## 0.66.117 · Android ARM64 · 6717

- **Messenger Signature** aduce o bară de navigare cu patru destinații, contrast adaptat accentului și suprafețe mai întunecate în AMOLED.
- Butoanele, selectoarele și panourile folosesc aceleași proporții și reacții la apăsare. Avertismentele lungi pot fi derulate cu tastatura deschisă.
- Conversațiile au separatoare discrete, un antet adaptabil și comenzi de scriere mai ușor de atins. Monitorul de securitate păstrează verificările existente și separă culorile de stare de accentul personalizat.
- Setările grupează aspectul și securitatea, apoi conversațiile, apelurile și notificările. Copiile de siguranță și opțiunile avansate rămân în secțiunea Sistem.
- Actualizare din Setări → Avansate → Actualizări și informații → Verifică acum. Identificatorul Android, baza de date și protocoalele rămân neschimbate.
- Rămâne o versiune de test. Capturile sunt realizate cu date sintetice în Flutter. Testarea pe dispozitive fizice, cu TalkBack și la 60–120 Hz rămâne necesară.

## 0.66.116 · Android ARM64 · 6716

- **Înainte de actualizare**, salvează separat ce vrei să păstrezi din Decoy PIN. Profilul alternativ și serviciul său de fundal au fost eliminate. Datele lui rămân criptate, fără acces din noua interfață. Secure Vault și conversațiile ascunse rămân disponibile.
- Înregistrarea apelurilor de grup pornește numai la apăsarea butonului de către gazdă, după acordul tuturor. Înregistrările existente păstrează perioada de retenție.
- SimpleX rămâne ruta principală. Rezerva Nostr configurată explicit se reia pe același dispozitiv pentru contacte verificate. Maximum Privacy blochează ruta directă. Releul poate vedea IP-ul și metadatele.
- Verificările SimpleX se răresc în repaus când lipsesc evenimentele native. Detaliile livrării apar la atingerea mesajului sau în Informații.
- Setări separate pentru apeluri și notificări. Rețelele, bateria și actualizările se găsesc în Avansate.

## 0.66.115 · Android ARM64 · 6715

- SimpleX rămâne ruta principală prin internet. Nostr este o rezervă opțională pentru texte individuale între contacte verificate. Configurați același releu WSS și verificați reciproc cheile publice. Configurarea trebuie refăcută după repornire. Releul poate vedea IP-ul și metadatele. Maximum Privacy blochează ruta directă Nostr.
- Verificările Nostr se răresc în repaus. Serviciul de recepție poate relua activitatea după repornirea telefonului, în limitele Android. Confirmarea de livrare necesită salvarea mesajului de către destinatar.
- Am eliminat SDK-ul Session și am păstrat Bramble, Tor, Wi-Fi, Bluetooth și LoRa. Integrarea Briar rămâne experimentală.
- Am îmbunătățit recuperarea confirmărilor XFTP și verificările locale la exportul atașamentelor.

## 0.66.114 · Android ARM64 · 6714

- Secure Vault permite importul și previzualizarea de fotografii, videoclipuri și documente de până la 20 MiB. Conversațiile existente se pot ascunde și reafișa. Burner Rooms acceptă și grupuri.
- Decoy PIN oferă un profil SimpleX separat cu grupuri, notificări opționale și apeluri audio și video individuale sau în grupuri de 2–4 membri. Apelurile au reconectare și Imagine în imagine. Pentru a transmite video cu ecranul blocat activează explicit opțiunea în apel.
- Maximum Privacy adaugă rute Onion pentru text și suport experimental pentru punți obfs4, WebTunnel și Snowflake. Consultă [ghidul Tor](https://github.com/lwxifer10000/Messenger-/blob/v0.66.114/docs/ULTRA_TOR.md) înainte de activare.

**Versiune de test.** Profilul alternativ folosește criptarea SimpleX. Apelurile directe pot dezvălui adresa IP inclusiv membrilor grupului care nu răspund. Android poate suspenda activitatea în fundal. Apelurile pe dispozitive fizice și conectivitatea Tor reală necesită validare. Nu folosi această versiune pentru conversații sensibile.

## 0.66.113 · Android ARM64 · 6713

- **Tor nativ pe Android ARM64**, fără aplicație Tor separată. Din scutul conversației sau din Setări → Confidențialitate, selectează Maximum Privacy, activează SimpleX prin Tor și aplică profilul tuturor conversațiilor. SimpleX necesită activare separată și o rută asociată.
- **Rutare experimentală.** Messenger verifică circuitul și configurația proxy înainte de pornirea SimpleX. Când Tor nu este disponibil, mesajele fără rută permisă rămân în coadă. La reconectare, expedierea lor poate fi reluată automat.
- Maximum Privacy păstrează implicit mesageria locală. Rutele locale directe rămân permise. Apelurile, transferurile XFTP noi și actualizările automate rămân suspendate. Verificarea manuală a actualizărilor nu trece prin Tor.

Versiune de test. Tor nu garantează anonimatul. Circuitul Tor și schimbarea rețelei pe dispozitive fizice necesită validare. Nu folosi această versiune pentru conversații sensibile.

## 0.66.112 · Android ARM64 · 6712

- **Security Status Monitor Premium.** Atinge scutul din antetul conversației pentru a vedea verificarea identității, sesiunea Signal, starea Triple Ratchet și dovada folosirii unei prechei postcuantice de unică folosință. În grup sunt evaluate doar sesiunile acestui telefon cu fiecare membru.
- **Transport și confidențialitate.** Panoul separă disponibilitatea rutelor de confirmările de livrare. Atinge un rând pentru explicații în română sau engleză.
- **Trei profiluri pentru toate conversațiile de pe telefon.** Balanced rămâne implicit. Performance încearcă întâi conexiunea locală directă pentru mesajele text eligibile. Maximum Privacy permite doar mesagerie locală directă. Poți previzualiza efectele înainte de aplicare, inclusiv din Setări → Confidențialitate.

**Important pentru Maximum Privacy.** Tor nu este integrat. Acest profil suspendă SimpleX, XFTP, apelurile și actualizările automate. Mesajele fără o rută permisă așteaptă. Trecerea la alt profil poate relua trimiterea lor. Alertele rămân private, iar vizibilitatea, confirmările de citire și previzualizările automate rămân oprite. Poți verifica manual actualizările.

Versiune de test. Profilurile nu garantează anonimatul. Nu folosi această versiune pentru conversații sensibile.

## 0.66.111 · Android ARM64 · 6711

- **Administrarea grupului.** Atinge numele grupului, apoi meniul unui membru. Administratorul poate atribui roluri, adăuga și elimina membri, interzice accesul și stabili cine poate scrie. Moderatorii pot propune acțiuni în limitele permisiunilor primite.
- **Restricții temporare.** Un membru restricționat poate citi, dar nu poate publica, reacționa sau participa la apeluri. Duratele pornesc de la 5 minute și ajung la 30 de zile. Administratorul poate ridica restricția mai devreme.
- **Moderarea mesajelor.** Ține apăsat un mesaj text pentru a-l edita sau ascunde, dacă ai permisiunea. Autorul inițial rămâne identificat, iar intervenția este atribuită separat. Ascunderea nu șterge copiile deja făcute.
- **Transferul administrării.** Alege „Transferă administrarea” din meniul unui membru eligibil. Acesta acceptă explicit în profilul grupului. După renunțarea administratorului anterior, activarea succesorului așteaptă confirmările celorlalte dispozitive.
- **Restaurarea permisiunilor.** După importul unei copii, grupul rămâne temporar în modul de citire. În profilul grupului poți relua verificarea drepturilor și a restricțiilor.

**Funcții experimentale. Actualizați toate telefoanele din grup.** Versiunile anterioare pot ignora restricțiile. Dacă un dispozitiv se pierde în timpul transferului, grupul poate rămâne fără administrator activ. Recuperarea administratorului sau confirmarea schimbării sale cere răspunsuri concordante de la toți ceilalți membri, minimum doi. În grupurile cu două persoane, cu liste diferite sau cu toate dispozitivele restaurate simultan, verificarea poate rămâne blocată. Nu folosiți această versiune de test pentru conversații sensibile.

## 0.66.110 · Android ARM64 · 6710

- **Apeluri de grup experimentale.** În antetul grupului, alege audio sau video, apoi Wi-Fi local sau Internet. Pot participa 3–4 persoane. Pentru internet, fiecare pereche are nevoie de contacte acceptate, asociere SimpleX și WebRTC permis. Conexiunile directe pot dezvălui adresa IP participanților.
- **Participanți și reconectare.** Într-un apel cu trei persoane, inițiatorul poate propune a patra persoană. Ceilalți aprobă înainte de invitație. Messenger încearcă să refacă legăturile WebRTC întrerupte, păstrând starea microfonului și a camerei. Picture-in-Picture se activează manual pe telefoanele compatibile.
- **Înregistrări de grup.** Inițiatorul poate salva local o înregistrare criptată numai după acordul tuturor. Oricine poate retrage acordul. În fila Apeluri, lacătul deschide arhiva după autentificare. Păstrarea implicită este de 7 zile, cu alternative de 1, 14 sau 30 de zile.
- **Apeluri recente.** Fila Apeluri oferă filtre și reapelare pentru apelurile individuale noi. Radarul rămâne în Contacte.
- **Mesagerie și restaurare.** Messenger reia procesarea mesajelor SimpleX după erori temporare, verifică salvarea înainte de recuperarea confirmărilor și retrage asocierile vechi la restaurarea unei copii.

## 0.66.109 · Android ARM64 · 6709

- **Bluetooth și Wi-Fi local.** Dacă se pierd atât confirmarea transmisiei directe, cât și confirmarea salvării, Messenger poate cere din nou dovada salvării textului pe dispozitivul destinatarului. Citirea rămâne o confirmare separată.
- **SimpleX.** Un mesaj nou care trebuie procesat din nou după o eroare locală își păstrează propriul termen de reîncercare. Dacă salvarea unei confirmări eșuează, coada criptată poate relua operațiunea.
- **Linkuri.** Înainte de deschidere, Messenger poate avertiza asupra conexiunilor HTTP, adreselor internaționalizate, domeniilor înșelătoare, caracterelor ascunse și unor extensii duble. Verificarea se face local și nu garantează siguranța destinației.

## 0.66.108 · Android ARM64 · 6708

- Dacă prima confirmare Bluetooth se pierde, expeditorul cere o nouă confirmare pentru același mesaj. Destinatarul o trimite doar dacă mesajul este salvat. Bifele de citire rămân separate.
- Messenger verifică abonamentele de recepție SimpleX, limitează reconectările și continuă citirea celorlalte cozi dacă una nu răspunde.
- Mesajele text SimpleX păstrate temporar în baza criptată pot fi salvate din nou după repornire. Pentru o trimitere acceptată de releu, dar absentă la destinatar, o cerere autentificată poate recupera textul cu același identificator.
- Diagnosticare conexiuni arată abonamentele verificate și restricțiile Android detectate. Poți copia voluntar un raport cu contoare și stări, fără identificatori sau conținut.

## 0.66.107 · Android ARM64 · 6707

- Antetul fiecărui chat individual acceptat grupează cele trei simboluri. Verdele indică o confirmare locală, griul o dovadă încă indisponibilă, iar portocaliul o identitate neverificată sau absența datelor SPQR dintr-un mesaj observat. Roșul indică un conflict de identitate.
- În grupuri, scutul și cheia devin verzi independent, fiecare doar dacă toate sesiunile locale cu membrii îndeplinesc condiția respectivă.
- Lista de conversații nu mai afișează aceste simboluri pe avatar sau lângă nume și nu mai solicită verificări de sesiune. Bifele de livrare și citire rămân neschimbate.

## 0.66.106 · Android ARM64 · 6706

- Setările au un profil cu acces direct la codul QR și trei secțiuni. [Inventarul complet](docs/SETARI-0.66.106.md) arată unde se află fiecare comandă.
- În conversație, lângă nume apar independent bifa de identitate, scutul Triple Ratchet și cheia postcuantică de unică folosință. Sub nume rămâne starea conexiunii.
- O verificare lipsă, necunoscută sau în conflict nu mai apare drept confirmată în detaliile contactului.
- Comanda Înapoi închide mai întâi dialogul deschis deasupra setărilor. Modul de energie se schimbă în interfață după salvarea pe Android. Descoperirea automată a stației recitește starea radio.
- Am păstrat identificatorul aplicației, cheile preferințelor, schema bazei de date și formatul copiilor de siguranță.

## 0.66.105 · Android ARM64 · 6705

[Reconectare, apeluri și copii de siguranță](VERSIUNE-0.66.105.md). Versiunile anterioare sunt descrise în [README](README.md).
