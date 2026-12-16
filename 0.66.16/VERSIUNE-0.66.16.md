# Messenger 0.66.16 · Derulare la finalul videoclipului

[APK Android de test](https://raw.githubusercontent.com/lwxifer10000/Messenger-/downloads/0.66.16/Messenger-v0.66.16.apk) · [Sume SHA-256](https://raw.githubusercontent.com/lwxifer10000/Messenger-/downloads/0.66.16/SHA256SUMS-0.66.16.txt) · [Cod sursă](https://github.com/lwxifer10000/Messenger-/tree/v0.66.16)

## Cum revezi un fragment

Atinge bara de jos sau trage cursorul înapoi. Cât timp ții apăsat cursorul, redarea se oprește temporar și vezi poziția aleasă și durata totală a clipului. Când ridici degetul, redarea continuă de la poziția aleasă. Dacă ai pus pauză manual, clipul rămâne oprit până când atingi imaginea.

Poți reveni inclusiv la primul cadru. Schimbarea se aplică videoclipurilor primite și trimise, deschise din chat, din galeria contactului sau ca documente video.

## Ce s-a corectat

În 0.66.15, dacă derulai înapoi chiar când se termina videoclipul, o comandă întârziată putea readuce cursorul la final. Am reprodus problema cu un clip de 20 de secunde. Deși alegeam secunda 5, playerul revenea la secunda 20. Acum aplicația așteaptă să se încheie oprirea automată înainte să aplice poziția aleasă.

## Verificări și instalare

Testele folosesc un player simulat. Acoperă derularea prin atingere și tragere, oprirea întârziată, comenzile rapide, pauza manuală, închiderea playerului și trecerea în fundal.

Într-o verificare suplimentară am transmis către FFmpeg poziția cerută de player pentru un MP4 vertical și un WebM orizontal. În ambele cazuri, FFmpeg a decodat o secundă de imagine și sunet de la secunda 5. Redarea și sunetul pe un telefon Android rămân de verificat.

APK-ul Android are codul 6616 și aceeași cheie de test ca 0.66.15. Fă o copie de siguranță înainte de actualizare. Dezinstalarea șterge datele locale.

Actualizarea nu adaugă permisiuni sau servicii Google. Codul Kotlin, Java și Flutter este recompilat. Pachetul păstrează resurse și biblioteci precompilate din Ripplo 0.64.0. Compilarea integrală prin Gradle rămâne de verificat. Vezi [metoda de compilare](https://github.com/lwxifer10000/Messenger-/blob/v0.66.16/VERSIUNE-0.64.5.md).
