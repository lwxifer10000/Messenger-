# Messenger 0.66.3 · SMS nativ și Dual SIM

[Descarcă APK-ul de test](https://raw.githubusercontent.com/lwxifer10000/Messenger-/downloads/0.66.3/Messenger-v0.66.3.apk) · [Sume SHA-256](https://raw.githubusercontent.com/lwxifer10000/Messenger-/downloads/0.66.3/SHA256SUMS-0.66.3.txt) · [Cod sursă](https://github.com/lwxifer10000/Messenger-/tree/v0.66.3)

Poți trimite și primi SMS-uri text în Messenger prin rețeaua operatorului, inclusiv fără internet. Ai nevoie de serviciu SMS pe cartelă. Funcția este opțională. Poți continua să folosești conversațiile Messenger și Meshtastic fără să schimbi aplicația SMS.

> **Încearcă versiunea pe un telefon secundar.** Dacă alegi Messenger ca aplicație implicită, **poți pierde MMS-urile primite**. Aplicația poate afișa o avertizare la sosirea unui MMS, dar nu îl descarcă. RCS nu este disponibil. Păstrează aplicația actuală dacă depinzi de aceste servicii. Fă o copie de siguranță separată a SMS-urilor înainte de test.

<p>
<img src="https://raw.githubusercontent.com/lwxifer10000/Messenger-/v0.66.3/test/goldens/messenger-sms-setup-dark.png" width="245" alt="Activarea opțională și limitele SMS">
<img src="https://raw.githubusercontent.com/lwxifer10000/Messenger-/v0.66.3/test/goldens/messenger-sms-native-dark.png" width="245" alt="Conversație SMS simulată cu SIM 2 selectat">
<img src="https://raw.githubusercontent.com/lwxifer10000/Messenger-/v0.66.3/test/goldens/messenger-sms-confirm-dark.png" width="245" alt="Exemplu de confirmare a unui SMS cu date simulate">
</p>

## Activare și revenire la aplicația anterioară

1. Din lista conversațiilor, deschide **Mesaje SMS**. Citește avertismentele și apasă **Alege aplicația SMS implicită**. Confirmă alegerea în Android.
2. Dacă apare **Permite accesul la SMS**, acordă permisiunile pentru citire, primire și trimitere. Pentru alerte, permite notificările în Android.
3. Pe un telefon Dual SIM, intră în setările SMS și apasă **Arată cartelele active** dacă apare opțiunea. Accesul la starea telefonului permite afișarea cartelelor active. Fără acest acces, folosește cartela implicită pentru SMS din Android. Dacă aceasta lipsește, alege una în setările telefonului.
4. Pentru a reveni, alege **Mesaje SMS → Setări → Aplicații implicite în Android** și selectează aplicația SMS anterioară. Poți face aceeași schimbare direct din setările Android. După pierderea rolului, Messenger închide accesul la istoricul SMS la următoarea verificare.

## Trimitere și istoric

- Deschide o conversație sau apasă **SMS nou**. Scrie un număr sau alege un singur număr din agenda Android. Poți trimite câte unui destinatar, cu o limită de 1.000 de unități UTF-16. Unele emojiuri ocupă mai multe unități.
- Alege cartela și apasă săgeata. Verifică numărul, textul, SIM-ul și estimarea segmentelor înainte să apeși **Trimite SMS**. Diacriticele și emojiurile pot crește numărul de segmente. Operatorul poate taxa fiecare segment, inclusiv în roaming.
- **Trimis** apare când Android confirmă trimiterea tuturor segmentelor. Destinatarul poate încă să nu fi primit mesajul. Dacă trimiterea eșuează, o parte din text poate să fi plecat deja. Verifică istoricul înainte să reîncerci. Messenger nu retrimite automat SMS-uri.
- SMS-urile primite și trimise se păstrează în istoricul Android. Lista se încarcă în pagini de 60 de mesaje. Numărul de SMS-uri necitite reflectă paginile încărcate. **Marchează conversația ca citită** include și SMS-urile mai vechi din acea conversație până la ultimul mesaj afișat.
- Un link SMS sau un răspuns rapid la un apel creează o ciornă pentru verificare. Pentru [un text Messenger nelivrat](https://github.com/lwxifer10000/Messenger-/blob/v0.66.3/VERSIUNE-0.66.2.md), deschiderea editorului SMS păstrează pauza retrimiterii în Messenger. Dacă renunți, poți reveni la **Mesaje în așteptare → Reia**.

## Confidențialitate

SMS-urile nu au criptare de la un capăt la altul. Sistemul Android, operatorul și alte aplicații autorizate pot avea acces la ele. Messenger nu le copiază în istoricul criptat, în copiile sale de siguranță sau pe releele de internet și mesh. Verifică separat setările de backup ale telefonului. Notificarea de primire nu include numărul sau textul. Selectorul Android oferă acces la numărul ales fără a cere citirea întregii agende.

## Verificări și limite

Testele automate acoperă selecția cartelei, confirmarea și anularea, pierderea rolului, istoricul, ciornele externe și rezultatele pe segmente. Au fost folosite date simulate, fără SMS-uri reale. Instalarea, acordarea rolului pe diverse versiuni Android, primirea în fundal, tarifele, schimbarea SIM și comunicarea prin operator trebuie verificate pe telefoane fizice.

APK-ul Android are codul 6603 și folosește aceeași cheie de test ca 0.66.2. Codul Kotlin, Java și Flutter al aplicației este recompilat. Pachetul păstrează resurse și biblioteci precompilate din Ripplo 0.64.0. Compilarea integrală prin Gradle rămâne de verificat. Vezi [metoda de compilare](https://github.com/lwxifer10000/Messenger-/blob/v0.66.3/VERSIUNE-0.64.5.md).
