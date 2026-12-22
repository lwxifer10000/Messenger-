# SimpleX prin Tor în Maximum Privacy

Implementare experimentală după 0.66.112. Actualizarea codului păstrează profilul local existent. Nu activează automat conexiuni externe.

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
- Apelurile și transferurile XFTP noi rămân suspendate în Maximum Privacy. Nu sunt implementate aici servicii onion proprii, bridges, trafic de acoperire sau un VPN. Operatorul poate observa folosirea Tor, iar releele pot observa metadate. Aplicațiile externe, legăturile locale și actualizările manuale nu sunt tunelate de acest mecanism.

## Compilare și reproducere

Comanda existentă `bash tool/simplex/android.sh` include `tool/simplex/tor.sh`. Acesta verifică SHA-256 pentru AAR, arhiva de surse și libtor.so ARM64 din [Maven Central](https://repo.maven.apache.org/maven2/info/guardianproject/tor-android/0.4.9.18.1/). Clasele precompilate necesită Java 24. Folosim sursele Java din aceeași versiune, compilate pe JDK 21, fără GeoipUtils.kt. Licența upstream [Tor Android](https://github.com/guardianproject/tor-android/blob/master/LICENSE) este inclusă în assets. Verificatorul APK controlează și hash-ul bibliotecii Tor.

- `flutter test --no-pub test/tor_policy_test.dart test/security_profiles_test.dart test/session_key_badge_test.dart` verifică politica, persistența și interfața.
- `TEST_SIMPLEX_LIB=/cale/libsimplex.so TEST_SMP_FILE=/cale/smp.address flutter test --no-pub test/tor_native_test.dart` cere un server SMP de laborator și adresa sa pe 127.0.0.1. Folosește două instanțe Core, SimpleX nativ și un proxy SOCKS5 controlat care poate refuza sau transmite numai către acel releu. Simulează Android, starea circuitului și stratul Signal. Verifică lipsa livrării directe, recuperarea mesajului o singură dată, răspunsul și revenirea explicită la Balanced.
- Înaintea distribuției trebuie verificate APK-ul complet, inițializarea JNI, circuitul Tor real, rezoluția DNS și absența conexiunilor directe către SMP pe două telefoane Android/GrapheneOS. Include pierderea Wi-Fi, date mobile, oprirea serviciului, Doze, radio-only, relansarea procesului și dispariția proxy-ului. Nu considera un port deschis drept dovadă de livrare sau anonimat.
