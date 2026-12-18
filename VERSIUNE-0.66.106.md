# Messenger 0.66.106

Versiune de test pentru Android 12 sau mai nou, ARM64. Codul versiunii este 6706.

[Descarcă APK-ul semnat](https://raw.githubusercontent.com/lwxifer10000/Messenger-/downloads/0.66.106/Messenger-v0.66.106-arm64-v8a.apk) · [Surse](https://raw.githubusercontent.com/lwxifer10000/Messenger-/downloads/0.66.106/Messenger-0.66.106-surse.zip) · [SHA-256](https://raw.githubusercontent.com/lwxifer10000/Messenger-/downloads/0.66.106/SHA256SUMS-0.66.106.txt)

## Ce se schimbă

În conversațiile individuale, antetul rezervă al doilea rând conexiunii. Bifa, scutul și cheia au aceeași culoare, dimensiune și aliniere, în această ordine. Fiecare apare numai dacă există confirmarea corespunzătoare. Ține apăsat un simbol pentru explicație sau deschide detaliile contactului.

- Bifa indică o verificare locală prin QR, comparație manuală sau verificare de proximitate. O cerere în așteptare, o identitate în conflict sau o metodă necunoscută nu primește bifa.
- Scutul verde necesită dovada locală Triple Ratchet la trimitere și la primire. Cheia verde indică folosirea unei prechei postcuantice de unică folosință. Pentru grupuri contează toate sesiunile locale cu membrii curenți. Dispozitivul nu poate confirma sesiunile dintre celelalte persoane.

În [Setări](docs/SETARI-0.66.106.md), cardul de profil oferă acces direct la codul QR. **Personal** grupează securitatea, confidențialitatea apelurilor, notificările, conversațiile și aspectul. **Conexiuni** grupează rețeaua, Meshtastic și LoRa și consumul de energie. **Sistem** conține copiile de siguranță, restaurarea, actualizările, informațiile și opțiunile de dezvoltator, când acestea sunt activate.

O singură apăsare pe Înapoi închide doar dialogul de deasupra setărilor. Modul de energie se schimbă după salvarea pe Android. La modificarea descoperirii automate, pagina radio recitește starea stației.

## Instalare și verificări

Din 0.66.105, accesează **Setări → Actualizări → Verifică acum**. În 0.66.106, intră la **Setări → Sistem → Actualizări și informații**. Confirmă instalarea în Android fără a dezinstala versiunea existentă. Păstrează o copie criptată și codul de recuperare separat.

| Verificare | Rezultat |
|---|---|
| Pachet | `org.meshchat.messenger` · cod 6705 → 6706 · aceleași permisiuni |
| SHA-256 APK | `916988c7bd09ab24f5cdf3102b55cf8c8a90a970e37a2c6281bd4ca74471daf9` |
| SHA-256 certificat | `9fec8def5509917e6a1abb0a018e56691df9f3e034ae832ffd2204306fb532d6` · aceeași cheie de test |
| Flutter | Analiză fără probleme, formatare verificată, 1.217 teste trecute |
| Teste suplimentare | 26 de teste de rutare, traduceri și rezistență, 53 de probe de interfață, istoric și apeluri, 9 teste Python |
| Setări | 9 panouri uzuale la 320 de pixeli logici și 140% în română și engleză. 12 preferințe comparate după redeschiderea motorului. Temă, accent și limbă reîncărcate din preferințe simulate |
| Livrare simulată | 17 tranziții × 3 configurații × 20 de repetări. 1.020 de mesaje salvate, livrate și citite |
| SimpleX nativ pe Linux | Servere locale SMP și XFTP. După 20 de tranziții, 40 de mesaje unice cu 40 de confirmări de livrare și 40 de citire. Au trecut și probele offline, invitații și transfer de fișiere |
| WebRTC local | Fluxuri sintetice în ambele sensuri, 20 de înlocuiri ale conexiunii. Pauze măsurate între 221 și 630 ms pentru audio și între 405 și 808 ms pentru video |
| Comparație APK | La verificarea celor 16 fișiere DEX și biblioteci native, doar codul Flutter compilat (`libapp.so`) are altă amprentă față de 0.66.105 |
| Gradle | ARM64 fullRelease, Lint cu 0 erori, 62 de avertismente și 3 sugestii, aceleași totaluri ca la 0.66.105. 268 de teste JVM fără erori sau teste omise |
| GitHub Actions | [Compilare ARM64 și teste JVM reușite](https://github.com/lwxifer10000/Messenger-/actions/runs/50407387059) la d01f5d6, fără cheia de semnare |

## Limitele verificării

Versiunea păstrează schema datelor, identificatorul, mecanismul de actualizare și semnatarul. Semnarea are loc local. Cheia rămâne în afara GitHub Actions. Aceasta este în continuare o distribuție de test.

În mediul local nu a fost conectat un telefon Android. Pe două dispozitive, verifică instalarea peste 0.66.105, redeschiderea istoricului, mesajele și apelurile pe Wi-Fi și date mobile, Bluetooth, stația radio, biometria și o copie criptată în dosarul ales. Încearcă restaurarea pe un dispozitiv de test. Testele locale de rețea și preferințe nu măsoară comportamentul unui operator mobil sau al unui telefon blocat.
