# Messenger 0.66.11 · SMS și MMS

[APK Android de test](https://raw.githubusercontent.com/lwxifer10000/Messenger-/downloads/0.66.11/Messenger-v0.66.11.apk) · [Sume SHA-256](https://raw.githubusercontent.com/lwxifer10000/Messenger-/downloads/0.66.11/SHA256SUMS-0.66.11.txt) · [Cod sursă](https://github.com/lwxifer10000/Messenger-/tree/v0.66.11)

## Mesaje SMS

Sub câmpul de căutare găsești **Primite**, **Ciorne**, **Arhivă**, **Spam**, **Blocate** și **MMS**. Pe telefon, la dimensiunea obișnuită a textului, acestea ocupă două rânduri. Când rămâne puțin loc pe verticală, poți derula lista de dosare pe orizontală.

Deschide o conversație și apasă pe rotița din dreapta sus. În **Această conversație** poți fixa discuția, controla alertele sau deschide agenda. În **Organizare și filtrare** poți arhiva conversația, bloca expeditorul sau marca mesajele sale ca spam. Blocarea în Messenger nu blochează apelurile.

Secțiunea **Toate SMS-urile** grupează filtrul local, afișarea contactelor și setările Android. Poți ajunge direct la aceste opțiuni din rotița listei de mesaje. Citirea agendei rămâne opțională.

<p>
<img src="https://raw.githubusercontent.com/lwxifer10000/Messenger-/v0.66.11/test/goldens/messenger-sms-options-dark.png" width="270" alt="Opțiunile conversației în tema întunecată">
<img src="https://raw.githubusercontent.com/lwxifer10000/Messenger-/v0.66.11/test/goldens/messenger-sms-options-light.png" width="270" alt="Opțiunile conversației în tema luminoasă">
<img src="https://raw.githubusercontent.com/lwxifer10000/Messenger-/v0.66.11/test/goldens/messenger-sms-settings-dark.png" width="270" alt="Setările generale pentru SMS">
</p>

## Înainte de trimitere

La confirmarea unui SMS poți verifica numărul, cartela, textul și numărul estimat de segmente. Solicitarea unui raport de livrare se activează separat pentru fiecare SMS. Pe ecrane înguste sau cu text mărit, butoanele de confirmare și anulare se așază unul sub altul.

În **MMS**, acțiunile pentru fotografii sunt afișate pe rânduri separate. Pentru mesajele primite, **Verifică descărcarea** deschide detaliile. Verifică expeditorul, serverul și cartela înainte de confirmare. Descărcarea rămâne manuală.

<p>
<img src="https://raw.githubusercontent.com/lwxifer10000/Messenger-/v0.66.11/test/goldens/messenger-sms-confirm-dark.png" width="270" alt="Confirmarea unui SMS de pe SIM 2">
<img src="https://raw.githubusercontent.com/lwxifer10000/Messenger-/v0.66.11/test/goldens/messenger-mms-dark.png" width="270" alt="Istoric MMS">
<img src="https://raw.githubusercontent.com/lwxifer10000/Messenger-/v0.66.11/test/goldens/messenger-mms-album-dark.png" width="270" alt="Alegerea și schimbarea fotografiilor">
</p>

## Instalare și limite

Capturile provin din teste Flutter cu date simulate. Verificările includ anularea în română și engleză la 320 dp, cu text mărit la 140%. Instalarea pe telefon și schimbul de mesaje printr-un operator real rămân de verificat.

SMS-urile și MMS-urile folosesc rețeaua operatorului și pot fi taxate. MMS rămâne experimental. Unele atașamente se pot pierde. RCS nu este disponibil. Păstrează aplicația implicită actuală dacă depinzi de aceste funcții.

APK-ul Android are codul 6611 și aceeași cheie de test ca 0.66.10. Fă o copie de siguranță înainte de actualizare. Dezinstalarea șterge datele locale, inclusiv istoricul MMS.

Actualizarea nu adaugă permisiuni sau servicii Google. Codul Kotlin, Java și Flutter este recompilat. Pachetul păstrează resurse și biblioteci precompilate din Ripplo 0.64.0. Compilarea integrală prin Gradle rămâne de verificat. Vezi [metoda de compilare](https://github.com/lwxifer10000/Messenger-/blob/v0.66.11/VERSIUNE-0.64.5.md).
