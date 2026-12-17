# Verificări tehnice pentru Messenger 0.66.46

## Ce s-a schimbat

În 0.66.45, o eroare WebRTC putea încheia imediat apelul. Aplicația putea și să oprească definitiv camera după o scurtă întrerupere. În 0.66.46, invitația și acceptarea negociază posibilitatea de a înlocui canalul WebRTC în același apel. Cele două capete trebuie să accepte funcția. Înainte de acceptarea apelului și pentru clienți mai vechi se păstrează comportamentul anterior.

- **Semnalizare.** Solicitările de reconectare trec prin ruta SimpleX asociată și sunt verificate după decriptarea Signal. Cererea trebuie să corespundă contactului și apelului activ. Doar destinatarul inițial creează noi oferte WebRTC. Numărul încercării crește, iar mesajele vechi și evenimentele canalului înlocuit nu pot prelua din nou apelul.
- **Temporizare.** La semnalarea unei erori a canalului, aplicația poate iniția recuperarea la următoarea verificare periodică. Dacă se întrerupe doar fluxul audio, aplicația afișează reconectarea după aproximativ două secunde. Încearcă refacerea canalului după aproximativ trei secunde fără date audio când observă schimbarea rețelei sau după șase secunde în celelalte cazuri. Cererile de recuperare sunt distanțate la cel puțin patru secunde, iar ofertele la cel puțin douăsprezece secunde. Apelul se încheie după aproximativ 30 de secunde de la ultimul pachet audio valid sau de la pornirea fluxului dacă nu a venit niciun pachet.
- **Continuitate.** Aplicația păstrează identificatorul apelului, cheia media, contoarele de secvență, motorul audio, durata și starea microfonului. Înlocuirea canalului folosește din nou setările contactului, inclusiv modul exclusiv TURN. Reconectarea nu transferă automat un apel WebRTC pe MQTT sau SIM.
- **Video.** Transmisia camerei deja pornite se suspendă. Cadrele rămase în curs de captură sunt abandonate. Prima secvență audio nouă și autentificată permite reluarea transmisiei la un nivel de calitate redus, urmat de adaptarea normală. Oprirea camerei în timpul pauzei anulează reluarea. Utilizatorul poate vedea starea conexiunii în ecranul apelului și în Picture-in-Picture.

## Probe

Am verificat schimbarea rețelei cu și fără întreruperea fluxului, căderea simultană a ambelor capete, o perioadă fără internet, o întrerupere fără notificare de eroare, evenimente întârziate, păstrarea configurației TURN, microfonul dezactivat, oprirea camerei, închiderea în timpul recuperării, expirarea și compatibilitatea cu un interlocutor care nu confirmă funcția. Testele de interfață acoperă un ecran de 320 dp și o fereastră Picture-in-Picture de 170 dp. Capturile din ghid folosesc date simulate.

Într-o probă locală de integrare, două instanțe Messenger au folosit Signal în procese JVM, două motoare SimpleX Chat 7.1.7 pe Linux, un server SMP pe 127.0.0.1 și două capete WebRTC aiortc. Am simulat schimbarea Wi-Fi → date mobile și am injectat o eroare de canal. Am verificat deschiderea a două noi capete WebRTC, revenirea datelor audio și video sintetice criptate în ambele sensuri, păstrarea identificatorului și a orei de început, o singură alertă, o singură pornire a camerei pe fiecare telefon simulat și absența conexiunilor MQTT.

## Limite

Nu am testat dispozitive fizice, microfoane, camere Android reale, trecerea între antenele operatorului, servere TURN externe sau performanța sub restricțiile Android de fundal. Configurația TURN a fost verificată cu dispozitive simulate. Disponibilitatea releelor SimpleX și a unei rute WebRTC utilizabile condiționează revenirea apelului. Testele nu garantează continuitatea pe orice rețea.

[Pași pentru proba pe telefoane](VERSIUNE-0.66.46.md)

## Rezultate și pachet Android

Au trecut 964 de teste Flutter și 209 teste JVM. Analiza Dart pentru lib, test și tool/simplex nu a raportat probleme. Sursele aplicației și testele pregătite pentru publicare corespund spațiului de lucru.

APK-ul folosește certificatul de test din 0.66.45. Cele 24 de resurse ale pictogramei au rămas identice. Manifestul nu solicită permisiuni noi. Verificarea codului DEX nu a identificat referințe la Google Play Services sau Firebase. Pachetul păstrează resurse și biblioteci precompilate din Ripplo 0.64.0, SimpleX Chat 7.1.7 și WebRTC SDK 144.7559.15.

SHA-256 pentru APK

```text
48f71a5e8509f041ccfe41a73ad56c9d2b8e04c87a1601f78422fa5e31846795
```
