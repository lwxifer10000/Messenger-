# Messenger 0.66.18 · Poziția videoclipului după derulare

[APK Android de test](https://raw.githubusercontent.com/lwxifer10000/Messenger-/downloads/0.66.18/Messenger-v0.66.18.apk) · [Sume SHA-256](https://raw.githubusercontent.com/lwxifer10000/Messenger-/downloads/0.66.18/SHA256SUMS-0.66.18.txt) · [Cod sursă](https://github.com/lwxifer10000/Messenger-/tree/v0.66.18)

## Cum revezi un fragment

Atinge bara de jos sau trage cursorul înapoi. În timpul derulării și pe pauză vezi poziția aleasă și durata totală deasupra barei. Eticheta folosește stilul miniaturilor din chat și dispare când redarea continuă.

Dacă videoclipul rula, redarea continuă de la poziția aleasă. Dacă ai pus pauză manual, atinge imaginea pentru a continua. Același player afișează videoclipurile trimise și primite.

## Ce s-a corectat

Într-un test pe 0.66.17 am derulat la secunda 5 a unui clip de 20 de secunde. Un răspuns întârziat despre poziția anterioară muta cursorul înapoi la final. La următoarea apăsare pe redare, playerul putea porni de la început. Acum aplicația ignoră răspunsurile rămase de dinaintea derulării sau a pauzei.

Dacă telefonul răspunde lent, playerul așteaptă înainte să ceară din nou poziția. Într-un test cu o întârziere de 550 de milisecunde, numărul de cereri a scăzut de la cinci la una. O nouă derulare permite citirea imediată a noii poziții.

## Verificări și instalare

Am testat cu un player simulat răspunsurile întârziate, comenzile rapide, întreruperea gestului, închiderea playerului și reluarea de la poziția aleasă. Am verificat afișajul pe verticală și orizontală. Pentru un MP4 și un WebM de test, FFmpeg a decodat imaginea și sunetul de la secunda 5 cerută de player. Redarea pe un telefon Android rămâne de verificat.

APK-ul Android are codul 6618 și aceeași cheie de test ca 0.66.17. Fă o copie de siguranță înainte de actualizare. Dezinstalarea șterge datele locale.

Actualizarea nu adaugă permisiuni sau servicii Google. Codul Kotlin, Java și Flutter este recompilat. Pachetul păstrează resurse și biblioteci precompilate din Ripplo 0.64.0. Compilarea integrală prin Gradle rămâne de verificat. Vezi [metoda de compilare](https://github.com/lwxifer10000/Messenger-/blob/v0.66.18/VERSIUNE-0.64.5.md).
