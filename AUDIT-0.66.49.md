# Messenger 0.66.49 · Verificarea apelurilor prin internet

## Ce limita calitatea

În 0.66.48, la trecerea pe o rută prin internet, telefonul intra automat în modul Economic. Acesta limitează transmisia la 320 × 240 și 5 cadre pe secundă. În plus, WebRTC raporta permanent zero pentru timpul dus-întors. Lipseau astfel măsurătorile cerute pentru activarea HD.

În 0.66.49, apelul pornește în modul Automat. Alegerea manuală a modului Economic se păstrează la schimbarea rețelei în același apel. SimpleX transportă semnalizarea, iar WebRTC transportă vocea și imaginea. Pe ruta MQTT, conținutul criptat trece prin releul comun.

## Măsurători locale

Am conectat două instanțe Messenger, cu ambele camere simulate active și sunet în ambele direcții. Am folosit două instanțe SimpleX Chat 7.1.7 cu un server SMP local și o conexiune WebRTC prin aiortc. Proba MQTT a folosit un server local Mosquitto 2.0.21 cu TLS. Am repetat același cadru JPEG de 1280 × 720, de 40.660 de octeți. Pentru sunet am folosit două tonuri sintetice, codificate și decodificate cu Opus.

Tabelul arată patru citiri consecutive la interval de o secundă pentru sensul A → B, după intrarea în HD. Timpul dus-întors include procesarea la destinatar.

| Rută | Cadre primite pe secundă | Timp dus-întors în ms | Țintă Opus |
|---|---|---|---|
| SimpleX cu WebRTC | 14, 24, 24, 24 | 14, 7, 12, 7 | 48 kbps |
| MQTT | 19, 20, 20, 20 | 39, 89, 61, 58 | 48 kbps |

În probele MQTT la 24 fps am observat scăderi de rezoluție și întreruperi audio. Am limitat această rută la 20 fps. Prin atingerea duratei apelului, utilizatorul poate vedea câte cadre pe secundă acceptă transportul la trimitere și câte validează aplicația la primire. Redarea pe ecran poate avea alt ritm.

Probele acoperă transmisia și decodarea audio în laborator. Nu am măsurat claritatea percepută a vorbirii, captarea camerei și a microfonului pe telefoane reale, decalajul complet până la redare sau stabilitatea pe 4G, 5G, TURN ori relee publice. Rezoluția și ritmul depind de cameră, detaliile scenei, capacitatea telefonului și rețea. [Ghidul apelurilor](VERSIUNE-0.66.49.md) include o estimare de consum pe date mobile.

## Adaptarea calității

- Vocea folosește Opus mono la 48 kHz, cu o țintă de până la 48 kbps pe internet. Pe o legătură bună, un pachet poartă 40 ms de sunet în loc de 60 ms. Pe legături slabe, Messenger reduce rata de biți și poate grupa din nou trei cadre audio.
- Pe canalul WebRTC criptat, receptorul confirmă periodic un cadru validat, returnând eticheta de autentificare de 16 octeți a acestuia. Expeditorul măsoară timpul cu propriul ceas monoton și păstrează cel mult 100 de înregistrări. Confirmările expiră și nu pot menține singure apelul activ. MQTT folosește mecanismul propriu de măsurare pe conexiunea folosită de apel.
- Messenger crește treptat calitatea după mai multe măsurători bune. La congestie reduce ritmul sau rezoluția pentru a proteja vocea. Camera adaptează compresia JPEG la dimensiunea cadrului, păstrând limita de 60.000 de octeți.

## Verificarea pachetului

Pachetul Android 0.66.49 are codul 6649 și același certificat de test ca 0.66.48. Cele 24 de resurse ale pictogramei sunt identice. Nu s-au adăugat permisiuni. Integrarea SimpleX pentru Android necesită ARM64.

Analiza Dart pentru lib, test și tool/simplex a trecut fără probleme. Au trecut 989 de teste Flutter și 211 teste JVM. Separat, au trecut cele două probe locale de transmisie și cele două probe vizuale ale panoului de apeluri.

D8 a avertizat că din biblioteca Android de referință lipsesc unele superclase Java. Am verificat că fișierul classes6.dex din APK corespunde celui compilat cu modificările native pentru cameră și WebRTC. Scanarea fișierelor DEX nu a găsit referințe la Google Play Services, Google Play sau Firebase. Pachetul păstrează resurse și biblioteci precompilate din Ripplo 0.64.0, SimpleX Chat 7.1.7 și WebRTC SDK 144.7559.15.

SHA-256 pentru APK

```text
e2599192ab1ca6ad8747c1d7d641efcaa0becb84a98d5fd0822ebf18196301df
```
