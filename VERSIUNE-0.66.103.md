# Messenger 0.66.103 · build 6703

**Versiune de test pentru Android 12+ ARM64.** Aplicația este construită din surse cu Gradle. Pachetul public 0.66.102 a servit la comparație.

[Descarcă APK-ul semnat](https://raw.githubusercontent.com/lwxifer10000/Messenger-/downloads/0.66.103/Messenger-v0.66.103-arm64-v8a.apk) · [Surse](https://raw.githubusercontent.com/lwxifer10000/Messenger-/downloads/0.66.103/Messenger-0.66.103-surse.zip) · [SHA-256](https://raw.githubusercontent.com/lwxifer10000/Messenger-/downloads/0.66.103/SHA256SUMS-0.66.103.txt)

**Actualizare din aplicație** — deschide **Setări → Actualizări → Verifică acum** și confirmă instalarea în Android. Păstrează o copie de siguranță criptată. Dacă folosești o versiune anterioară 0.66.77, salvează separat ciornele și copiile SMS/MMS private înainte de migrare, deoarece vor fi eliminate.

## Ce se schimbă

- La deschiderea unui istoric lung, Android trimite către Flutter cel mult 128 de mesaje criptate pe cerere. Există și o limită de 1 MiB înainte de Base64, cu o excepție pentru un singur mesaj vechi mai mare. Citirea se oprește dacă următoarea pagină este invalidă. Mesajele cu aceeași oră își păstrează ordinea.
- Am inclus corecțiile locale din auditul 0.66.102 pentru ordinea salvărilor și ștergerilor, confirmările întârziate, consimțământul pentru confirmări, validarea opțiunilor de apel restaurate, verificarea cadrelor media și memoria cache a actualizărilor.
- Am corectat configurarea ARM64 pentru Flutter, JNI și Opus și am reactivat testele JVM pentru Release. Am actualizat Guava la 33.7.2-android și JSON-java la 20260719 în testele JVM.
- Dacă accesul la Bluetooth, Wi-Fi Direct, microfon sau notificări este retras în timpul utilizării, operațiile afectate se pot opri controlat. Un refuz la pornirea unei operații GATT închide sesiunea de radio pentru a evita așteptarea unui răspuns imposibil.
- Motorul local reînnoiește permisiunea de a ține procesorul activ numai cât timp rulează și profilul de energie o cere. Fără reînnoire, blocarea continuă expiră după 90 de secunde.
- Schema bazei, identificatorul aplicației și cheia de semnare rămân aceleași. Mesageria prin internet continuă să folosească SimpleX. Aplicația nu cere permisiuni suplimentare.

## Verificarea pachetului

| Proprietate | Valoare |
|---|---|
| Fișier | Messenger-v0.66.103-arm64-v8a.apk |
| Dimensiune | 87.239.959 octeți |
| SHA-256 APK | `ef22acb90501162f1c53b512ecfb4616c27fd81f19a3071679ea99069792c4a3` |
| Pachet | `org.meshchat.messenger` |
| Versiune anterioară verificată | 0.66.102, cod 6702 |
| Semnatar | Messenger Local Test, APK Signature Scheme v3 |
| SHA-256 certificat | `9fec8def5509917e6a1abb0a018e56691df9f3e034ae832ffd2204306fb532d6` |

Pentru verificarea independentă folosește un APK 0.66.102 cunoscut ca autentic, cu Android Build Tools 36 în PATH. Rulează din rădăcina surselor.

```sh
python3 -B tool/verify_signed_update.py Messenger-v0.66.102-arm64-v8a.apk Messenger-v0.66.103-arm64-v8a.apk
```

**Înainte de instalare**, păstrează o copie de siguranță criptată. Pentru prima probă folosește un profil de test. Dacă Android refuză actualizarea, păstrează instalarea existentă. Dezinstalarea poate șterge datele și cheile. Compatibilitatea certificatului și creșterea codului au fost verificate pe fișiere. Instalarea și păstrarea datelor pe telefon rămân de validat.

Vezi [matricea testelor](TEST_MATRIX.md), [constatările](AUDIT_FINDINGS.md) și [riscurile de securitate](SECURITY_REPORT.md). Varianta Debug folosește semnarea de depanare și nu este destinată actualizării instalării existente.
