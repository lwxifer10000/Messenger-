# Messenger 0.66.19 · Reîncearcă redarea video

[APK Android de test](https://raw.githubusercontent.com/lwxifer10000/Messenger-/downloads/0.66.19/Messenger-v0.66.19.apk) · [Sume SHA-256](https://raw.githubusercontent.com/lwxifer10000/Messenger-/downloads/0.66.19/SHA256SUMS-0.66.19.txt) · [Cod sursă](https://github.com/lwxifer10000/Messenger-/tree/v0.66.19)

## Cum reiei un clip blocat

Dacă playerul nu mai răspunde, apasă **Reîncearcă**. Messenger redeschide videoclipul în același ecran și încearcă să continue din ultimul loc ales pe bară. Dacă eroarea a apărut în timpul redării normale, folosește ultima poziție confirmată. Dacă ai pus pauză manual, atinge imaginea când vrei să continui.

<p>
<img src="docs/video-retry-ro.png" width="230" alt="Mesajul în română și butonul Reîncearcă">
<img src="docs/video-retry-en.png" width="230" alt="Mesajul în engleză și butonul Retry">
</p>

Butonul apare la o eroare de redare sau după 15 secunde fără răspuns la inițializarea playerului. Pentru derulare, citirea poziției, pauză și pornire, pragul este de 8 secunde. Reîncercarea se face la cerere. Poziția se păstrează doar cât timp ecranul rămâne deschis.

Un fișier deteriorat sau un format incompatibil cu telefonul poate da aceeași eroare la reîncercare. Dacă atașamentul lipsește, aplicația afișează mesajul de indisponibilitate.

## Verificări și instalare

Am simulat blocarea playerului, apăsări repetate, răspunsuri întârziate, pauza manuală și trecerea în fundal. Capturile sunt din testele Flutter. După o derulare blocată și o reîncercare, FFmpeg a decodat imaginea și sunetul de la secunda 5 cerută de player pentru un MP4 vertical și un WebM orizontal. Redarea pe un telefon Android rămâne de verificat.

APK-ul Android are codul 6619 și aceeași cheie de test ca 0.66.18. Fă o copie de siguranță înainte de actualizare. Dezinstalarea șterge datele locale.

Actualizarea nu adaugă permisiuni sau servicii Google. Codul Kotlin, Java și Flutter este recompilat. Pachetul păstrează resurse și biblioteci precompilate din Ripplo 0.64.0. Compilarea integrală prin Gradle rămâne de verificat. Vezi [metoda de compilare](https://github.com/lwxifer10000/Messenger-/blob/v0.66.19/VERSIUNE-0.64.5.md).
