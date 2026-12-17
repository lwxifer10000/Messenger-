# Messenger 0.66.53 · Video adaptiv și FPS

## Cum se alege rezoluția

Apelul începe pe traseul existent pentru cadre JPEG, cu rezoluția adaptată până la HD 720p. În timpul negocierii, telefoanele compatibile anunță suportul pentru noul format. Aplicația verifică rezoluțiile camerei active, durata minimă a cadrului și capabilitățile encoderului hardware Android. Celălalt telefon comunică prin pachete autentificate rezoluțiile pe care le poate decoda și ritmul de recepție. Sunt eligibile doar rezoluțiile comune. Camera frontală și cea principală sunt evaluate separat.

| Profil suplimentar | Format | Ținta encoderului | Buget minim al rutei | Întârziere maximă dus-întors |
|---|---|---|---|---|
| Full HD | 1920 × 1080 | 3 Mbps | 8 Mbps | 200 ms |
| QHD | 2560 × 1440 | 5 Mbps | 11 Mbps | 140 ms |
| UHD | 3840 × 2160 | 8,5 Mbps | 12 Mbps | 100 ms |

Pe Wi-Fi local, bugetul provine din probele legăturii. Pe internet, este o limită internă stabilită după confirmări și variațiile întârzierii pe MQTT sau WebRTC. Nu măsoară direct viteza abonamentului. Aplicația verifică și câte cadre sunt expediate și primite în practică.

Pentru trecerea de la HD la primul profil superior sunt necesare patru evaluări favorabile, cu cel puțin 13 cadre pe secundă la ambele capete ale fluxului. Treptele următoare cer șase evaluări cu cel puțin 17 cadre pe secundă. Dacă ritmul scade sub 13 timp de trei evaluări sau se schimbă condițiile de rețea, profilul poate coborî. Aplicația renunță la profilurile superioare când confirmările întârzie peste 3,5 secunde. Schimbarea rețelei repornește evaluarea. Un profil care a produs o eroare de codare este exclus până la repornirea camerei.

## Captură, transmisie și redare

Camera2 trimite imaginea direct către suprafața encoderului hardware H.264 și către o previzualizare locală separată, de maximum 720p. La distanță, decodorul hardware desenează pe o suprafață Android. Rezoluția din indicator descrie transmisia proprie. Dimensiunea fizică a ecranului și cea a previzualizării pot fi mai mici.

Un cadru comprimat poate ocupa cel mult opt fragmente de câte 56.000 de octeți utili. Fiecare fragment este protejat separat de mecanismul AES-GCM existent al apelului. Receptorul acceptă reordonarea în cadrul aceleiași imagini. Păstrează cel mult o imagine incompletă și trei imagini în așteptarea decodării. După pierderea unei imagini de referință, redarea așteaptă un cadru independent. Poate apărea o scurtă pauză. Modul Economic, închiderea camerei și ieșirea din apel opresc transmisia la rezoluție mare.

Valorile FPS sunt calculate din numărul de cadre întregi pe intervalul efectiv dintre două actualizări, de regulă o secundă. La trimitere se numără cadrele acceptate integral de transport. La primire se numără cadrele JPEG autentificate și acceptate sau cadrele H.264 eliberate pentru redare de decodor. FPS nu reprezintă frecvența ecranului. Indicatorul apare în apelul deschis, inclusiv la recepție fără camera proprie.

## Probe

- Testele de adaptare acoperă capabilități diferite ale telefoanelor, confirmări vechi, rețea schimbată, încetinirea receptorului, eroarea encoderului și revenirea la profiluri mai mici.
- Un test separat cu o interfață Android simulată și pachete criptate în ambele direcții a trecut prin Full HD, QHD și UHD. La reducerea bugetului la 8 Mbps a revenit la Full HD, apoi la JPEG în modul Economic. Frecvența observată în simulare nu prezice performanța unui telefon.
- Am generat câte 48 de cadre H.264 cu FFmpeg și libx264 la fiecare rezoluție nouă. Am fragmentat, criptat și decriptat cadrele, apoi am predat fragmentele în ordine inversă. Cele trei fluxuri reconstruite au fost identice octet cu octet cu sursele. FFprobe a decodat toate cele 144 de cadre la rezoluțiile inițiale. Proba poate fi repetată cu `flutter test tool/verify_call_avc_test.dart` pe o mașină cu FFmpeg, libx264 și FFprobe.
- Proba cu un server SMP local, SimpleX Chat 7.1.7 și WebRTC prin aiortc a păstrat apelul la pierderea simulată a rețelei locale. Aceasta verifică trecerea pe internet independent de proba de rezoluție.
- Verificările interfeței includ recepția fără camera locală, actualizarea FPS, schimbarea rutei și comutarea în modul Economic. Capturile cu valori simulate arată ambele teme.

## Pachet și limite

Au trecut 1.013 teste Flutter și 219 teste JVM. Analiza Dart pentru lib, test, tool/simplex și verificarea H.264 a trecut fără probleme.

APK-ul Android de test are codul 6653 și același certificat de test ca versiunea 0.66.52. Permisiunile și cele 24 de resurse ale pictogramei au rămas neschimbate. Verificarea DEX nu a identificat referințe la Google Play Services, Google Play sau Firebase. Noua cale video folosește MediaCodec din Android. Disponibilitatea și implementarea codec-ului hardware depind de producător.

D8 a avertizat că din biblioteca Android de referință lipsesc unele superclase Java. Fișierul classes6.dex din APK corespunde celui compilat. Pachetul păstrează resurse și biblioteci precompilate din Ripplo 0.64.0, SimpleX Chat 7.1.7 și WebRTC SDK 144.7559.15.

Nu am verificat instalarea și capturarea efectivă cu două telefoane fizice, încălzirea în timpul apelurilor lungi sau funcționarea UHD pe un operator mobil ori pe un releu public. O cameră care permite înregistrări 4K poate limita rezoluția în apelurile cu previzualizare și codare simultane. Reconfigurarea camerei poate produce scurte întreruperi video. La viteze insuficiente, imaginea poate coborî sub SD pentru a proteja vocea.

SHA-256 pentru APK

```text
bb2ee2ad55f6ebffd625ac20b0aa5cd433d2d2d85c2a4be38477cf8d243c703a
```
