# Rute alternative de test pentru Messenger Ultra

**Stadiu experimental, după 0.66.114.** Modulul Dart din aplicație folosește un conector Python opțional pe interfața locală. APK-ul 0.66.114 publicat anterior nu include acest cod. Conectorul și clienții externi nu sunt incluși în aplicație. Pentru laborator se pot folosi două calculatoare de încredere, câte unul pentru fiecare telefon. Mesageria existentă nu depinde de acest conector. Nu utiliza conturi personale sau date sensibile.

## Ce se transmite

- Doar text Messenger individual eligibil pentru retransmisie, inclusiv reacții text compatibile, și confirmări de primire. Limita la intrarea în conector este 14.000 de octeți pentru pachetul sigilat. Transporturile pot impune limite mai mici. Grupurile, apelurile, comenzile de administrare și fișierele nu sunt acceptate.
- Contactul trebuie să fie acceptat și verificat local. Este necesar ca SimpleX să fie activat pentru contact. Aplicația verifică identitatea și înainte de trimitere, și după deschiderea mesajului. Un cod de conector nu verifică identitatea unui contact.
- Pe Performance și Balanced rămâne prioritară politica existentă pentru ruta directă și SimpleX. Dacă acestea nu acceptă mesajul, se încearcă rutele configurate în ordinea Session, Briar, Nostr înainte de fallback-ul radio eligibil. Un mesaj deja în așteptare pe SimpleX rămâne sub controlul regulilor existente de verificare și reîncercare.
- Maximum Privacy, modul exclusiv radio, conversațiile ascunse și stocarea nesigură blochează aceste rute. Schimbarea profilului, ascunderea conversației, dezactivarea SimpleX sau închiderea aplicației invalidează configurarea. O cerere deja predată unui client extern poate continua.
- Aplicația păstrează originalul în coada persistentă până la confirmare. După o predare acceptată, intervalul de reîncercare începe la un minut, cu variație aleatorie, apoi crește până la aproximativ 32 de minute. Următoarea încercare alternativă începe cu următorul furnizor. Fiecare încercare independentă păstrează ID-ul logic. Destinatarul confirmă după citirea înapoi a mesajului salvat. Confirmarea este sigilată pentru contact și se întoarce prioritar pe aceeași rută. Dacă se întoarce prin SimpleX, ruta inițială poate rămâne necunoscută. O confirmare de citire este separată.
- Verificările de recepție folosesc ciclul existent de întreținere, la minimum 15 secunde în prim-plan și 60 de secunde în fundal. Eșecurile repetate măresc intervalul. Nu există un serviciu de fundal nou.

## Configurare de laborator

Folosește câte o instanță separată de conector pentru fiecare utilizator. Ai nevoie de Python 3.11+ cu SQLite, OpenSSL, SDK-ul Nostr pe o platformă compatibilă și de clienții doriți. Din rădăcina surselor, într-un mediu Python izolat, pe calculatorul propriu, execută

```sh
umask 077
python3 -m pip install -r tool/private_routes/requirements.txt
D=$(mktemp -d)
openssl req -x509 -newkey rsa:3072 -nodes -days 7 -subj /CN=localhost \
  -keyout "$D/key.pem" -out "$D/cert.pem"
```

Creează în directorul privat D câte un fișier JSON cu nume local simplu pentru fiecare contact. Păstrează numai secțiunile folosite. Exemplul conține valori demonstrative nevalide.

```json
{
  "session": {"store": "/cale/absoluta/s05/store", "peer": "05..."},
  "briar": {"contact": 42, "bearer": "token-local-briar"},
  "nostr": {"secret": "nsec...", "peer": "npub...", "relays": ["wss://relay.invalid"]}
}
```

- **Session** folosește [s05](https://github.com/z1d0v/s05/blob/main/docs/CLI.md), client neoficial experimental care folosește libsession. Este necesar un executabil s05 de încredere în PATH cu un profil separat, deblocat, și un contact acceptat. Folosește numai o identitate de test. Comanda read poate marca mesaje citite în s05, deci dezactivează confirmările sale de citire. Messenger nu interpretează această stare ca citire în conversație. Sunt verificate ID-ul de 66 de caractere, direcția și starea rezultatului. Rezultatele ambigue nu confirmă livrarea.
- **Briar** folosește [Briar Headless REST](https://code.briarproject.org/briar/briar/-/blob/master/briar-headless/README.md) pe 127.0.0.1 portul 7000. Verifică perechea înainte de configurare. Tokenul este pentru propriul proces Briar Headless și acordă acces la API-ul acestuia. Folosește un calculator de încredere, fără alte procese care pot ocupa portul. Aplicația Briar Android obișnuită nu expune automat acest API.
- **Nostr** folosește [rust-nostr](https://github.com/rust-nostr/nostr), [NIP-17](https://github.com/nostr-protocol/nips/blob/master/17.md), [NIP-44](https://github.com/nostr-protocol/nips/blob/master/44.md) și [NIP-59](https://github.com/nostr-protocol/nips/blob/master/59.md). Folosește chei de transport distincte pentru fiecare conversație și verifică reciproc cheile publice printr-un canal autentificat. Selectează 1–4 relee WSS autorizate, compatibile cu evenimente 1059. Nu sunt preconfigurate relee. Pentru un singur releu autorizat se poate adăuga opțiunea `"nip42": true` în obiectul nostr. Aceasta dezvăluie releului cheia publică dedicată conversației la autentificarea NIP-42. Opțiunea este oprită implicit. Se cere expirarea după șapte zile, fără garanția eliminării pe server.

Pornește conectorul cu `python3 tool/private_routes/companion.py "$D"`. În laborator, dacă rulează pe calculator, conectează un singur dispozitiv de test autorizat și rulează `adb reverse tcp:18754 tcp:18754`. Conectorul acceptă numai loopback cu TLS 1.3. Nu expune portul public. Folosește pe propriul telefon codul generat în fișierul .pair al contactului, în profilul contactului verificat → Rute alternative. Codul combină amprenta certificatului și un secret aleator, se schimbă la repornirea conectorului și nu trebuie trimis contactului sau stocat într-un clipboard sincronizat. Fiecare participant are propriul cod. Verifică denumirile rutelor configurate. Oprește legătura prin Deconectează și încheie tunelul cu `adb reverse --remove tcp:18754`.

## Limite și riscuri

Calculatorul vede destinațiile de transport, frecvența, dimensiunile, pachetele Messenger criptate și eventual adresa IP. Fișierele cu cheile externe și bazele SQLite ale conectorului sunt în afara Android Keystore și trebuie protejate local. Folosește un volum criptat. Conectorul păstrează temporar până la 512 pachete în așteptare per rută și contact. Păstrează pachetele criptate până la consum și amprentele pentru deduplicare timp de opt zile, cu eliminare la următoarea citire. Un pachet neacceptat este amânat. Ștergerea în Messenger nu retrage copiile din clienții terți.

Ultimele 128 de rezultate Session și 128 de evenimente Nostr sunt scanate la o citire. Răspunsul Briar este limitat la 4 MiB. Nu există încă recuperare completă paginată, sincronizare a tuturor releelor, retransmisie individuală pe fiecare releu sau pornire autonomă a clienților pe Android. Confirmarea de la un releu Nostr indică disponibilitatea acelei rute pentru predare. O conexiune la internet nu demonstrează livrarea. Mesajele destinatarilor offline timp îndelungat pot necesita revenirea rutei SimpleX. Identitățile externe și autorizarea releelor trebuie gestionate separat.

## Verificări reproductibile

```sh
export TZ=Europe/Warsaw
flutter analyze --no-pub
flutter test --no-pub -j 2
python3 -B tool/private_routes/test_companion.py
flutter test --no-pub tool/private_routes/paired_test.dart
```

Ultimul test are nevoie de portul local 18754 liber, Python, OpenSSL și nostr-sdk. Folosește două motoare Dart, un substitut de test pentru puntea Signal, un releu Nostr local SDK, chei de unică utilizare și adaptoare Session și Briar simulate. Numai testul folosește un releu WebSocket local fără TLS. Verifică separat pe telefoane reale cu libsignal, cu clienți reali și cu un releu WSS autorizat înaintea oricărei distribuiri.

## Dovezi locale pe ramura ultra/relay-adapters

- Analiza Flutter fără probleme. 1.336 de teste în suita completă cu fusul orar al proiectului. Prima rulare cu alt fus orar a avut diferențe vizuale. Lista de verificare a traducerilor a fost extinsă pentru noul mesaj. Referințele vizuale au rămas neschimbate.
- Testul suplimentar de întrerupere a găsit o modificare concurentă la închiderea socketurilor și o expirare de timp la erori de transport. După corectarea închiderii și a răspunsului de eroare, 38 de teste țintite au trecut, inclusiv trei repetări cu două motoare, întreruperi Session și Briar simulate și trecere la releul Nostr SDK local. S-a observat câte o singură copie în conversație, iar starea de livrare s-a schimbat după confirmare.
- Șapte teste Python au trecut, inclusiv două schimburi cu releu local, cu și fără NIP-42, verificare NIP-59, coadă după repornire și contractele simulate s05 și Briar.
- Compilare Flutter AOT release pentru Android ARM64, fișier app.so verificat ca ELF AArch64. Nu s-a asamblat APK-ul. Nu s-au testat clienți reali Session și Briar, WSS extern, instalarea pe Android, transporturile mobile sau comportamentul în Doze.
