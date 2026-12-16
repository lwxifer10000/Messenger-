# Messenger 0.66.20 · Redare de la început după o eroare

[APK Android de test](https://raw.githubusercontent.com/lwxifer10000/Messenger-/downloads/0.66.20/Messenger-v0.66.20.apk) · [Sume SHA-256](https://raw.githubusercontent.com/lwxifer10000/Messenger-/downloads/0.66.20/SHA256SUMS-0.66.20.txt) · [Cod sursă](https://github.com/lwxifer10000/Messenger-/tree/v0.66.20)

## Ce poți face dacă derularea eșuează

Unele clipuri se pot reda de la primul cadru, dar telefonul nu poate sări direct la momentul ales. În 0.66.19, apăsarea repetată pe „Reîncearcă” solicita de fiecare dată aceeași poziție. Acum poți alege între două acțiuni direct în player.

- **Reîncearcă de la 0:05** redeschide clipul la secunda 5 în exemplul din captură. Timpul afișat depinde de poziția aleasă. Dacă ai pus pauză manual, clipul rămâne pe pauză.
- **Redă de la început** pornește clipul de la primul cadru fără să solicite derularea. Dacă între timp ai trecut în altă aplicație, redarea așteaptă să revii.

<p>
<img src="docs/video-restart-ro.png" width="230" alt="Playerul nu răspunde, cu opțiuni pentru reluare sau redare de la început">
<img src="docs/video-restart-en.png" width="230" alt="Eroare de redare și cele două opțiuni în engleză">
</p>

Dacă redarea a eșuat înainte să existe o poziție de reluat, apare doar **Reîncearcă**. Un format incompatibil cu telefonul sau un fișier deteriorat poate eșua și la redarea de la început.

## Fișiere temporare

Dacă scrierea pe disc se întrerupe, Messenger încearcă să șteargă imediat copia temporară incompletă a atașamentului decriptat. Am simulat o scriere parțială pentru audio și video și am verificat că un alt fișier din același director rămâne intact.

## Verificări și instalare

Testele Flutter folosesc un player simulat și includ refuzul repetat al derulării, răspunsurile întârziate, apăsarea dublă și revenirea din fundal. Capturile provin din teste. Cu un MP4 vertical și un WebM orizontal, FFmpeg a decodat imaginea și sunetul atât de la secunda 5, cât și de la început. Redarea pe un telefon Android rămâne de verificat.

APK-ul Android are codul 6620 și aceeași cheie de test ca 0.66.19. Fă o copie de siguranță înainte de actualizare. Dezinstalarea șterge datele locale.

Actualizarea nu adaugă permisiuni sau servicii Google. Codul Kotlin, Java și Flutter este recompilat. Pachetul păstrează resurse și biblioteci precompilate din Ripplo 0.64.0. Compilarea integrală prin Gradle rămâne de verificat. Vezi [metoda de compilare](https://github.com/lwxifer10000/Messenger-/blob/v0.66.20/VERSIUNE-0.64.5.md).
