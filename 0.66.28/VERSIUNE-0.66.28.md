# Messenger 0.66.28 · Funcționarea cu ecranul stins

[APK Android de test](https://raw.githubusercontent.com/lwxifer10000/Messenger-/downloads/0.66.28/Messenger-v0.66.28.apk) · [Sume SHA-256](https://raw.githubusercontent.com/lwxifer10000/Messenger-/downloads/0.66.28/SHA256SUMS-0.66.28.txt) · [Cod sursă](https://github.com/lwxifer10000/Messenger-/tree/v0.66.28)

## Alegerea modului de consum

Cu ecranul stins și telefonul pe baterie, modul ales în setări controlează cât de des se anunță telefonul prin Bluetooth LE și cât de des pornește căutarea automată Wi-Fi Direct.

| Mod | Anunțuri Bluetooth LE standard | Căutări automate Wi-Fi Direct |
| --- | --- | --- |
| Mereu activ | Frecvente | Ritm normal |
| Echilibrat | Frecvență medie | La cel puțin 3 minute distanță |
| Economic | Frecvență redusă | La cel puțin 10 minute distanță |

Sub 20% baterie, „Echilibrat” trece automat la „Economic”. Cu ecranul aprins sau la încărcare, restricțiile suplimentare din această versiune se dezactivează. Căutarea manuală, cererile directe ale altui telefon și reîncercările după erori au reguli separate. Dispozitivele noi pot fi descoperite mai târziu. Pentru descoperire rapidă, deschide Messenger sau alege „Mereu activ”.

## Ce se schimbă în fundal

- Fiecare conexiune așteaptă date noi sau închiderea legăturii. Dispare verificarea cozii goale în fiecare secundă. Mesajele scurte își păstrează prioritatea față de fragmentele mari.
- În cele două moduri de economisire, verificările periodice pe rețeaua locală se răresc de la 5 la 10 secunde. Testele de viteză cu 16 KiB de date suplimentare se suspendă. Aceste intervale nu se aplică trimiterii mesajelor.
- Conexiunea virtuală LoRa nu își mai trimite verificări locale. Messenger continuă să verifice stația Meshtastic și să proceseze alertele. La revenirea în aplicație, interfața cere starea actuală a stației.
- Messenger elimină periodic observațiile Bluetooth vechi din memorie. Lista persoanelor din apropiere întrerupe actualizarea când este acoperită. Cronometrul apelului rulează doar în timpul unui apel activ cu aplicația în prim-plan.
- În afara intervalului nocturn de actualizare a persoanelor, programatorul verifică ora locală la cel mult o oră sau la revenire, în loc de fiecare 15 secunde.

## Ce arată simularea

Într-o oră simulată, cu o verificare la fiecare 5 secunde, fără conexiune Wi-Fi Direct activă și fără solicitări manuale, testul a permis 20 de căutări în „Echilibrat” și 6 în „Economic”. Pe o conexiune LAN care răspunde imediat, programarea permite 360 de verificări periodice în loc de 720. Aceste valori descriu logica aplicației. Consumul real de baterie, utilizarea procesorului și memoria ocupată pe telefon rămân de măsurat.

Au trecut 813 teste Flutter și 166 de teste JVM. Analiza Dart nu a găsit probleme. Am verificat semnătura APK-ului, permisiunile și bibliotecile pentru armeabi-v7a, arm64-v8a și x86_64.

## Verificări pe telefon

1. Conectează stația Meshtastic și un al doilea telefon. Lasă active Wi-Fi, Bluetooth, serviciul Messenger și permisiunile necesare. Alege „Echilibrat” și stinge ecranul.
2. Trimite mesaje prin fiecare legătură de pe celălalt dispozitiv. Verifică notificările, istoricul și starea stației după deblocare. Repetă în „Economic”.
3. Compară versiunile în aceleași condiții de semnal, trafic și încărcare, pe intervale egale. Notează separat întârzierile și procentul de baterie consumat. Android poate suspenda serviciul sau întârzia căutările.

## Instalare

APK-ul Android are codul 6628 și aceeași cheie de test ca 0.66.27. Fă o copie de siguranță înainte de actualizare. Dezinstalarea șterge datele locale.

Actualizarea nu adaugă permisiuni sau servicii Google. Codul Kotlin, Java și Flutter este recompilat. Pachetul păstrează resurse și biblioteci precompilate din Ripplo 0.64.0. Compilarea integrală prin Gradle rămâne de verificat. Vezi [metoda de compilare](https://github.com/lwxifer10000/Messenger-/blob/v0.66.28/VERSIUNE-0.64.5.md).
