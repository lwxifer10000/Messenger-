# Messenger 0.66.50 pentru Android · Apeluri pe conexiuni fluctuante

[APK de test](https://raw.githubusercontent.com/lwxifer10000/Messenger-/downloads/0.66.50/Messenger-v0.66.50.apk) · [Sume SHA-256](https://raw.githubusercontent.com/lwxifer10000/Messenger-/downloads/0.66.50/SHA256SUMS-0.66.50.txt) · [Surse](https://github.com/lwxifer10000/Messenger-/tree/v0.66.50) · [Teste și limite](AUDIT-0.66.50.md)

Fă o copie de siguranță înainte de instalare. Pentru îmbunătățiri în ambele sensuri, actualizați ambele telefoane. Integrarea SimpleX pentru Android necesită ARM64.

## Ce se schimbă în apel

**Voce.** Dacă două pachete de voce ajung în ordine inversă prin internet, Messenger poate recupera sunetul original al celui întârziat. Aplicația așteaptă cel mult 18 ms când observă că lipsește exact un pachet și mai are timp înainte de redare. Pachetele sosite în ordine trec direct la decodare. Dacă pachetul întârzie prea mult, Opus poate estima sunetul pentru golul scurt.

**Imagine.** Messenger adaptează compresia camerei Android la ritmul transmisiei prin WebRTC sau MQTT. Într-o scenă aglomerată pot dispărea unele detalii fine pentru a păstra mișcarea fluidă și a lăsa loc vocii. Când imaginea devine mai simplă, camera poate crește din nou calitatea. Pentru rezoluția maximă, lasă modul **Automat** activ.

| Rută | Limită video | Țintă audio maximă |
|---|---|---|
| SimpleX pentru semnalizare, WebRTC pentru voce și imagine | 720p, aproximativ 24 fps | Opus mono, 48 kHz, 48 kbps |
| MQTT prin releu TLS comun | 720p, 20 fps | Opus mono, 48 kHz, 48 kbps |

Limitele sunt aceleași ca în 0.66.49. Calitatea efectivă depinde de telefon, de viteza rețelei și de releu. Apelurile cu ambele camere active pot consuma peste 100 MB pe minut. Pentru a reduce traficul în ambele sensuri, activați amândoi modul **Economic**.

## Cum urmărești conexiunea

Apasă pe durata apelului pentru a deschide detaliile. Rândul **Pachete audio** apare după prima inversare corectată sau primul gol detectat.

- **Recuperate** arată câte pachete întârziate au putut fi redate în ordinea corectă.
- **Lipsă** arată câte pachete nu au ajuns la timp. Un pachet lipsă poate trece neobservat dacă Opus compensează golul.
- **Video** indică ritmul transmisiei și recepției. Telefonul poate afișa mai puține cadre.

<p>
<img src="docs/call-0.66.50-dark.png" width="270" alt="Detalii WebRTC în tema întunecată">
<img src="docs/call-0.66.50-light.png" width="270" alt="Detalii MQTT în tema luminoasă">
</p>

Capturile folosesc date simulate. [Configurarea apelurilor și consumul de date](VERSIUNE-0.66.49.md) · [Continuarea apelului prin MQTT](VERSIUNE-0.66.48.md)
