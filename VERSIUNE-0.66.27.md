# Messenger 0.66.27 · Reluarea transferurilor

[APK Android de test](https://raw.githubusercontent.com/lwxifer10000/Messenger-/downloads/0.66.27/Messenger-v0.66.27.apk) · [Sume SHA-256](https://raw.githubusercontent.com/lwxifer10000/Messenger-/downloads/0.66.27/SHA256SUMS-0.66.27.txt) · [Cod sursă](https://github.com/lwxifer10000/Messenger-/tree/v0.66.27)

## Ce se întâmplă după o întrerupere

Messenger păstrează transferurile în așteptare și verifică fragmentele disponibile la destinatar. Aceleași reguli se aplică documentelor, fotografiilor, videoclipurilor și mesajelor vocale din conversațiile Messenger.

| Situație | Comportament |
| --- | --- |
| Conexiunea se întrerupe în timpul trimiterii | La revenirea unei conexiuni locale directe compatibile, Messenger reia automat transferurile eligibile și trimite fragmentele lipsă. O pauză aleasă manual rămâne activă. |
| Destinatarul are toate fragmentele și informațiile necesare decriptării | La repornire, Messenger verifică integritatea fișierului și poate termina salvarea fără să contacteze expeditorul. |
| Telefonul a salvat un fragment înainte să actualizeze contorul | Messenger reface numărătoarea din datele păstrate și poate refolosi fragmentele valide. |
| Scrierea în istoric sau salvarea fișierului eșuează temporar | Fragmentele și informațiile necesare recuperării rămân disponibile. Dacă telefonul nu are spațiu liber, eliberează spațiu și repornește Messenger. |
| Se pierde confirmarea după salvare | La reluare, destinatarul poate confirma mesajul existent. În acest caz, expeditorul nu mai trimite încă o dată fișierul. |

În fundal, serviciul Android păstrează criptate informațiile despre atașament până când aplicația le procesează. Aceste informații includ cheia de decriptare și suma de control. Aplicația verifică din nou conversația și dreptul de participare înainte să finalizeze un transfer recuperat.

## Ce înseamnă „livrat”

Pentru toate atașamentele, expeditorul așteaptă confirmarea autentificată a salvării la destinatar. În versiunile anterioare, o fotografie sau un clip putea apărea ca livrat imediat ce ajungea ultimul pachet, chiar dacă ulterior salvarea eșua. Confirmarea nu arată dacă destinatarul a deschis fișierul.

## Compatibilitate și limite

- Recomandăm 0.66.27 pe ambele telefoane. Dacă aplicația destinatarului nu răspunde la verificarea transferului, atașamentul poate rămâne în așteptare chiar dacă a ajuns. La reluare, expeditorul așteaptă răspunsul înainte de a trimite alte fragmente.
- Limita rămâne de 20 MiB per atașament. Messenger păstrează până la 100 MiB de fragmente în curs de primire. Fragmentele expiră după 24 de ore. Dacă au expirat sau verificarea integrității întregului fișier eșuează, poate fi necesară retransmiterea integrală.
- Reluarea are nevoie de originalul salvat la expeditor și de o cale de transfer compatibilă dacă lipsesc date. Ștergerea datelor aplicației poate întrerupe definitiv transferul.
- Funcțiile pentru fotografii prin Meshtastic, SMS, MMS și releele de internet își păstrează limitele anterioare.

## Verificări

Au trecut 809 teste Flutter și 159 de teste JVM. Analiza Dart a trecut fără probleme. În cele nouă teste noi am simulat inclusiv repornirea ambelor aplicații cu bazele de date criptate păstrate. Pentru fiecare dintre cele patru tipuri de atașamente, din cinci fragmente, două ajunseseră înainte de întrerupere. După reconectare, aplicația le-a trimis doar pe cele trei lipsă. Am verificat și recuperarea fără expeditor, un fragment deteriorat, erorile de scriere, ștergerea conversației și pierderea confirmării finale.

### Probe rămase pe telefoane Android

1. Trimite un clip pe Wi-Fi local și întrerupe conexiunea înainte de final. Redeschide Messenger pe ambele telefoane și reconectează-le. Verifică dacă transferul se reia și dacă videoclipul poate fi redat până la capăt.
2. Repetă cu un document pe Bluetooth. Compară suma SHA-256 a originalului cu cea a copiei salvate și verifică dacă apare o singură dată în istoric.
3. Într-un grup, deconectează un singur participant și urmărește dacă reluarea îi trimite numai lui fișierul lipsă.

## Instalare

APK-ul Android are codul 6627 și aceeași cheie de test ca 0.66.26. Fă o copie de siguranță înainte de actualizare. Dezinstalarea șterge datele locale.

Actualizarea nu adaugă permisiuni sau servicii Google. Codul Kotlin, Java și Flutter este recompilat. Pachetul păstrează resurse și biblioteci precompilate din Ripplo 0.64.0. Compilarea integrală prin Gradle rămâne de verificat. Vezi [metoda de compilare](https://github.com/lwxifer10000/Messenger-/blob/v0.66.27/VERSIUNE-0.64.5.md).
