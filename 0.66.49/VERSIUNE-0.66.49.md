# Messenger 0.66.49 pentru Android · Apeluri HD prin WebRTC și MQTT

[APK Android de test](https://raw.githubusercontent.com/lwxifer10000/Messenger-/downloads/0.66.49/Messenger-v0.66.49.apk) · [SHA-256](https://raw.githubusercontent.com/lwxifer10000/Messenger-/downloads/0.66.49/SHA256SUMS-0.66.49.txt) · [Surse Messenger](https://github.com/lwxifer10000/Messenger-/tree/v0.66.49) · [Surse SimpleX Chat 7.1.7](https://github.com/simplex-chat/simplex-chat/tree/v7.1.7)

**Versiune Android de test.** Fă o copie de siguranță înainte de instalare. Actualizați ambele telefoane pentru a folosi noile măsurători WebRTC. Integrarea SimpleX pentru Android necesită ARM64.

## Cum obții calitatea maximă

1. În profilul contactului, verifică dacă ruta pe care vrei să o folosești este disponibilă pentru apeluri pe ambele telefoane. SimpleX transmite invitația criptată, iar WebRTC transportă vocea și imaginea. Pentru MQTT aveți nevoie de un releu TLS comun, de preferat privat.
2. Pornește camera și păstrează modul **Automat**. Apelul începe la o rezoluție moderată. Messenger verifică legătura în timpul transmisiei și poate urca la **HD 720p** după câteva secunde. Pe o rețea slabă, vocea are prioritate.
3. Apasă pe rândul cu durata apelului video. Vei vedea numărul de cadre trimise și primite pe secundă, iar când există o măsurătoare recentă, timpul dus-întors. Aceste valori descriu transmisia. Ecranul poate afișa mai puține cadre dacă telefonul este ocupat.
4. Pentru a reduce traficul, apasă pe **Automat** și treci la **Economic**. Atinge din nou butonul pentru a reveni. Alegerea se păstrează dacă schimbi rețeaua în timpul aceluiași apel. Modul Economic limitează imaginea trimisă de tine. Pentru a reduce traficul în ambele sensuri, activați-l amândoi.

| Funcție | SimpleX cu WebRTC | MQTT |
|---|---|---|
| Voce la calitate ridicată | Opus mono, 48 kHz, țintă 48 kbps | Opus mono, 48 kHz, țintă 48 kbps |
| Video pe o conexiune rapidă | Până la 720p și aproximativ 24 fps | Până la 720p și 20 fps |
| Imagine economică | Cel mult 320 × 240, 5 fps | Cel mult 320 × 240, 5 fps |

Valorile sunt limite, nu garanții. Camera trebuie să ofere modul 1280 × 720. Rezultatul depinde de dispozitiv, lumină, mișcare, încărcarea releului, latență și pierderea pachetelor. Rețeaua poate provoca pauze. [Vezi testele și limitele măsurătorilor](AUDIT-0.66.49.md).

## Traficul pe date mobile

Cu două camere active, fiecare trimițând imagini de aproximativ 40 KB la 20–24 fps, traficul video cumulat ar fi de aproximativ **96–115 MB pe minut** pe fiecare telefon, înainte de audio și de datele suplimentare ale protocoalelor. Traficul real poate fi mai mic sau mai mare. Operatorul poate aplica tarife. Folosește un releu care permite traficul necesar.

<p>
<img src="docs/call-0.66.49-dark.png" width="300" alt="Configurarea apelurilor prin internet în tema întunecată">
<img src="docs/call-0.66.49-light.png" width="300" alt="Configurarea apelurilor prin internet în tema luminoasă">
</p>

Capturile folosesc date simulate. Adresa afișată este un exemplu. [Cum continui prin MQTT un apel întrerupt](VERSIUNE-0.66.48.md)
