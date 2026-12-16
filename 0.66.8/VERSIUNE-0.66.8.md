# Messenger 0.66.8 · Mai multe fotografii într-un MMS

[APK Android de test](https://raw.githubusercontent.com/lwxifer10000/Messenger-/downloads/0.66.8/Messenger-v0.66.8.apk) · [Sume SHA-256](https://raw.githubusercontent.com/lwxifer10000/Messenger-/downloads/0.66.8/SHA256SUMS-0.66.8.txt) · [Cod sursă](https://github.com/lwxifer10000/Messenger-/tree/v0.66.8)

> **Testează pe un telefon secundar.** Suportul MMS este experimental. Dacă depinzi de MMS sau de RCS, păstrează aplicația implicită actuală. Mesajele incompatibile sau anumite atașamente se pot pierde. Fă o copie de siguranță înainte de instalare.

<p>
<img src="https://raw.githubusercontent.com/lwxifer10000/Messenger-/v0.66.8/test/goldens/messenger-mms-album-dark.png" width="270" alt="MMS nou cu două fotografii, în tema închisă">
<img src="https://raw.githubusercontent.com/lwxifer10000/Messenger-/v0.66.8/test/goldens/messenger-mms-gallery-light.png" width="270" alt="Galeria unui MMS primit și opțiunea de salvare, în tema deschisă">
</p>

## Cum trimiți mai multe fotografii

1. Deschide **Mesaje SMS → MMS → MMS nou**. Introdu un singur număr sau alege un contact și verifică ce cartelă este selectată. Ai nevoie de Messenger ca aplicație SMS implicită și de un operator care mai oferă MMS.
2. Apasă **Alege o fotografie**, apoi **Adaugă o fotografie** pentru fiecare imagine suplimentară. Poți trimite maximum cinci fotografii și un text opțional de până la 1.000 de caractere.
3. Apasă o miniatură ca să vezi imaginea aleasă. Chenarul colorat indică selecția. **Schimbă fotografia** și **Elimină fotografia** se aplică doar imaginii selectate și lasă fișierul original intact.
4. Apasă **Verifică MMS-ul**. Verifică numărul, cartela, textul și fiecare fotografie. **Trimite MMS** trimite albumul într-un singur mesaj. Dacă anulezi confirmarea, revii în editor cu selecția păstrată.

**Limita cartelei se aplică întregului MMS.** Messenger folosește limita comunicată de Android, până la 1 MiB. Dacă limita lipsește, folosește 300 KiB. Rezervă 4 KiB pentru text și antete. Dimensiunea afișată lângă miniaturi reprezintă suma fotografiilor comprimate. Operatorul poate aplica o limită mai mică.

Aplicația pregătește copii JPEG fără metadatele EXIF de localizare. Dacă albumul este prea mare, micșorează fotografiile mari, păstrând imaginile mici când încap. Schimbarea cartelei recalculează spațiul disponibil. Dacă fotografiile nu încap, trimiterea rămâne blocată până elimini o imagine sau alegi o cartelă compatibilă. Nu se trimit automat MMS-uri suplimentare.

## Cum vezi și salvezi fotografiile primite

Descarcă mesajul numai dacă recunoști expeditorul și ai încredere în serverul indicat. În istoricul MMS, apasă **Fotografii** sau **Vezi fotografia**. Folosește **Anterior** și **Următor** ca să răsfoiești albumul. Poți mări fotografia cu două degete. Aplicația citește câte o fotografie la cerere.

**Salvează o copie** deschide selectorul Android pentru fotografia afișată. Alege locul de salvare. Nu este necesară o permisiune generală pentru fișiere. O fotografie primită poate conține datele originale de localizare. Copia salvată separat rămâne pe telefon și după ștergerea mesajului.

Istoricul MMS rămâne în spațiul privat al aplicației, separat de istoricul SMS al telefonului și de copiile de siguranță Messenger. Ștergerea unui MMS elimină toate fotografiile acestui mesaj din istoric. Dezinstalarea șterge istoricul local. Actualizarea păstrează datele existente din 0.66.7. Nu se pot recupera fotografii pe care versiunea veche nu le-a salvat.

## Compatibilitate

- La primire sunt acceptate text simplu UTF-8 și fotografii JPEG sau PNG. Aplicația poate analiza până la 32 de părți în total, incluzând textul și prezentarea. Fiecare imagine trebuie să aibă cel mult 4.096 pixeli pe latură și cel mult 8 megapixeli. O parte din conținut se poate pierde dacă formatul este incompatibil.
- Descărcarea rămâne manuală. Pot exista costuri pentru mesaje și date, inclusiv în roaming. MMS nu are criptare de la un capăt la altul. Verifică serviciul MMS și configurația APN cu operatorul.
- Funcțiile nu necesită Google Play Services sau Firebase. RCS rămâne indisponibil. Accesul la [înregistrarea IMS pentru RCS](https://source.android.com/docs/core/connect/ims-single-registration) necesită privilegii de sistem și certificarea operatorului.
- Vezi [activarea SMS și revenirea la aplicația anterioară](https://github.com/lwxifer10000/Messenger-/blob/v0.66.3/VERSIUNE-0.66.3.md) și [primirea MMS](https://github.com/lwxifer10000/Messenger-/blob/v0.66.7/VERSIUNE-0.66.7.md).

## Verificări

Am folosit date și cartele simulate. Am verificat formatul a 16 mesaje cu cititorul MMS din Android, inclusiv ordinea imaginilor din albume. Testul SQLite verifică accesul la mesajele vechi, anularea unei salvări incomplete și ștergerea fotografiilor suplimentare. Nu s-au trimis mesaje reale. Trimiterea, primirea, Dual SIM și selectorul de fișiere trebuie verificate pe dispozitive fizice.

APK-ul Android are codul 6608 și folosește aceeași cheie de test ca 0.66.7. Codul Kotlin, Java și Flutter este recompilat. Pachetul păstrează resurse și biblioteci precompilate din Ripplo 0.64.0. Compilarea integrală prin Gradle rămâne de verificat. Vezi [metoda de compilare](https://github.com/lwxifer10000/Messenger-/blob/v0.66.8/VERSIUNE-0.64.5.md).
