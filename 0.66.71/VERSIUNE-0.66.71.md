# Messenger 0.66.71 pentru Android 12+ ARM64

[Descarcă APK-ul de test](https://raw.githubusercontent.com/lwxifer10000/Messenger-/downloads/0.66.71/Messenger-v0.66.71-arm64-v8a.apk) · [Sume SHA-256](https://raw.githubusercontent.com/lwxifer10000/Messenger-/downloads/0.66.71/SHA256SUMS-0.66.71.txt) · [Verificări tehnice](AUDIT-0.66.71.md)

Versiune de test pentru telefoane și tablete Android 12 sau mai noi, cu procesor ARM64. Pachetul păstrează identificatorul și cheia de semnare din 0.66.70. Instalează peste versiunea anterioară, fără să dezinstalezi Messenger. Este recomandată o copie de siguranță criptată înainte de instalare.

## Cum actualizezi din aplicație

1. Deschide **Setări → Actualizări → Verifică acum**. Poți folosi Wi-Fi sau date mobile.
2. Apasă **Actualizează** în fereastra afișată. Dacă ai amânat actualizarea, poți apăsa **Instalează** în cardul din setări.
3. Dacă Android cere permisiunea de instalare din această sursă, acord-o aplicației Messenger și revino. Când pornești din 0.66.68, poate fi necesar să apeși din nou **Instalează**. De la 0.66.69, Messenger continuă automat la revenirea în aplicație dacă permisiunea a fost acordată.
4. Urmărește progresul în **Actualizări**. Confirmă instalarea în Android. Dacă ai trecut în altă aplicație, verifică și notificările.
5. După instalare, verifică versiunea curentă din setări.

Dacă versiunea instalată nu găsește actualizarea, folosește linkul APK de mai sus. Dacă Android semnalează o semnătură incompatibilă, păstrează aplicația instalată și verifică proveniența pachetului. Dezinstalarea poate șterge datele locale.

**Actualizare automată** permite inclusiv notificarea în fundal pentru o nouă versiune de test dacă folosești deja acest canal. Sistemul Android planifică verificările în funcție de rețea și baterie. Versiunile stabile nu primesc oferte de test. Verificarea manuală rămâne disponibilă când dezactivezi opțiunea automată.

Pentru toate funcțiile noi, actualizează ambele telefoane.

## Apeluri, livrare și fotografii

- Când pierzi Wi-Fi, Messenger încearcă să continue apelul prin date mobile. Păstrează același apel și camera aleasă dacă era pornită. Poate exista o scurtă pauză până se stabilește legătura. Ambele telefoane trebuie să permită continuarea apelului prin internet.
- A doua bifă apare după ce Messenger de pe telefonul destinatarului confirmă salvarea mesajului. Dacă prima confirmare se pierde, aplicația o poate retrimite și când conversația rămâne necitită.
- Fotografiile din **Galerie** și din cameră apar în istoricul conversației individuale pe ambele telefoane după transferul prin internet. În chatul deschis cu un contact verificat, fotografiile de până la 20 MiB se încarcă automat. Pentru imagini mai mari, apasă pictograma fotografiei pentru vizualizare sau săgeata pentru salvarea originalului.

### Dacă ieși din raza Wi-Fi în timpul unui apel

Verifică în profilul contactului, la **Apeluri WebRTC**, că opțiunea **Continuă apelurile Wi-Fi prin internet** este activă pe ambele telefoane. Este activată implicit pentru contactele asociate. Ai nevoie de o rută SimpleX funcțională și de o conexiune de date disponibilă. Se pot aplica tarife de date.

Dacă legătura locală se întrerupe, păstrează apelul deschis. Messenger caută o rută nouă pentru același apel, fără să sune din nou. Când legătura se reface, camera pornită înainte de schimbare își păstrează orientarea față sau spate. Dacă o oprești în timpul reconectării ori închizi fereastra video, rămâne oprită. Dacă operatorul blochează legătura WebRTC directă, poate fi necesar un releu TURN configurat de utilizator.

### Confirmarea de livrare

O bifă arată preluarea de către releu. Două bife arată confirmarea de la telefonul destinatarului. Citirea rămâne privată. Mesajul poate fi deja pe telefonul celuilalt când conexiunea de întoarcere este temporar indisponibilă. Confirmările restante sunt reîncercate inclusiv după repornire. Dacă Android oprește complet Messenger sau întrerupe accesul la rețea, livrarea confirmării poate întârzia.

### Vizualizarea unei fotografii prin internet

1. Alege fotografia din **+ → Galerie** sau folosește camera. Confirmă trimiterea.
2. Destinatarul deschide chatul. Pentru un contact verificat, aplicația pornește automat transferul imaginilor de până la 20 MiB cât timp conversația este vizibilă, deblocată și fără apel activ. Pentru un contact neverificat, apasă pictograma fotografiei.
3. Fotografia apare în conversație. Apasă imaginea pentru a o vedea pe tot ecranul. Nu e nevoie să alegi un dosar.
4. Dacă imaginea depășește 20 MiB, poți alege vizualizarea în chat sau salvarea originalului. Ambele opțiuni transferă fișierul complet și pot consuma date mobile. Pentru vizualizare, Messenger păstrează în istoric o copie adaptată ecranului când dimensiunile, formatul sau mărimea originalului o impun.

Transferul necesită ca ambele telefoane să fie online în același timp. Invitația de transfer rămâne valabilă până la trei minute. La o conexiune directă, interlocutorul îți poate vedea adresa IP. **Fișier** rămâne opțiunea pentru a trimite originalul ca document. Limita în Galerie este de 2 GB pe fișier pentru conversațiile directe. Videoclipurile și documentele își păstrează fluxul de salvare.

[Bara de scriere](VERSIUNE-0.66.70.md) · [Actualizări și bife](VERSIUNE-0.66.69.md)
