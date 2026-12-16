# Messenger 0.66.17 · Redarea video la revenirea în aplicație

[APK Android de test](https://raw.githubusercontent.com/lwxifer10000/Messenger-/downloads/0.66.17/Messenger-v0.66.17.apk) · [Sume SHA-256](https://raw.githubusercontent.com/lwxifer10000/Messenger-/downloads/0.66.17/SHA256SUMS-0.66.17.txt) · [Cod sursă](https://github.com/lwxifer10000/Messenger-/tree/v0.66.17)

## Ce se întâmplă când schimbi aplicația

Când Messenger pierde focalizarea, videoclipul se oprește temporar. Dacă redarea era în curs, continuă când revii la player. Dacă ai pus pauză manual, clipul așteaptă să atingi imaginea. Un videoclip ajuns la final rămâne acolo până alegi să îl revezi.

Dacă schimbi aplicația în timp ce alegi un moment pe bara de jos, playerul așteaptă atât confirmarea poziției, cât și revenirea în Messenger. Dacă închizi playerul între timp, comanda de reluare se anulează.

Aceleași reguli se aplică și când deschizi un videoclip mare sau când apeși pentru a revedea un clip de la început. În 0.66.16, terminarea încărcării sau a derulării la primul cadru putea porni sunetul în fundal. Am reprodus ambele cazuri cu un player simulat.

## Cum poți verifica pe telefon

1. Deschide un videoclip primit sau trimis și derulează spre secunda 5.
2. Schimbă imediat aplicația. Verifică dacă sunetul se oprește și dacă redarea continuă din poziția aleasă când revii la player.
3. Pune pauză manual, schimbă din nou aplicația și revino. Clipul trebuie să rămână oprit.
4. Lasă clipul să ajungă la final. Atinge bara de jos pentru a revedea un fragment sau imaginea pentru a porni de la început.

## Instalare și limite

APK-ul Android are codul 6617 și aceeași cheie de test ca 0.66.16. Fă o copie de siguranță înainte de actualizare. Dezinstalarea șterge datele locale.

Testele automate simulează playerul și schimbarea aplicației. Într-un test suplimentar am folosit două videoclipuri cu sunet, un MP4 vertical și un WebM orizontal. După revenirea în aplicație, FFmpeg a decodat o secundă de imagine și sunet din fiecare clip, de la secunda 5 cerută de player. Redarea și sunetul pe un telefon Android rămân de verificat.

Actualizarea nu adaugă permisiuni sau servicii Google. Codul Kotlin, Java și Flutter este recompilat. Pachetul păstrează resurse și biblioteci precompilate din Ripplo 0.64.0. Compilarea integrală prin Gradle rămâne de verificat. Vezi [metoda de compilare](https://github.com/lwxifer10000/Messenger-/blob/v0.66.17/VERSIUNE-0.64.5.md).
