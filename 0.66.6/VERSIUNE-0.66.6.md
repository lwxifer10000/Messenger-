# Messenger 0.66.6 · Contacte și notificări SMS

[APK Android de test](https://raw.githubusercontent.com/lwxifer10000/Messenger-/downloads/0.66.6/Messenger-v0.66.6.apk) · [Sume SHA-256](https://raw.githubusercontent.com/lwxifer10000/Messenger-/downloads/0.66.6/SHA256SUMS-0.66.6.txt) · [Cod sursă](https://github.com/lwxifer10000/Messenger-/tree/v0.66.6)

> **Folosește un telefon secundar pentru test.** Dacă alegi Messenger ca aplicație implicită, poți pierde MMS-urile primite. Această versiune nu descarcă MMS-uri și nu oferă RCS. Dacă depinzi de aceste servicii, păstrează aplicația actuală. Salvează separat istoricul SMS înainte de test.

În lista conversațiilor, deschide **Mesaje SMS**. Ai nevoie de Messenger ca aplicație SMS implicită. Vezi [activarea și revenirea la aplicația anterioară](https://github.com/lwxifer10000/Messenger-/blob/v0.66.3/VERSIUNE-0.66.3.md) și [dosarele, ciornele și filtrul antispam](https://github.com/lwxifer10000/Messenger-/blob/v0.66.5/VERSIUNE-0.66.5.md).

<p>
<img src="https://raw.githubusercontent.com/lwxifer10000/Messenger-/v0.66.6/test/goldens/messenger-sms-people-dark.png" width="270" alt="Contacte fictive, o conversație fixată și una cu alertele oprite">
<img src="https://raw.githubusercontent.com/lwxifer10000/Messenger-/v0.66.6/test/goldens/messenger-sms-options-dark.png" width="270" alt="Setările unei conversații de test">
</p>

## Nume și fotografii din agendă

1. În **Mesaje SMS**, apasă rotița de setări, apoi **Contacte SMS → Arată numele și fotografiile**. Permite citirea contactelor dacă Android cere acordul.
2. Messenger caută pe telefon numerele din lista de SMS-uri sau din conversația deschisă. Dacă un număr nu are o potrivire unică, vezi numărul. Aplicația nu încarcă agenda pe un server. Nu păstrează o copie permanentă a numelor și fotografiilor în modulul SMS.
3. Pentru a opri afișarea, apasă **Arată doar numerele**. Dacă vrei să retragi și permisiunea Android, deschide **Setări Android → Aplicații → Messenger → Permisiuni → Contacte**.

Accesul la agendă este opțional. Poți scrie un număr sau poți alege unul prin selectorul Android și fără activarea afișării contactelor. Verifică numărul înainte să trimiți, mai ales dacă ai mai multe contacte cu același nume.

În setările unei conversații, **Adaugă în agendă** deschide aplicația de contacte pentru salvarea numărului. Pentru un contact identificat, **Deschide contactul în agendă** permite consultarea și, dacă aplicația telefonului o oferă, editarea. Messenger nu cere permisiunea de scriere în agendă.

## Conversații fixate

Deschide o conversație din **Primite**, apasă rotița și alege **Fixează conversația**. Conversația apare sus chiar dacă ultimul mesaj este mai vechi decât prima pagină. Pentru a reveni la ordinea obișnuită, alege **Anulează fixarea**. Fixarea nu mută înapoi în Primite mesajele arhivate, blocate sau clasificate ca spam.

## Alerte și răspunsuri rapide

- În setările conversației, **Oprește alertele acestui expeditor** păstrează SMS-urile în istoric. Alege **Reia alertele acestui expeditor** pentru reactivare. Regulile locale se aplică numărului. Un alt număr al aceleiași persoane poate necesita setări separate.
- Pe Android 8 sau ulterior, **Sunet și vibrații** deschide setările Android pentru un canal dedicat numărului. Opțiunile depind de telefon. Permisiunea de notificare, modul silențios și modul Nu deranja rămân valabile.
- Pentru un expeditor cu număr valid, apasă **Răspunde** în notificare. Scrie textul, apoi verifică destinatarul și cartela în Messenger. Apasă săgeata și confirmă **Trimite SMS**. Introducerea textului în notificare nu expediază automat un SMS. Încheie întâi o ciornă deschisă în editor pentru a nu pierde răspunsul nou.
- Alertele de primire nu afișează conținutul sau numele. Pentru numere de cel puțin șapte caractere, titlul include ultimele patru cifre. Aplicația cere Android să ascundă notificarea pe ecranul blocat. SMS-urile prin operator nu au criptare de la un capăt la altul și pot fi taxate.

## Verificări și limite

Testele automate au folosit contacte, fotografii și SMS-uri simulate. Nu s-au trimis mesaje reale. Permisiunile, selectorul de contacte, răspunsul din notificare, sunetele și comportamentul pe Dual SIM trebuie verificate pe telefoane fizice.

APK-ul Android are codul 6606 și aceeași cheie de test ca 0.66.5. Codul Kotlin, Java și Flutter este recompilat. Pachetul păstrează resurse și biblioteci precompilate din Ripplo 0.64.0. Compilarea integrală prin Gradle rămâne de verificat. Vezi [metoda de compilare](https://github.com/lwxifer10000/Messenger-/blob/v0.66.6/VERSIUNE-0.64.5.md).
