# Messenger 0.66.13 · Videoclipuri din documente și din profil

[APK Android de test](https://raw.githubusercontent.com/lwxifer10000/Messenger-/downloads/0.66.13/Messenger-v0.66.13.apk) · [Sume SHA-256](https://raw.githubusercontent.com/lwxifer10000/Messenger-/downloads/0.66.13/SHA256SUMS-0.66.13.txt) · [Cod sursă](https://github.com/lwxifer10000/Messenger-/tree/v0.66.13)

## Redare sau salvare

Dacă ai trimis sau ai primit un videoclip ca document, apasă pe **▶** sau pe numele fișierului pentru a-l vedea pe tot ecranul. Pentru a salva o copie, apasă pe săgeata din dreapta. Documentele obișnuite își păstrează opțiunea de salvare.

În profilul contactului, apasă pe un clip din galerie. Poți deschide și videoclipurile din istoricul local dacă atașamentele mai sunt disponibile. Apasă **×** sau **Înapoi** pentru a reveni la galerie.

Atinge clipul pentru pauză și reluare. Derulează folosind bara de jos. Imaginea păstrează proporțiile originale. Când telefonul se rotește, redarea continuă din aceeași poziție.

<p>
<img src="https://raw.githubusercontent.com/lwxifer10000/Messenger-/v0.66.13/test/goldens/messenger-video-documents-dark.png" width="270" alt="Butoane separate pentru redare și salvare în tema întunecată">
<img src="https://raw.githubusercontent.com/lwxifer10000/Messenger-/v0.66.13/test/goldens/messenger-video-documents-light.png" width="270" alt="Documente video trimise și primite în tema luminoasă">
</p>

## Compatibilitate și verificări

Pentru documente, Messenger recunoaște extensiile MP4, M4V, MOV, MKV, WebM și 3GP. Redarea depinde de codecurile disponibile pe dispozitiv. Fișierul original rămâne disponibil pentru salvare chiar dacă playerul nu îl poate reda.

Capturile folosesc date fictive. Testele verifică citirea dintr-o bază de date criptată de test, afișarea, comenzile și ștergerea fișierului temporar, cu un player simulat. Am verificat separat un MP4 vertical cu H.264 și un WebM orizontal cu VP9. În testele din conversație și din profil, copiile temporare oferite playerului au fost identice cu originalele și au putut fi decodate cu FFmpeg. Decodarea pe telefon, sunetul și instalarea rămân de verificat.

APK-ul Android are codul 6613 și aceeași cheie de test ca 0.66.12. Fă o copie de siguranță înainte de actualizare. Dezinstalarea șterge datele locale.

Actualizarea nu adaugă permisiuni sau servicii Google. Codul Kotlin, Java și Flutter este recompilat. Pachetul păstrează resurse și biblioteci precompilate din Ripplo 0.64.0. Compilarea integrală prin Gradle rămâne de verificat. Vezi [metoda de compilare](https://github.com/lwxifer10000/Messenger-/blob/v0.66.13/VERSIUNE-0.64.5.md).
