# Messenger 0.66.14 · Miniaturi video

[APK Android de test](https://raw.githubusercontent.com/lwxifer10000/Messenger-/downloads/0.66.14/Messenger-v0.66.14.apk) · [Sume SHA-256](https://raw.githubusercontent.com/lwxifer10000/Messenger-/downloads/0.66.14/SHA256SUMS-0.66.14.txt) · [Cod sursă](https://github.com/lwxifer10000/Messenger-/tree/v0.66.14)

În conversație și în galeria contactului poți vedea un cadru din clip și durata, atunci când Android le poate citi. Apasă pe miniatură pentru a vedea clipul pe tot ecranul. Previzualizarea poate decupa marginile pentru a încăpea în casetă. La redare vezi cadrul întreg.

Pentru videoclipurile trimise ca document, galeria arată numele fișierului. În conversație ai în continuare [acțiuni separate pentru redare și salvare](VERSIUNE-0.66.13.md).

<img src="https://raw.githubusercontent.com/lwxifer10000/Messenger-/v0.66.14/test/goldens/messenger-video-preview-dark.png" width="300" alt="Mesaje cu miniaturi de test, durată și buton de redare">

Captură dintr-un test Flutter cu date fictive și cadre simulate.

## Cum se generează miniaturile

Messenger solicită cadre pentru clipurile vizibile după oprirea derulării. Operațiile se execută pe rând. Pentru fișierele din istoric, aplicația poate citi și decripta întregul atașament ca să extragă un cadru. Android primește conținutul în memorie, fără să salveze o copie video suplimentară pentru miniatură. Aplicația păstrează în memorie până la 16 rezultate recente.

Dacă nu se poate obține o miniatură, pictograma de redare rămâne disponibilă. Pe Android 7.0 până la 8.0 inclusiv, aplicația omite previzualizarea clipurilor de peste 2 073 600 de pixeli pentru a limita consumul de memorie. Compatibilitatea cu formatele video depinde de telefon.

## Verificări și instalare

Testele Flutter folosesc un serviciu de previzualizare simulat. Testele JVM verifică citirea datelor și limitele de rezoluție. Într-un test separat, adaptorul Android a citit în ordine inversă blocurile unui MP4 vertical și ale unui WebM orizontal. Fișierele reconstruite au fost identice cu originalele, iar FFmpeg a decodat primul cadru din fiecare. Extragerea cadrelor prin Android, redarea și instalarea pe telefon fizic rămân de verificat.

APK-ul Android are codul 6614 și folosește aceeași cheie de test ca 0.66.13. Fă o copie de siguranță înainte de actualizare. Dezinstalarea șterge datele locale.

Actualizarea nu adaugă permisiuni sau servicii Google. Codul Kotlin, Java și Flutter este recompilat. Pachetul păstrează resurse și biblioteci precompilate din Ripplo 0.64.0. Compilarea integrală prin Gradle rămâne de verificat. Vezi [metoda de compilare](https://github.com/lwxifer10000/Messenger-/blob/v0.66.14/VERSIUNE-0.64.5.md).
