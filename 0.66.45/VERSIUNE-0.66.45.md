# Messenger 0.66.45 pentru Android · Apeluri prin SimpleX și MQTT

[APK Android de test](https://raw.githubusercontent.com/lwxifer10000/Messenger-/downloads/0.66.45/Messenger-v0.66.45.apk) · [SHA-256](https://raw.githubusercontent.com/lwxifer10000/Messenger-/downloads/0.66.45/SHA256SUMS-0.66.45.txt) · [Surse Messenger](https://github.com/lwxifer10000/Messenger-/tree/v0.66.45) · [Surse SimpleX Chat 7.1.7](https://github.com/simplex-chat/simplex-chat/tree/v7.1.7)

**Versiune Android de test.** Fă o copie de siguranță înainte de instalare. Pentru verificarea reciprocă a apelurilor prin SimpleX actualizează ambele telefoane Android ARM64.

## Ce se întâmplă când apeși pe telefon

Dacă ai o legătură Wi-Fi locală funcțională, Messenger o preferă. Când folosești internetul, tu poți fi pe date mobile și celălalt telefon pe Wi-Fi.

- Dacă sunt disponibile atât SimpleX pe telefonul tău, cât și MQTT pentru apeluri pe ambele telefoane, apare „Se verifică ruta SimpleX…”. Messenger așteaptă cel mult 2,5 secunde un răspuns criptat de la celălalt telefon. Această verificare nu îl face să sune.
- La confirmare, invitația pleacă prin SimpleX. Dacă verificarea nu primește răspuns la timp sau întâmpină o eroare, invitația pleacă prin MQTT dacă ruta este încă disponibilă. Versiunile anterioare nu răspund la verificare.
- Dacă numai o rută de internet este disponibilă, Messenger o încearcă direct. Cu SimpleX singur, setarea locală nu garantează că interlocutorul poate primi apeluri.
- După trimiterea invitației, Messenger nu apelează automat prin alt serviciu. Dacă legătura WebRTC eșuează, iar MQTT este pregătit, poți apăsa **Reîncearcă prin MQTT** pentru un apel nou. Un refuz rămâne un refuz. SIM necesită alegerea ta separată.

<p>
<img src="docs/call-0.66.45-dark.png" width="300" alt="Reîncercarea prin MQTT în tema întunecată">
<img src="docs/call-0.66.45-light.png" width="300" alt="Reîncercarea prin MQTT în tema luminoasă">
</p>

## Cum pregătești ambele rute

1. Dacă mesajele prin SimpleX funcționează, păstrează asocierea. Pentru o asociere nouă activează **Setări → Rețea → Date mobile de rezervă** pe ambele telefoane conectate local, cu acces la internet.
2. Deschide profilul contactului pe fiecare telefon. Activează **Apeluri prin SimpleX**. Invitația circulă prin SimpleX, iar WebRTC transportă vocea și imaginea. Modul direct folosește STUN Cloudflare și poate dezvălui interlocutorului adresa IP. Dacă rețeaua restricționează apelurile directe, poți configura un server TURN prin TLS.
3. Pentru alternativa MQTT, folosiți cel puțin un releu TLS comun, de preferat privat. Activați **Apeluri prin MQTT** sau **Apeluri prin internet** în profilul contactului pe fiecare telefon. Așteptați confirmarea „Apeluri prin internet disponibile”. Opțiunea **MQTT după SimpleX** pentru mesaje nu autorizează apelurile.
4. Ține ambele aplicații deschise și apasă pe telefon în conversație. Activează camera după răspuns. În ecranul apelului poți vedea ruta selectată.

MQTT transportă și datele audio-video criptate. Operatorul releului poate observa adresele IP, orele și volumul traficului. Releele publice de test au disponibilitate variabilă. Pot exista costuri pentru date mobile. Nu se activează automat nicio permisiune nouă.

[Verificări tehnice](AUDIT-0.66.45.md) · [Transferurile de fișiere](VERSIUNE-0.66.44.md)
