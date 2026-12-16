# Messenger 0.66.15 · Derularea videoclipurilor

[APK Android de test](https://raw.githubusercontent.com/lwxifer10000/Messenger-/downloads/0.66.15/Messenger-v0.66.15.apk) · [Sume SHA-256](https://raw.githubusercontent.com/lwxifer10000/Messenger-/downloads/0.66.15/SHA256SUMS-0.66.15.txt) · [Cod sursă](https://github.com/lwxifer10000/Messenger-/tree/v0.66.15)

## Cum revezi un fragment

Atinge momentul dorit pe bara de jos sau trage cursorul spre stânga. Cât timp îl tragi, vezi timpul selectat. Când ridici degetul, playerul reia redarea de acolo, inclusiv după ce videoclipul a ajuns la final.

Dacă ai pus pauză manual, poți alege un alt moment fără să pornească sunetul. Atinge imaginea pentru a continua.

Același player se deschide din conversație, din galeria contactului și din documentele video. Dacă derulezi rapid de mai multe ori, playerul așteaptă confirmarea deplasării în curs și folosește ultima poziție aleasă.

## Verificări și instalare

În testele pentru 0.66.14, un clip de 20 de secunde rămânea oprit după ce reveneai de la final la secunda 5. Am reprodus problema atât prin atingerea barei, cât și prin tragerea cursorului. În 0.66.15 ambele gesturi reiau redarea din secunda 5.

Am verificat și răspunsurile întârziate, comenzile rapide, pauza manuală, închiderea playerului și trecerea în fundal în timpul derulării. Testele folosesc un player simulat.

Într-o verificare suplimentară am folosit două clipuri de test cu sunet, un MP4 vertical și un WebM orizontal. Am transmis poziția cerută de aplicație către FFmpeg, care a decodat o secundă de imagine și sunet începând de la secunda 5. Redarea și sunetul pe un telefon Android rămân de verificat.

APK-ul Android are codul 6615 și aceeași cheie de test ca 0.66.14. Fă o copie de siguranță înainte de actualizare. Dezinstalarea șterge datele locale.

Actualizarea nu adaugă permisiuni sau servicii Google. Codul Kotlin, Java și Flutter este recompilat. Pachetul păstrează resurse și biblioteci precompilate din Ripplo 0.64.0. Compilarea integrală prin Gradle rămâne de verificat. Vezi [metoda de compilare](https://github.com/lwxifer10000/Messenger-/blob/v0.66.15/VERSIUNE-0.64.5.md).
