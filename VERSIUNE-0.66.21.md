# Messenger 0.66.21 · Pauză în timpul încărcării video

[APK Android de test](https://raw.githubusercontent.com/lwxifer10000/Messenger-/downloads/0.66.21/Messenger-v0.66.21.apk) · [Sume SHA-256](https://raw.githubusercontent.com/lwxifer10000/Messenger-/downloads/0.66.21/SHA256SUMS-0.66.21.txt) · [Cod sursă](https://github.com/lwxifer10000/Messenger-/tree/v0.66.21)

## Ce se întâmplă după derulare

Când derulezi înapoi cu bara de jos, poți pune pauză chiar dacă videoclipul încă se încarcă. Dacă treci în altă aplicație în timpul încărcării, Messenger așteaptă să revii înainte să reia redarea. Dacă ai pus pauză manual, clipul rămâne pe pauză.

Când ai cerut redarea, dar poziția clipului nu avansează, Messenger verifică progresul o dată pe secundă.

- După aproximativ **2 secunde**, apare un indicator de încărcare în centrul ecranului. Dispare când redarea avansează sau când pui pauză.
- După aproximativ **8 secunde**, poți [reîncerca de la poziția aleasă sau reda clipul de la început](VERSIUNE-0.66.20.md). Dacă poziția este deja la început, apare doar **Reîncearcă**.

## Verificări și instalare

Au trecut 773 de teste Flutter, dintre care 58 pentru playerul video, și 134 de teste JVM. Testele Flutter folosesc un player simulat. În două verificări suplimentare, FFmpeg a decodat imaginea și sunetul de la secunda 5 pentru un MP4 vertical și un WebM orizontal. Redarea pe un telefon Android rămâne de verificat.

APK-ul Android are codul 6621 și aceeași cheie de test ca 0.66.20. Fă o copie de siguranță înainte de actualizare. Dezinstalarea șterge datele locale.

Actualizarea nu adaugă permisiuni sau servicii Google. Codul Kotlin, Java și Flutter este recompilat. Pachetul păstrează resurse și biblioteci precompilate din Ripplo 0.64.0. Compilarea integrală prin Gradle rămâne de verificat. Vezi [metoda de compilare](https://github.com/lwxifer10000/Messenger-/blob/v0.66.21/VERSIUNE-0.64.5.md).
