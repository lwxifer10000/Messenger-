# Messenger 0.66.2 · Apel prin SIM și SMS pentru un mesaj în așteptare

[Descarcă APK-ul Android de test](https://raw.githubusercontent.com/lwxifer10000/Messenger-/downloads/0.66.2/Messenger-v0.66.2.apk) · [Sume SHA-256](https://raw.githubusercontent.com/lwxifer10000/Messenger-/downloads/0.66.2/SHA256SUMS-0.66.2.txt) · [Cod sursă](https://github.com/lwxifer10000/Messenger-/tree/v0.66.2)

Când nu mai ai internet și nu poți ajunge la un contact prin Bluetooth, Wi-Fi sau Meshtastic, poți continua prin rețeaua operatorului dacă telefonul are serviciu de voce sau SMS. Messenger îți pregătește apelul sau mesajul. Tu decizi în aplicația Android dacă suni sau trimiți.

<img src="test/goldens/messenger-sms-dark.png" width="320" alt="Exemplu cu date fictive. Verificarea numărului, a textului și a numărului estimat de segmente SMS">

## Cum asociezi un număr

1. Deschide o conversație individuală acceptată și apasă **SIM**.
2. Scrie numărul sau apasă **Alege din agendă**. Alege numărul dorit în selectorul Android. Dacă telefonul nu oferă acces la numărul ales, îl poți introduce manual.
3. Verifică numărul și apasă **Salvează**. Pentru a elimina asocierea, golește câmpul și salvează din nou.

Messenger solicită un singur număr ales prin selectorul Android. Nu cere permisiunea de a citi toată agenda. Numărul se păstrează în datele locale ale contactului și nu este transmis ca parte a profilului Messenger. Asocierea este făcută de tine. Verificarea criptografică a identității Messenger nu verifică proprietarul numărului.

## Cum folosești SMS pentru un mesaj nelivrat

1. Apasă **SMS** sub textul rămas în așteptare. Se afișează mesajul selectat, chiar dacă ai o altă ciornă în câmpul de scriere.
2. Verifică destinatarul, textul și estimarea numărului de segmente SMS, dacă Android o poate calcula. Un număr modificat aici se folosește doar la această încercare. Apasă **Anulează** pentru a reveni fără modificări.
3. Apasă **Pune pe pauză și deschide SMS**. Messenger salvează pauza înainte să deschidă editorul SMS. Dacă mesajul era deja în pauză, apasă **Deschide ca SMS**.
4. Verifică din nou conținutul și numărul în aplicația SMS. Alege cartela acolo, dacă telefonul oferă opțiunea. Trimiterea se face numai la comanda ta.

Dacă editorul nu pornește, Messenger restabilește starea anterioară a retrimiterii. După deschiderea editorului, mesajul original rămâne în pauză inclusiv dacă renunți la SMS. Messenger nu primește confirmarea trimiterii prin operator. Pentru a relua livrarea în Messenger, deschide **Mesaje în așteptare → Reia**. Destinatarul poate primi două copii dacă a primit deja primul mesaj și s-a pierdut confirmarea.

Opțiunea apare pentru textul propriu dintr-o conversație individuală. Nu copiază fișiere, miniaturi mesh, citatul unui răspuns sau conversații de grup. Verifică dacă textul conține date private sau coordonate înainte să deschizi aplicația SMS. Pentru o ciornă nouă, folosește **SIM → Copiază ciorna în SMS**.

## Apeluri

Dacă lipsește legătura directă necesară unui apel audio Messenger, aplicația îți propune să deschizi aplicația Telefon. Propunerea poate apărea și după pierderea conexiunii în timpul unui apel inițiat de tine, dacă ai conversația deschisă. Un apel refuzat, anulat sau rămas fără răspuns nu declanșează această propunere. Poți folosi și **SIM → Deschide apelarea**.

## Costuri și limite

- Apelurile prin operator și SMS-urile nu beneficiază de criptarea Messenger de la un capăt la altul. Aplicația Android aleasă primește numărul și, pentru SMS, textul în clar la deschiderea editorului.
- Diacriticele și emojiurile pot crește numărul de segmente SMS. Estimarea Android nu reprezintă un tarif garantat. Verifică abonamentul și costurile de roaming.
- Messenger nu preia rolul de aplicație SMS/MMS implicită în această versiune. Nu citește inboxul, nu trimite automat SMS-uri, nu alege SIM-ul și nu expediază mesaje în masă. [Comutarea între rutele Messenger](VERSIUNE-0.66.1.md) funcționează separat.

## Verificări și instalare

Testele folosesc o agendă simulată, un editor SMS simulat și contacte de probă. Nu s-au efectuat apeluri și nu s-au trimis SMS-uri reale. Compatibilitatea selectorului de contacte, a aplicațiilor Telefon și SMS și comportamentul Dual SIM trebuie verificate pe dispozitive fizice.

APK-ul Android are codul 6602 și aceeași cheie de test ca 0.66.1. Fă o copie de siguranță înainte de instalare. Codul Kotlin, Java și Flutter al aplicației este recompilat. Pachetul păstrează resurse și biblioteci precompilate din Ripplo 0.64.0. Compilarea integrală prin Gradle rămâne de verificat. Vezi [metoda de compilare](VERSIUNE-0.64.5.md).
