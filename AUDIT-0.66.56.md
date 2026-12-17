# Verificarea orientării și a tranzițiilor video în Messenger 0.66.56

## Ce am găsit în 0.66.55

La trecerea de la JPEG la H.264 și între rezoluțiile H.264, aplicația ștergea previzualizarea și închidea camera înainte să pornească noul profil. Pe telefonul interlocutorului, schimbarea rezoluției elibera suprafața de redare și pornea un decodor nou. Aceste operații se executau pe ambele tipuri de rețea.

Decodorul putea afișa un cadru mai vechi în timp ce primea un cadru nou. Interfața folosea orientarea ultimului cadru trimis la decodor, fără a verifica marcajul temporal al imaginii afișate sau dacă Android schimbase deja axele texturii. Nu am putut stabili pe un dispozitiv fizic care dintre aceste mecanisme a produs rotația raportată.

## Captură și redare

- CallLens păstrează dispozitivul Camera2 și orientarea senzorului în timpul schimbării profilului. La oprirea camerei sau la schimbarea obiectivului se închide dispozitivul. Android reconfigurează în continuare sesiunea de captură când se schimbă ieșirile.
- Pe dispozitivele care permit acest lucru, aplicația dezactivează rotirea și decuparea automată Camera2 pentru ambele formate. Rotația decodorului este setată explicit la zero. Messenger trimite în continuare orientarea împreună cu fragmentele autentificate.
- La recepție, aplicația asociază orientarea cu timpul de prezentare al imaginii, cu un istoric limitat la 32 de poziții. Interfața rezervă un dreptunghi de 9:16 pentru portret sau 16:9 pentru peisaj și ține cont de rotația aplicată deja texturii de Android.
- Suprafața de redare poate rămâne aceeași. Decodoarele cu redare adaptivă pot reutiliza configurația pentru rezoluții compatibile, cu spațiu rezervat pentru cel mult o treaptă suplimentară. Dacă această configurație e refuzată, aplicația reîncearcă fără prealocare.
- Dacă lipsește o imagine necesară decodării, receptorul poate cere un nou cadru complet prin canalul video criptat, cel mult de două ori pe secundă. Solicitarea este ignorată de versiunile vechi și nu poate porni o cameră oprită.

## Rezultate

În simularea cu două instanțe, am folosit pachetele criptate și confirmările aplicației. Am simulat camera, decodorul, o întârziere la reconfigurare și o scădere a bugetului de transmisie de la 14,4 la 8,5 Mbps.

| Scenariu | Succesiune afișată | Porniri ale camerei | Goliri ale imaginii | Orientări incorecte |
|---|---|---:|---:|---:|
| Wi-Fi local | Full HD → QHD → UHD → Full HD | 1 | 0 | 0 |
| Date mobile | Full HD → QHD → UHD → Full HD | 1 | 0 | 0 |

Rezultatele descriu starea interfeței în simulare. Un cadru păstrat pe ecran poate fi vizibil mai mult timp decât un cadru obișnuit. Testul nu măsoară latența reală a senzorului, a rețelei sau a ecranului. Pe unele telefoane reconfigurarea poate produce în continuare o scurtă ezitare.

- Au trecut 1.037 de teste Flutter și 228 de teste JVM. Testele interfeței includ trecerea pe Full HD cu redare întârziată, rotația deja aplicată, revenirea la SD și rotirea efectivă a telefonului simulat.
- Cele 13 probe FFmpeg au folosit 1.044 de cadre H.264, de la SD până la UHD. Am verificat cele patru orientări în metadate, integritatea fluxurilor după criptare, ordinea inversată a fragmentelor, rezoluțiile, temporizarea și numărul de cadre decodate. Testele se pot repeta cu `flutter test tool/verify_call_avc_test.dart` și `flutter test tool/verify_call_switch_test.dart`.
- Analiza Dart pentru lib, test, tool/simplex și ambele instrumente de verificare video a trecut fără probleme.

## Pachetul Android

APK-ul de test are codul 6656 și același certificat de test ca 0.66.55. Permisiunile și cele 24 de resurse ale pictogramei au rămas neschimbate. Verificarea DEX nu a identificat referințe la Google Play Services, Google Play sau Firebase. D8 a avertizat că din biblioteca Android de referință lipsesc unele superclase Java. Pachetul păstrează resurse și biblioteci precompilate din Ripplo 0.64.0, SimpleX Chat 7.1.7 și WebRTC SDK 144.7559.15.

Testele nu au inclus două telefoane fizice, variantele de Camera2 și MediaCodec ale producătorilor sau rețele mobile reale.

SHA-256 pentru APK

```text
c81a77285dd1b9ca26dc5de25e1fb0ad40fad9f3eb1c823256ab075251e40b70
```
