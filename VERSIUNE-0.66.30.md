# Messenger 0.66.30 · Transferuri între Wi-Fi și Bluetooth

[APK Android de test](https://raw.githubusercontent.com/lwxifer10000/Messenger-/downloads/0.66.30/Messenger-v0.66.30.apk) · [Sume SHA-256](https://raw.githubusercontent.com/lwxifer10000/Messenger-/downloads/0.66.30/SHA256SUMS-0.66.30.txt) · [Cod sursă](https://github.com/lwxifer10000/Messenger-/tree/v0.66.30)

## Ce se schimbă în chat

Poți trimite o fotografie, un videoclip, un document sau un mesaj vocal și poți continua transferul când se schimbă conexiunea locală. Recomandăm 0.66.30 pe ambele telefoane.

| Situație | Ce face Messenger |
| --- | --- |
| Se pierde Wi-Fi și Bluetooth este disponibil | Messenger întreabă telefonul destinatarului ce fragmente a salvat și le trimite pe cele lipsă. Numărul fragmentelor păstrate apare în conversație. |
| Revine Wi-Fi | După stabilizarea legăturii, Messenger poate continua prin Wi-Fi. Folosește același fișier criptat și verifică din nou fragmentele disponibile. |
| Telefonul dispare din apropiere | Transferul direct rămâne în așteptare. La revenirea contactului, Messenger îl poate relua automat. Pauza aleasă manual rămâne activă. |
| Se pierde răspunsul în timpul schimbării conexiunii | Messenger cere o confirmare nouă pe ruta disponibilă. Un răspuns vechi nu poate confirma cererea nouă. |
| Un membru al grupului are o conexiune lentă | Ceilalți își pot salva copia fără să aștepte după acel membru. La reluare, Messenger ține cont de destinatarii care au confirmat deja salvarea. |

După ultimul fragment apare **„Se verifică salvarea”**. Messenger așteaptă confirmarea autentificată că telefonul destinatarului a salvat fișierul și mesajul în istoric. Aceasta nu înseamnă că persoana a deschis fișierul. Dacă telefonul raportează că îi lipsesc unele fragmente, Messenger mai încearcă o dată să le trimită în cadrul aceluiași transfer.

<img src="https://raw.githubusercontent.com/lwxifer10000/Messenger-/v0.66.30/docs/transfer-0.66.30.png" width="300" alt="Exemplu cu date simulate. Un document reluat prin Bluetooth așteaptă confirmarea salvării.">

## Compatibilitate și limite

- Fiecare fragment are până la 32 KiB. Pentru fiecare destinatar, Messenger trimite simultan până la patru fragmente prin Wi-Fi, două pe conexiunea Bluetooth L2CAP și unul prin Bluetooth LE standard.
- O trimitere directă nu trece automat la alte telefoane în lipsa legăturii cu destinatarul. Fișierele obișnuite nu se redirecționează pe Meshtastic, pe releele de text, prin SMS sau MMS. [Miniaturile pentru mesh](VERSIUNE-0.65.5.md) au un mecanism separat.
- Limita rămâne **20 MiB per atașament**. La primire, Messenger poate păstra până la 100 MiB de fragmente incomplete, timp de cel mult 24 de ore înainte de expirare. După expirare sau o eroare de integritate poate fi necesară retrimiterea întregului fișier.
- Pentru a evita încercările continue pe o legătură instabilă, Messenger permite cel mult patru schimbări de rută în etapa de transfer a fragmentelor, pentru fiecare destinatar și încercare. Dacă transferul nu se poate încheia, verifică **Mesaje în așteptare**.
- Păstrează originalul în Messenger până la confirmarea salvării. Vezi [recuperarea după repornire](VERSIUNE-0.66.27.md) și [alegerea conexiunii](VERSIUNE-0.66.29.md).

## Verificări automate

Au trecut 833 de teste Flutter, 177 de teste JVM și testul separat cu fișierul de 20 MiB. Analiza Dart nu a găsit probleme. Am verificat semnătura APK-ului, permisiunile și bibliotecile pentru armeabi-v7a, arm64-v8a și x86_64.


- Am simulat transferul a 20 MiB de date prin Wi-Fi local, Bluetooth LE, Wi-Fi Direct, Bluetooth L2CAP și din nou Wi-Fi local. Testul a verificat că toate cele 641 de fragmente au fost acceptate fără duplicate și că suma SHA-256 a copiei coincide cu cea a originalului. Poți reproduce simularea prin comanda `flutter test tool/transfer_stress_test.dart`.
- Într-un test separat, telefonul destinatarului a salvat două fragmente din nouă înainte să se piardă confirmările Wi-Fi. Messenger a trimis prin Bluetooth doar cele șapte fragmente rămase. Am repetat scenariul pentru document, fotografie, videoclip și mesaj vocal.
- Alte teste acoperă schimbarea legăturii în timpul confirmării, revenirea după întrerupere, datele întârziate și salvarea independentă într-un grup. Simulările folosesc date generate. Viteza, redarea clipurilor și comportamentul radio pe telefoane fizice rămân de verificat.

## Verificări pe telefoane

1. Cu Wi-Fi și Bluetooth active pe ambele telefoane, trimite un clip suficient de mare încât să poți opri Wi-Fi în timpul trimiterii.
2. Verifică dacă transferul continuă pe Bluetooth. Reactivează Wi-Fi, așteaptă stabilizarea conexiunii și redă clipul până la capăt pe telefonul destinatarului.
3. Repetă cu un document, de data aceasta oprind ambele conexiuni. Restabilește Bluetooth, compară sumele SHA-256 ale copiilor și verifică dacă documentul apare o singură dată în chat.
4. Într-un grup cu trei persoane, întrerupe legătura unui singur destinatar. Verifică dacă celălalt își poate salva copia și dacă după reconectare primește fișierul doar persoana rămasă în așteptare.

## Instalare

APK-ul Android are codul 6630 și aceeași cheie de test ca 0.66.29. Fă o copie de siguranță înainte de actualizare. Dezinstalarea șterge datele locale.

Actualizarea nu adaugă permisiuni sau servicii Google. Codul Kotlin, Java și Flutter este recompilat. Pachetul păstrează resurse și biblioteci precompilate din Ripplo 0.64.0. Compilarea integrală prin Gradle rămâne de verificat. Vezi [metoda de compilare](https://github.com/lwxifer10000/Messenger-/blob/v0.66.30/VERSIUNE-0.64.5.md).
