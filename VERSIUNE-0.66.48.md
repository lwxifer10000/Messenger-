# Messenger 0.66.48 pentru Android · Continuarea apelurilor prin MQTT

[APK Android de test](https://raw.githubusercontent.com/lwxifer10000/Messenger-/downloads/0.66.48/Messenger-v0.66.48.apk) · [SHA-256](https://raw.githubusercontent.com/lwxifer10000/Messenger-/downloads/0.66.48/SHA256SUMS-0.66.48.txt) · [Surse Messenger](https://github.com/lwxifer10000/Messenger-/tree/v0.66.48) · [Surse SimpleX Chat 7.1.7](https://github.com/simplex-chat/simplex-chat/tree/v7.1.7)

**Versiune Android de test.** Fă o copie de siguranță înainte de actualizare. Pentru această funcție, ambele telefoane trebuie să fie Android ARM64 și să ruleze Messenger 0.66.48.

## Cum activezi ruta de rezervă

1. Deschide profilul contactului, la **Internet · Wi-Fi și date mobile**. Verifică asocierea SimpleX și activează **Apeluri prin SimpleX** pe ambele telefoane.
2. Pentru MQTT aveți nevoie de cel puțin un releu TLS comun, de preferat privat. Dacă lipsește, apasă **Configurează releele** și alege MQTT. Adresa din capturi este doar un exemplu.
3. Activați amândoi **Apeluri prin MQTT** înaintea apelului. Verificați dacă apare **Apeluri prin internet disponibile**. Dacă ați activat deja această opțiune pentru contact, actualizarea păstrează alegerea.
4. Pentru a testa, lasă un telefon pe date mobile și celălalt pe Wi-Fi, fără o legătură locală între ele. Pornește un apel și verifică dacă apare **SimpleX · WebRTC**. Dacă sunetul continuă după schimbarea rețelei, Messenger păstrează conexiunea funcțională.

<p>
<img src="docs/call-0.66.48-dark.png" width="300" alt="Profil cu apeluri SimpleX și MQTT active în tema întunecată">
<img src="docs/call-0.66.48-light.png" width="300" alt="Profil cu apeluri SimpleX și MQTT active în tema luminoasă">
</p>

## Ce se întâmplă dacă pierzi legătura

Pentru un apel activ început prin SimpleX, Messenger încearcă întâi să refacă legătura WebRTC. Dacă aceasta rămâne întreruptă și MQTT este disponibil pentru amândoi, aplicația poate continua același apel prin MQTT. În timpul transferului poți vedea **„Se reia prin MQTT…”**. Urmărește apoi indicatorul **MQTT** sau **MQTT · date mobile**. Telefonul nu sună din nou. Se păstrează durata și starea microfonului.

Poate exista o pauză de câteva secunde. Transferul consumă date, iar operatorul poate aplica tarife. Vocea și imaginea rămân criptate. Operatorul releului MQTT poate observa adresele IP ale conexiunilor, momentul și volumul traficului. Poți dezactiva apelurile MQTT separat de mesaje.

## Când nu se face transferul

- Dacă unul dintre telefoane folosește **Folosește doar releul meu TURN**, dezactivează apelurile MQTT sau are o versiune incompatibilă, apelul WebRTC rămâne pe ruta sa.
- Funcția se aplică după stabilirea apelului. Dacă prima conectare WebRTC eșuează, poți alege **Reîncearcă prin MQTT** pentru un apel nou. Un refuz sau închiderea apelului opresc încercările.
- Fără internet pe ambele telefoane sau fără o rută comună funcțională, recuperarea poate eșua. Messenger nu apelează automat prin SIM.

[Verificări tehnice și limite](AUDIT-0.66.48.md) · [Continuarea unui apel început pe Wi-Fi local](VERSIUNE-0.66.47.md)
