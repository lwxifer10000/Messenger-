# Messenger 0.66.22 · Derulare înapoi aproape de finalul clipului

[APK Android de test](https://raw.githubusercontent.com/lwxifer10000/Messenger-/downloads/0.66.22/Messenger-v0.66.22.apk) · [Sume SHA-256](https://raw.githubusercontent.com/lwxifer10000/Messenger-/downloads/0.66.22/SHA256SUMS-0.66.22.txt) · [Cod sursă](https://github.com/lwxifer10000/Messenger-/tree/v0.66.22)

## Ce am corectat

În 0.66.21, dacă derulai înapoi aproape de finalul unui videoclip, playerul putea să sară din nou la ultimul cadru și să se oprească. Am reprodus problema cu un clip de 20 de secunde. Am tras bara la secunda 5, iar semnalul întârziat de sfârșit a mutat-o la secunda 20.

În 0.66.22, playerul ignoră saltul automat la ultimul cadru atunci când semnalul ajunge în timpul derulării. Dacă alegi mai multe poziții rapid, redarea se reia de la ultima poziție aleasă. Dacă ai pus pauză manual, clipul rămâne pe pauză.

## Cum poți verifica pe telefon

1. Deschide în chat un videoclip trimis sau primit și lasă-l să ruleze până aproape de final.
2. Trage bara de jos înapoi până la secunda 5. Imaginea și sunetul ar trebui să continue de acolo, fără o apăsare suplimentară.
3. Repetă cu două sau trei derulări rapide. Verifică dacă redarea continuă de la ultima poziție aleasă.
4. Pune pauză și derulează din nou. Imaginea trebuie să rămână oprită până când apeși pe ea.

## Verificări și instalare

Au trecut 779 de teste Flutter, dintre care 64 pentru video, și 134 de teste JVM. Testele Flutter folosesc un player simulat. În două verificări suplimentare, FFmpeg a decodat imaginea și sunetul de la secunda 5 pentru un MP4 vertical și un WebM orizontal. Redarea pe un telefon Android rămâne de verificat.

APK-ul Android are codul 6622 și aceeași cheie de test ca 0.66.21. Fă o copie de siguranță înainte de actualizare. Dezinstalarea șterge datele locale.

Actualizarea nu adaugă permisiuni sau servicii Google. Codul Kotlin, Java și Flutter este recompilat. Pachetul păstrează resurse și biblioteci precompilate din Ripplo 0.64.0. Compilarea integrală prin Gradle rămâne de verificat. Vezi [metoda de compilare](https://github.com/lwxifer10000/Messenger-/blob/v0.66.22/VERSIUNE-0.64.5.md).
