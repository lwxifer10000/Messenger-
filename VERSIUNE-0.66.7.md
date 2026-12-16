# Messenger 0.66.7 · MMS prin operator

[APK Android de test](https://raw.githubusercontent.com/lwxifer10000/Messenger-/downloads/0.66.7/Messenger-v0.66.7.apk) · [Sume SHA-256](https://raw.githubusercontent.com/lwxifer10000/Messenger-/downloads/0.66.7/SHA256SUMS-0.66.7.txt) · [Cod sursă](https://github.com/lwxifer10000/Messenger-/tree/v0.66.7)

> **Testează pe un telefon secundar.** Suportul MMS este experimental. Poți pierde mesaje sau atașamente incompatibile. Dacă depinzi de MMS sau RCS, păstrează aplicația implicită actuală. Fă o copie de siguranță înainte de instalare.

<p>
<img src="https://raw.githubusercontent.com/lwxifer10000/Messenger-/v0.66.7/test/goldens/messenger-mms-compose-dark.png" width="270" alt="MMS nou cu fotografie și două cartele simulate">
<img src="https://raw.githubusercontent.com/lwxifer10000/Messenger-/v0.66.7/test/goldens/messenger-mms-dark.png" width="270" alt="Istoric MMS simulat">
<img src="https://raw.githubusercontent.com/lwxifer10000/Messenger-/v0.66.7/test/goldens/messenger-mms-download-light.png" width="270" alt="Confirmarea unei descărcări simulate în tema deschisă">
</p>

## Cum trimiți o fotografie

1. Deschide **Mesaje SMS** și alege Messenger ca aplicație implicită dacă vrei să testezi. Vezi [activarea și revenirea la aplicația anterioară](https://github.com/lwxifer10000/Messenger-/blob/v0.66.3/VERSIUNE-0.66.3.md).
2. Apasă **MMS → MMS nou**. Poți deschide editorul și dintr-o conversație SMS. În acest caz, se preia numărul, iar textul ciornei SMS rămâne separat.
3. Scrie un singur număr sau alege un contact. Selectează cartela. Pentru a afișa toate cartelele, folosește **Arată cartelele active** în setările SMS dacă telefonul solicită acces.
4. Apasă **Alege o fotografie**. Messenger pregătește local o copie JPEG, elimină metadatele EXIF și reduce rezoluția dacă este necesar. Verifică imaginea și adaugă opțional până la 1.000 de caractere.
5. Apasă **Verifică MMS-ul**, verifică numărul și cartela, apoi **Trimite MMS**. Acceptarea de către operator nu garantează livrarea. Dacă rezultatul rămâne necunoscut, verifică înainte de a trimite din nou. Aplicația nu retrimite automat și nu convertește MMS-ul în SMS.

Operatorul trebuie să mai ofere MMS pentru cartela ta. Verifică serviciul, datele mobile și setările APN pentru MMS. Operatorul poate taxa trimiterea, descărcarea și datele, inclusiv în roaming. SMS-urile și MMS-urile nu sunt criptate de la un capăt la altul.

**Dimensiunea** depinde de configurația Android pentru cartela selectată, până la 1 MiB pentru întregul mesaj. Când limita lipsește, aplicația folosește 300 KiB. Rezervă 4 KiB pentru text și antete. Unele rețele pot aplica limite mai mici. Aceste limite privesc doar MMS.

## Cum primești un MMS

- Deschide **Mesaje SMS → MMS**. Dacă apare **Permite primirea MMS-urilor**, apasă butonul pentru a cere accesul. SMS-urile pot funcționa și separat. Notificarea de primire nu afișează conținutul. Regulile locale pentru alerte silențioase, spam și numere blocate se aplică și alertelor MMS.
- Apasă **Verifică descărcarea**. Controlează numărul, cartela, dimensiunea anunțată și serverul indicat de notificare. Descarcă înainte de expirare doar dacă recunoști expeditorul și ai încredere în server. Numărul afișat nu garantează identitatea expeditorului.
- **Descarcă MMS** cere serviciului Android să folosească SIM-ul notificării. Dacă acesta lipsește, aplicația nu alege automat altă cartelă. Unele rețele pot repeta notificările. Dacă descărcarea eșuează, verifică datele și setările înainte de o nouă încercare.
- Poți citi text simplu UTF-8 și vizualiza o fotografie JPEG sau PNG prin **Vezi fotografia**. Imaginile primite sunt limitate la 4.096 pixeli pe latură și 8 megapixeli. Nu există suport complet pentru prezentări, animații, audio, video, MMS de grup sau rapoarte de citire. Conținutul incompatibil poate lipsi.
- Istoricul MMS este separat de istoricul SMS din Android. Se păstrează în spațiul privat al aplicației, în afara seifului criptat și a copiilor de siguranță Messenger. Nu se importă MMS-urile vechi. Poți șterge manual mesajele după confirmare. Dezinstalarea sau ștergerea datelor aplicației elimină istoricul local MMS.

## De ce nu este activ RCS

Am verificat [cerințele Android pentru accesul la IMS](https://source.android.com/docs/core/connect/ims-single-registration). Interfața de înregistrare IMS pentru RCS cere o aplicație privilegiată, preinstalată, rolul SMS implicit și certificarea operatorului. Un APK instalat de utilizator nu primește acest acces. O integrare independentă ar necesita cooperarea operatorului sau a producătorului. Messenger nu folosește Google Messages, Jibe, Firebase ori Google Play Services pentru această funcție.

## Verificări și limite

Testele au folosit mesaje binare, cartele și date simulate. La o verificare separată, cititorul de mesaje MMS din Android a recunoscut destinatarul, identificatorul, textul și datele atașamentului în 12 mesaje de test. Această verificare a formatului s-a făcut local. Nu s-au trimis mesaje reale. Rămân de verificat pe dispozitive fizice configurarea APN, accesul serviciului Android la fișierele temporare, primirea, trimiterea și confirmările fiecărui operator, inclusiv pe Dual SIM.

APK-ul Android are codul 6607 și aceeași cheie de test ca 0.66.6. Codul Kotlin, Java și Flutter este recompilat. Pachetul păstrează resurse și biblioteci precompilate din Ripplo 0.64.0. Compilarea integrală prin Gradle rămâne de verificat. Vezi [metoda de compilare](https://github.com/lwxifer10000/Messenger-/blob/v0.66.7/VERSIUNE-0.64.5.md).
