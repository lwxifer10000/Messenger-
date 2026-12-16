# Messenger 0.65.7 · Mesaje în așteptare

[APK Android de test](https://raw.githubusercontent.com/lwxifer10000/Messenger-/downloads/0.65.7/Messenger-v0.65.7.apk) · [Sume SHA-256](https://raw.githubusercontent.com/lwxifer10000/Messenger-/downloads/0.65.7/SHA256SUMS-0.65.7.txt) · [Cod sursă](https://github.com/lwxifer10000/Messenger-/tree/v0.65.7)

Dacă un contact iese din raza rețelei, mesajele Messenger nelivrate rămân în memoria criptată a telefonului expeditorului. Le poți vedea și controla din lista de conversații. Când contactul reapare, Messenger poate relua livrarea fără să deschizi conversația.

<img src="test/goldens/messenger-outbox-dark.png" width="320" alt="Mesaje în așteptare pentru un contact și un grup, cu date de test">

## Cum controlezi livrarea

1. În **Conversații**, închide căutarea și ieși din arhivă. **Mesaje în așteptare** apare când există cel puțin un mesaj care nu a putut fi livrat. Numărul include mesajele puse pe pauză. Un mesaj de grup se numără o singură dată.
2. Deschide lista pentru a vedea conversația, ora sau data și starea fiecărui mesaj. Pozițiile apar drept **Locație**, iar pentru fotografii, videoclipuri și mesaje vocale apare tipul atașamentului. Atinge numele conversației pentru a o deschide.
3. **Pauză** oprește încercările automate pentru acel mesaj, inclusiv după repornire. **Reia** le permite din nou. Dacă destinatarul are o legătură directă activă, Messenger încearcă livrarea imediat.
4. **Reîncearcă** pornește manual o încercare către destinatarii rămași eligibili. Dacă mesajul era în pauză și trimiterea eșuează, pauza rămâne activă. O transmisie pornită deja nu poate fi anulată din acest panou.
5. Mesajele livrate tuturor dispar din listă. Istoricul rămâne în conversație. Ștergerea mesajului de pe acest telefon îl scoate și din coadă. Mesajele nelivrate recuperate dintr-o copie de siguranță necesită retrimitere manuală din conversație.

## Când se reia trimiterea

- La reconectarea printr-o legătură directă, cum ar fi Bluetooth sau Wi-Fi, Messenger reia mesajele eligibile ale acelui contact, începând cu cele mai vechi. Așteaptă rezultatul fiecărei încercări și lasă 350 ms între mesaje. O legătură care cade oprește seria.
- După un eșec, cât timp contactul apare conectat direct, aplicația poate încerca din nou după 15, apoi 30, apoi 60 de secunde. Intervalele încep la încheierea încercării precedente. După aceste încercări, mesajul rămâne salvat pentru următoarea reconectare sau pentru o acțiune manuală.
- În grupuri, revenirea unui membru declanșează livrarea doar către el, dacă nu a confirmat deja. Indicatorul arată câți destinatari au confirmat transportul mesajului. Citirea mesajului de către persoană nu poate fi dedusă din această confirmare.
- Prin LoRa, o confirmare pozitivă de la un contact compatibil permite automat cel mult un text în așteptare pentru acel contact, cu minimum 15 secunde între declanșări. Fotografiile, miniaturile mesh și celelalte atașamente sunt excluse din această reluare radio. **Chat Meshtastic** folosește un istoric și un mecanism de transfer separate. Vezi [fotografiile prin radio](VERSIUNE-0.65.5.md) și [alertele locale](VERSIUNE-0.65.6.md).

## Limite și instalare

Livrarea necesită o rută disponibilă și aplicația activă pe telefonul expeditorului. Dacă Android oprește procesul, redeschide Messenger. Nu există un releu permanent pe internet în această versiune. Aplicația nu trece automat la SMS. Ștergerea datelor aplicației, pierderea telefonului sau absența unei rute pot împiedica livrarea.

Testele folosesc contacte și stații simulate. Pentru o probă pe două telefoane, stabilește mai întâi o conversație, apoi scoate destinatarul din rază. Trimite două texte și pune primul în pauză. Redeschide Messenger și restabilește legătura. Verifică dacă al doilea text ajunge singur, apoi apasă **Reia** pentru primul. Repetă cu un grup și verifică numărul de confirmări după revenirea fiecărui membru.

Fă o copie de siguranță înainte de instalare. Codul Android este 6507. APK-ul folosește aceeași cheie de test ca 0.65.6. Codul Kotlin, Java și Flutter este recompilat. Pachetul păstrează unele resurse și biblioteci precompilate din Ripplo 0.64.0. Compilarea integrală prin Gradle și funcționarea pe dispozitive fizice rămân de verificat. [Detalii despre compilare](VERSIUNE-0.64.5.md)
