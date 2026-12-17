# Messenger 0.66.57 · Verificarea tranzițiilor video

## Ce a provocat schimbările dese

În versiunea 0.66.56, măsurătorile favorabile se acumulau chiar dacă următoarea rezoluție nu era încă posibilă. Un singur vârf de viteză putea declanșa trecerea la QHD. Următoarea măsurătoare o putea anula. O scădere la nivelul SD între două fragmente putea opri codarea H.264 și reporni camera în modul JPEG.

În 0.66.57, fiecare creștere necesită măsurători favorabile consecutive pentru aceeași combinație de rezoluție și frecvență. O legătură cu imagini livrate regulat poate suporta până la două măsurători ușor sub prag. Când scăderea este mare, coada de transmisie este ocupată sau telefonul destinatar își retrage suportul pentru profil, această toleranță dispare. Limitele termice și ale bateriei rămân active.

Am repetat o serie de 61 de măsurători la pragul QHD, începând de la Full HD. La fiecare șase măsurători, cinci indicau 10.990 kbps și una 11.010 kbps. Durata dus-întors a fost de 45 ms. **0.66.56 a schimbat rezoluția de opt ori, iar 0.66.57 a rămas la Full HD.** Alte teste verifică promovarea când viteza rămâne suficientă și coborârea când scăderea persistă.

## Intervale între cadre în simulare

Am măsurat timpul dintre ultimul cadru al profilului anterior și primul cadru predat decodorului simulat pentru noul profil. Pentru JPEG, am folosit actualizarea imaginii primite. Valorile sunt în milisecunde. Fiecare celulă reprezintă o singură tranziție.

| Rută simulată | Versiune | JPEG → Full HD | Full HD → QHD | QHD → 4K | 4K → Full HD |
|---|---|---:|---:|---:|---:|
| Wi-Fi local | 0.66.56 | 249 | 200 | 240 | 230 |
| Wi-Fi local | 0.66.57 | 218 | 159 | 152 | 231 |
| Date mobile | 0.66.56 | 238 | 230 | 231 | 231 |
| Date mobile | 0.66.57 | 198 | 148 | 148 | 233 |

Pentru cele patru creșteri de rezoluție în H.264, media a scăzut de la 225,25 la 151,75 ms. La coborârea bruscă spre Full HD nu am observat o îmbunătățire. Pe ambele rute, simularea a înregistrat o singură pornire a camerei, zero goliri ale imaginii și zero rotații greșite. Un cadru păstrat mai mult timp poate fi perceput ca o ezitare.

Am folosit codul de transmisie, criptare, reasamblare și feedback al aplicației, cu temporizatoare reale. Am înlocuit camera și decodorul cu simulări. Pentru ambele versiuni am alocat 50 ms configurării codorului, 25 ms pornirii și 55 ms inițializării decodorului. În 0.66.57, primele 50 ms pot coincide cu transmisia curentă. Am folosit aceleași valori pentru ambele rute, cu un buget inițial de 14,4 Mbps redus la 8,5 Mbps după 4K. Cifrele ilustrează efectul acestei suprapuneri. Nu am măsurat ecrane fizice, latența camerelor, rețele de operator sau performanța serverelor.

## Captură, recepție și transport

- Android poate configura în fundal un singur codor suplimentar, fără a deschide altă cameră. Nu trimite imagini către ambele codoare. Pregătirea se omite când dispozitivul are puțină memorie, este în economisire de energie, raportează încălzire moderată sau nu declară suport pentru două instanțe. După 240 ms aplicația poate continua cu pornirea obișnuită. Un codor nefolosit expiră după 800 ms de la pregătire.
- Ultima imagine în curs de trimitere se poate termina înainte de creșterea rezoluției. Oprirea camerei, suspendarea și coborârea calității au prioritate. Decodorul poate aștepta până la 8 ms pentru primul cadru după reconfigurare.
- La recepție, un cadru dependent poate aștepta ultimul fragment al cadrului complet anterior. Aplicația păstrează doar succesorul imediat. Dacă lipsesc mai multe cadre, receptorul poate cere din nou un cadru complet. Verificarea autenticității și protecția împotriva redării repetate rămân active.
- Pentru WebRTC, aplicația folosește notificarea de eliberare a cozii. Poate păstra cel mult un mesaj video timp de 30 ms înainte de trimitere. Nu repetă o tentativă deja efectuată. Închiderea canalului anulează mesajul în așteptare. Sunetul și transferurile de fișiere nu așteaptă în această coadă.

## Alternativa Signal

[RingRTC](https://github.com/signalapp/ringrtc) este biblioteca de apeluri Signal, construită pe WebRTC. În această versiune, apelurile Messenger negociate prin SimpleX folosesc un canal de date WebRTC. Captura, codarea și criptarea cadrelor rămân în Messenger. Wi-Fi local și MQTT își păstrează propriile rute.

Trecerea la o pistă video WebRTC nativă ar permite motorului să gestioneze direct adaptarea fluxului și ordonarea pachetelor. Ar necesita negocierea funcției între telefoane, validarea descrierilor de sesiune pentru video, integrarea camerei și a redării, verificarea autentificării și criptării, păstrarea modului numai prin releu și revenirea la transportul actual la nevoie. 0.66.57 nu include RingRTC și nu folosește serverele Signal.

## Verificări

- Au trecut 1.045 de teste Flutter și 233 de teste JVM. Acestea acoperă inclusiv raportările întârziate, pierderea de fragmente, limitarea termică, oprirea camerei și expirarea mesajelor video. Analiza Dart pentru lib, test, tool/simplex și cele trei instrumente video a trecut fără probleme.
- `flutter test tool/verify_call_switch_test.dart` reproduce cele două scenarii de tranziție. Pentru comparație am folosit aceleași simulări cu modulele call_video și call_avc din eticheta v0.66.56, fără a cere pregătirea în paralel în acea versiune.
- `flutter test tool/verify_call_pressure_test.dart` verifică pragul QHD, oprirea camerei în timpul pregătirii, expirarea pregătirii și situația unui telefon cu un singur codor. Ultimele două scenarii includ trecerea directă de la Full HD la SD.
- `flutter test tool/verify_call_avc_test.dart` a verificat prin FFmpeg 1.044 de cadre H.264 în 13 combinații de rezoluție și frecvență, de la SD la 4K. Probele au inclus criptarea, reasamblarea și decodarea.

## Pachetul Android

APK-ul de test are codul 6657 și același certificat de test ca 0.66.56. Semnăturile v2 și v3 au fost verificate. Permisiunile și resursele pictogramei au rămas neschimbate. Verificarea DEX nu a identificat referințe la Google Play Services, Google Play sau Firebase. D8 a avertizat că din biblioteca Android de referință lipsesc unele superclase Java. Pachetul păstrează resurse și biblioteci precompilate din Ripplo 0.64.0, SimpleX Chat 7.1.7 și WebRTC SDK 144.7559.15.

SHA-256 pentru APK

```text
72ae555930b47551c5ea684e34a863fd1befa886bab1f5a01def329bb7c6fa7a
```
