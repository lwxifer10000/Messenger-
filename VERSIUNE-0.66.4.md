# Messenger 0.66.4 · Rapoarte de livrare SMS

[APK Android de test](https://raw.githubusercontent.com/lwxifer10000/Messenger-/downloads/0.66.4/Messenger-v0.66.4.apk) · [Sume SHA-256](https://raw.githubusercontent.com/lwxifer10000/Messenger-/downloads/0.66.4/SHA256SUMS-0.66.4.txt) · [Cod sursă](https://github.com/lwxifer10000/Messenger-/tree/v0.66.4)

> **Testează pe un telefon secundar.** Messenger poate pierde MMS-urile primite când este aplicația implicită. Această versiune avertizează despre MMS-uri nedescărcate, fără să le poată recupera. Dacă folosești MMS sau RCS, păstrează aplicația actuală. Fă o copie de siguranță separată a istoricului SMS.

## Cum ceri un raport

1. Deschide **Mesaje SMS**. Ai nevoie de Messenger ca aplicație SMS implicită și de serviciu SMS pe cartelă. Vezi [activarea, permisiunile și alegerea cartelei](https://github.com/lwxifer10000/Messenger-/blob/v0.66.3/VERSIUNE-0.66.3.md).
2. Scrie un mesaj și apasă săgeata. Verifică numărul, cartela și estimarea segmentelor.
3. Activează **Solicită raport de livrare** dacă dorești confirmarea pentru acest SMS. Verifică tarifele operatorului înainte de a apăsa **Trimite SMS**. Opțiunea este oprită la fiecare deschidere a confirmării, inclusiv după anulare.

<p>
<img src="https://raw.githubusercontent.com/lwxifer10000/Messenger-/v0.66.4/test/goldens/messenger-sms-confirm-dark.png" width="260" alt="Confirmarea unui SMS simulat cu opțiunea de raport oprită">
<img src="https://raw.githubusercontent.com/lwxifer10000/Messenger-/v0.66.4/test/goldens/messenger-sms-reports-dark.png" width="260" alt="Exemple simulate de stări de livrare">
<img src="https://raw.githubusercontent.com/lwxifer10000/Messenger-/v0.66.4/test/goldens/messenger-sms-warning-dark.png" width="260" alt="Avertizare despre un MMS nedescărcat">
</p>

## Ce înseamnă stările din conversație

| Stare | Ce știm |
| --- | --- |
| Trimis | Android a confirmat expedierea tuturor segmentelor. |
| Trimis · Livrare neconfirmată | S-a cerut un raport. Lipsesc confirmări pentru unul sau mai multe segmente. |
| Livrat | Operatorul a confirmat livrarea fiecărui segment. Citirea mesajului rămâne necunoscută. |
| Livrare eșuată | Cel puțin un segment a primit un raport negativ definitiv. |
| Trimitere eșuată | Android a semnalat o eroare la expediere. Este posibil ca o parte din mesaj să fi plecat. |

Unii operatori nu oferă rapoarte sau confirmă doar ultimul segment. Dacă lipsește o confirmare, mesajul poate fi deja la destinatar. Verifică înainte să retrimiți. Aplicația nu retrimite automat SMS-uri. Rapoartele primite după șapte zile sau după pierderea rolului SMS pot rămâne neînregistrate.

## Avertizări pentru mesaje lipsă

În lista **Mesaje SMS** apare o avertizare dacă Android a semnalat sosirea unui MMS sau Messenger nu a reușit să salveze un SMS primit. Avertizarea rămâne vizibilă și cu notificările dezactivate, dacă a putut fi salvată local. Se reține ultima apariție a fiecărui tip de problemă. Închiderea unei avertizări vechi nu o șterge pe cea nouă.

- Pentru MMS, apasă **Aplicații implicite în Android**, alege o aplicație compatibilă și cere expeditorului să retrimită mesajul.
- Pentru un SMS nesalvat, verifică spațiul liber și permisiunile SMS. Cere retrimiterea după remediere.

## Date și verificări

SMS-urile folosesc rețeaua operatorului și nu au criptare de la un capăt la altul. Istoricul și starea de livrare se păstrează în Android. Pentru corelarea rapoartelor, Messenger păstrează local identificatorul înregistrării, un cod aleatoriu, momentul expedierii și starea segmentelor. Datele temporare expirate se curăță la următoarea expediere sau la sosirea raportului. Pentru avertizări se păstrează doar tipul și momentul. Funcțiile noi nu cer permisiuni suplimentare sau servicii Google.

Testele folosesc date simulate. Nu s-au trimis SMS-uri reale. Instalarea, comportamentul în fundal, rapoartele prin operator și funcționarea pe dispozitive Dual SIM necesită verificări pe telefoane fizice.

APK-ul Android are codul 6604 și aceeași cheie de test ca 0.66.3. Codul Kotlin, Java și Flutter este recompilat. Pachetul păstrează resurse și biblioteci precompilate din Ripplo 0.64.0. Compilarea integrală prin Gradle rămâne de verificat. Vezi [metoda de compilare](https://github.com/lwxifer10000/Messenger-/blob/v0.66.4/VERSIUNE-0.64.5.md).
