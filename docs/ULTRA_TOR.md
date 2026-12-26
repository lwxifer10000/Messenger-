# SimpleX prin Tor în Maximum Privacy

Extensii experimentale după 0.66.113. Actualizarea codului păstrează profilul local existent. Nu activează automat conexiuni externe.

## Activare

1. Deschide scutul dintr-o conversație individuală sau de grup ori mergi în Setări → Confidențialitate.
2. Selectează Maximum Privacy, activează **SimpleX prin Tor** și aplică profilul tuturor conversațiilor. Schimbarea poate expedia mesaje din coadă. Încheie întâi apelurile și transferurile.
3. Dacă SimpleX era dezactivat, activează-l separat în setările de rețea și acceptă condițiile furnizorilor. Sunt necesare în continuare o asociere validă și o rută SimpleX către destinatar.
4. Verifică scutul și secțiunea Transport. „Proxy pregătit” indică o verificare recentă a circuitului local și a configurației clientului. Numărul de rute SMP disponibile și confirmarea salvării pe telefonul destinatarului sunt separate.

Cu opțiunea oprită, Maximum Privacy păstrează doar mesageria locală directă. Cu opțiunea pornită, o legătură locală permisă poate fi folosită și când Tor nu funcționează. Pentru a evita descoperirea și comunicarea locală, dezactivează și conexiunile din apropiere. Revenirea la Balanced sau Performance permite din nou accesul direct la serviciile activate anterior.

## Arhitectură și limite

- Android pornește serviciul neexportat Guardian Project Tor Android prin legarea la motorul Flutter. Nu necesită Orbot sau un port configurat manual. Canalul de control Tor este accesat prin socketul privat al aplicației. Serviciul nu pornește la simpla deschidere a monitorului.
- TorPlugin cere un port SOCKS dinamic și dezactivează tunelul HTTP. Citește starea circuitului și lista listenerelor prin controlul Tor. Acceptă un singur listener pe 127.0.0.1. Nu folosește un proxy implicit pe 9050. Listenerul local nu oferă izolare față de toate celelalte aplicații de pe telefon.
- MobileFallback oprește sesiunea anterioară înainte de comutare. SimplexChat citește configurația, aplică SOCKS obligatoriu și verifică rezultatul prin /network înainte de /_start. La pierderea confirmării circuitului, clientul este oprit până la reverificare. Verificările sunt periodice, cu întârziere progresivă la eșec. Indicatorul poate întârzia. Refuzul SOCKS nu autorizează o conexiune SMP directă.
- Identitatea Messenger, contactele, abonamentele, coada de expediere și confirmările rămân cele existente. Tor nu furnizează dovada de identitate sau criptarea Signal. Un mesaj depus anterior pe un releu nu poate fi retras prin schimbarea profilului.
- Apelurile și transferurile XFTP noi rămân suspendate în Maximum Privacy. Nu sunt implementate traficul de acoperire sau un VPN. Operatorul poate observa folosirea Tor, iar releele pot observa metadate. Aplicațiile externe, legăturile locale și actualizările manuale nu sunt tunelate de acest mecanism.

## Compilare și reproducere

Comanda existentă `bash tool/simplex/android.sh` include `tool/simplex/tor.sh`. Acesta verifică SHA-256 pentru AAR, arhiva de surse și libtor.so ARM64 din [Maven Central](https://repo.maven.apache.org/maven2/info/guardianproject/tor-android/0.4.9.18.1/). Clasele precompilate necesită Java 24. Folosim sursele Java din aceeași versiune, compilate pe JDK 21, fără GeoipUtils.kt. Licența upstream [Tor Android](https://github.com/guardianproject/tor-android/blob/master/LICENSE) este inclusă în assets. Verificatorul APK controlează și hash-ul bibliotecii Tor.

- `flutter test --no-pub test/tor_policy_test.dart test/security_profiles_test.dart test/session_key_badge_test.dart` verifică politica, persistența și interfața.
- `TEST_SIMPLEX_LIB=/cale/libsimplex.so TEST_SMP_FILE=/cale/smp.address flutter test --no-pub test/tor_native_test.dart` cere un server SMP de laborator și adresa sa pe 127.0.0.1. Folosește două instanțe Core, SimpleX nativ și un proxy SOCKS5 controlat care poate refuza sau transmite numai către acel releu. Simulează Android, starea circuitului și stratul Signal. Verifică lipsa livrării directe, recuperarea mesajului o singură dată, răspunsul și revenirea explicită la Balanced.
- Înaintea distribuției trebuie verificate APK-ul complet, inițializarea JNI, circuitul Tor real, rezoluția DNS și absența conexiunilor directe către SMP pe două telefoane Android/GrapheneOS. Include pierderea Wi-Fi, date mobile, oprirea serviciului, Doze, radio-only, relansarea procesului și dispariția proxy-ului. Nu considera un port deschis drept dovadă de livrare sau anonimat.

## Extensii experimentale după 0.66.113

În **Setări → Confidențialitate → Maximum Privacy**, selectează **SimpleX prin Tor**, apoi alege independent **Tor Onion P2P** și **Punți Tor automate**. Aplică profilul. Opțiunile sunt globale, inițial oprite. Pentru P2P activează opțiunea pe ambele telefoane. Pentru punți fiecare telefon își alege propriile opțiuni.

### Mesaje directe

Pe un circuit pregătit, aplicația leagă un serviciu onion v3 efemer de un port dinamic pe loopback. Cheia rămâne în Tor. Adresa temporară și un identificator aleatoriu separat pentru fiecare contact circulă în interiorul pachetelor Signal de text și de confirmare. Contactele pot corela adresa comună din aceeași sesiune. Nu publica adresele sau fișierele de configurare.

Primul schimb necesită o rută SimpleX asociată. După schimb, aplicația poate încerca textul prin SOCKS către numele onion fără a cere DNS pentru acesta. Confirmarea trebuie să corespundă identității și mesajului, după citirea înregistrării salvate. Lipsa confirmării permite reîncercarea prin SimpleX peste Tor cu același ID. Conexiunile locale permise rămân disponibile. Ruta Onion nu este independentă de activarea SimpleX. Nu transportă apeluri sau fișiere. Starea serviciului local nu garantează publicarea descriptorului sau accesibilitatea contactului.

### Punți

Cu punțile activate Tor folosește UseBridges și un singur client IPtProxy local. Sunt incluse lista publică [Orbot](https://github.com/guardianproject/orbot/blob/f7de56a76c579bafd2a38816f9b70c6a807f5512/app/src/main/assets/builtin-bridges.json) pentru obfs4, Snowflake și meek_lite. Interfața nu solicită adrese de server. WebTunnel rămâne disponibil pentru teste interne, fără o punte inclusă în aplicație.

Ordinea inițială este obfs4, Snowflake numai cu acord separat și la final meek_lite. Pentru meek_lite, IPtProxy folosește intrarea meek din lista Android. Serviciul HTTPS intermediar poate vedea IP-ul conexiunii. Snowflake este oprit implicit. Dezactivarea punților revocă și opțiunea Snowflake la aplicare. După cel puțin 90 de secunde fără circuit se încearcă alt transport. Între runde pauza crește de la 30 de secunde până la 8 minute. Doze și ritmul de verificare pot prelungi așteptarea. Se păstrează în memorie metoda funcțională pe tip de rețea, fără numele Wi-Fi. Eșecul inițializării nu dovedește cenzura. Nu se trece automat la Tor fără punte. Un voluntar Snowflake sau un serviciu STUN poate afla IP-ul. Punțile pot încetini conexiunea sau pot fi indisponibile.

### Reproducere și distribuție

- Rulează `bash tool/simplex/tor.sh` și apoi `python3 tool/simplex/check_tor_offline.py /usr/bin/tor android/app/tor-generated/assets/tor-bridges.json` pe Linux. Comenzile de control și cele trei configurații se testează cu rețeaua dezactivată și cu un exemplu WebTunnel rezervat.
- `flutter test test/tor_extensions_test.dart test/tor_policy_test.dart test/session_key_badge_test.dart` verifică rotația, limitele de protocol, politica și interfața. Testul nativ de mai sus include acum două instanțe Core, publicare onion simulată, SOCKS local, confirmare și revenire la SMP la refuz.
- [IPtProxy 5.10.0](https://github.com/tladesignz/IPtProxy/tree/5.10.0) include Lyrebird, Snowflake și WebTunnel. Licențele sunt incluse în android/app/src/main/assets. Verifică obligațiile de redistribuire, sursele corespunzătoare, actualitatea punților, semnătura și dimensiunea APK înainte de publicare. libgojni.so adaugă aproximativ 24 MiB necomprimați. Dacă APK depășește 100 MiB, mecanismul de oglindire prin Git trebuie adaptat.

### Recuperare și diagnosticare

O singură încercare Onion poate aștepta confirmarea unui contact. Mesajele suplimentare pot folosi SimpleX prin Tor. După o încercare fără confirmare, pauza pornește de la 10 secunde și se dublează până la 160 de secunde, cu încă 0–2 secunde aleatorii. O nouă ofertă autentificată resetează pauza. Repetarea aceleiași adrese și a aceluiași identificator nu o scurtează. Confirmările întârziate nu pot reseta pauza altei oferte.

Raportul local conține starea serviciului, tipul punții active și contoare agregate pentru încercări, confirmări, treceri către SMP și contacte în pauză. Nu include adrese onion, linii WebTunnel, identificatori de contacte sau conținut. Contoarele descriu sesiunea locală.

Maximum Privacy cere confirmare pentru linkurile din chat și previzualizările manuale. Un acord permite o conexiune externă care poate expune IP-ul. Verificarea locală a linkului nu stabilește reputația destinației.

### Probă Tor public cu meek_lite

În laborator, Tor 0.4.9.15 pe Linux a folosit Lyrebird, puntea meek inclusă în resursele Android și proxy-ul HTTPS al mediului. Inițializarea a ajuns la 100%, iar GETINFO status/circuit-established a întors 1. După repornire pe același director, un HEAD prin SOCKS cu rezolvarea numelui la Tor către serviciul Onion v3 anunțat de www.torproject.org a primit HTTP 200. A fost disponibilă o singură punte meek. În lipsa ei se poate prelungi așteptarea până la runda următoare.

Proxy-ul laboratorului nu se configurează pe telefon. Rămân de verificat pe Android pornirea IPtProxy, trecerea între rețele, publicarea și reluarea serviciilor Onion proprii și livrarea cu aplicația oficială Briar pe alt dispozitiv.
