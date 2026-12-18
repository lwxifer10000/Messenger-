# Messenger 0.66.98 · Verificări și limite

Versiune Android de test, ARM64. Pachetul folosește identificatorul org.meshchat.messenger și codul de versiune 6698. Ghidul descrie [setările și limitele de utilizare](VERSIUNE-0.66.98.md).

## Rezultatele verificărilor locale

- Analiza Dart pentru lib și test a trecut. Au trecut 1.137 de teste Flutter și 46 de teste JVM, inclusiv cazurile Signal, modificarea unui backup, resetarea sesiunilor și regulile de restaurare.
- Verificările pentru WebRTC refuză configurarea directă și TURN fără TLS în modul strict. Alte teste acoperă refuzul încărcării unui clip extern, protecția notificărilor, accesul la galerie, blocarea imediată și mascarea adreselor.
- Manifestul are aceleași permisiuni ca în 0.66.97. Controlul pentru SMS, MMS, apeluri prin SIM și agendă a trecut și pe APK. Furnizorul camerei partajează doar fișiere individuale din directorul chat-camera.
- Semnătura APK v3 este validă. Am verificat arhiva ZIP, alinierea, certificatul și diferențele față de APK-ul 0.66.97.

### Testul fotografiilor

Am trimis prin sendAttachment două JPEG-uri sintetice care conțineau coordonate GPS și un model de telefon fictiv. Am verificat metadatele fotografiilor citite din baza destinatarilor simulați. În 0.66.97, ambele fotografii conțineau încă GPS și modelul.

| Scenariu | Intrare în octeți | Primit în octeți | GPS sau model în EXIF |
|---|---:|---:|---|
| Individual Q35 | 36 451 | 57 810 | absente |
| Individual Q98 | 292 820 | 90 271 | absente |
| Grup Q98 | 292 820 | 90 271 pentru fiecare din doi membri | absente |

Testul [media_roundtrip_test.dart](test/media_roundtrip_test.dart) parcurge filtrul de trimitere cu transport în memorie. Pentru o fotografie și un clip invalide, fără un codec de rezervă disponibil, testul confirmă că ambii utilizatori rămân fără atașament. Implementarea Android [PrivateMedia.kt](android/app/src/main/java/io/github/nahida4479/ripplo/bridge/PrivateMedia.kt) reconstruiește containerul MP4 din pistele audio și video, fără a copia locația din container. Pot exista metadate în fluxurile codate. Sunt necesare probe cu fișiere reale, inclusiv MOV, HEVC, rotație, captură, partajare Android, XFTP și anularea transferurilor mari.

## Originea pachetului

Am recompilat Dart cu Flutter 3.50.1 și codul propriu Java/Kotlin pentru classes6.dex. Manifestul și regulile camerei au fost reconstruite. Restul intrărilor, cu excepția semnăturii, coincid cu 0.66.97. APK-ul folosește biblioteci precompilate, inclusiv cele moștenite din Ripplo 0.64.0. [Inventarul CycloneDX](docs/Messenger-0.66.98.cdx.json) separă pachetele din pubspec.lock, declarațiile Gradle și fișierele DEX și SO observate în APK. Lista de compilare include și pachete de test. Bibliotecile din fișierele binare moștenite pot conține alte componente tranzitive.

| Element | SHA-256 |
|---|---|
| APK 0.66.98 | `941798aeeff0a03d785487fb9e86f2c8226cd1a1cf5503d026267793e71dd7b8` |
| APK de bază 0.66.97 | `744df68fbde34d5798eac060be6492bea589148bdd7dcb8adc304b73131992e2` |
| Certificat de test păstrat | `9fec8def5509917e6a1abb0a018e56691df9f3e034ae832ffd2204306fb532d6` |

### Compilare și recuperarea semnării

În două copii curate ale sursei, pe Linux cu JDK 21, Flutter 3.50.1 și Android SDK 36, rulează `bash tool/verify_android.sh`. În a doua copie poți transmite ca argument calea absolută a primului APK nesemnat pentru comparare. Folosește medii fără secrete de semnare. Scriptul verifică Gradle Wrapper, fixează distribuția prin SHA-256, impune pubspec.lock, verifică SimpleX și generează raportul dependențelor Android. Compară versiunile tranzitive rezolvate între compilări și verifică licențele înainte de o distribuție stabilă.

Aici am rulat verificările preliminare ale scriptului și generarea inventarului pe APK-ul semnat. Mediul nu dispune de SDK-ul Android complet. Reproducerea integrală din surse și identitatea binară a două compilări independente rămân neconfirmate.

Cheia existentă trebuie păstrată separat de sistemul de compilare. Pentru recuperare, operatorul păstrează o copie criptată offline cu parola stocată separat. Pe un sistem izolat restaurează copia, verifică amprenta certificatului din tabel, semnează un pachet de test și verifică instalarea peste o copie de test a versiunii precedente. Închide mediul temporar după probă. În caz de pierdere sau suspiciune de compromitere, suspendă publicarea și evaluează continuitatea semnării Android înainte de a schimba cheia. Nu am mutat cheia sau verificat restaurarea unei copii offline.

## Metadate și validări independente

Identificatorul local al motorului se regenerează la repornirea transportului. Destinația din antetul protocolului mesh compatibil rămâne derivată din cheia publică. Un releu poate corela în timp pachetele pentru aceeași destinație. Pentru reducerea expunerii, aplicația permite livrarea locală directă sau oprirea conexiunilor locale. Identificatorii temporari de destinație ar necesita negocierea versiunii între contacte, sincronizarea după perioade offline și verificarea rutării prin relee vechi. O asemenea schimbare de protocol necesită revizie independentă.

Mai sunt necesare teste pe două dispozitive pentru schimbarea rețelei cu TURN indisponibil, măsurarea anunțurilor în modul ascuns și în pauză, istoricul notificărilor și ceasurile asociate, curățarea cache-ului după oprire forțată, restaurarea pe alt telefon și refacerea sesiunilor. Nu s-au efectuat capturi de trafic sau un audit criptografic extern.
