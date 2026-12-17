# Messenger 0.66.54 · Adaptarea numărului de cadre pe secundă

## Ce s-a schimbat

Versiunea 0.66.53 configura encoderul pentru 24 FPS și avansa timpul de prezentare al decodorului cu 41.667 de microsecunde pe cadru. Camera solicita o frecvență de cel mult 30 FPS. În 0.66.54, cele două telefoane negociază posibilitatea de a folosi 30 și 60 FPS printr-o extensie a apelului. Fără confirmare bilaterală, Messenger păstrează formatul anterior al cadrelor și al rapoartelor.

Pe Android 10 sau mai recent, Messenger interoghează Camera2 și MediaCodec pentru fiecare combinație de rezoluție și frecvență. Verifică intervalele de expunere, durata minimă a cadrelor atât pentru encoder, cât și pentru previzualizare, suportul hardware H.264 și limitele de debit. Dacă Android nu publică durata minimă, aplicația verifică rezultatele efective. Un mod de filmare cu viteză mare disponibil exclusiv în aplicația producătorului poate fi indisponibil într-un apel.

Telefonul care primește imaginea raportează profilurile acceptate de decodor și numărul de cadre eliberate pentru redare. Rapoartele sunt protejate de criptarea autentificată a apelului. Marcajul de frecvență face parte din fiecare fragment criptat. Receptorul respinge fragmentele cu marcaje contradictorii și actualizează timpul de prezentare după frecvența selectată. Aceeași suprafață Android poate reda atât 30, cât și 60 FPS. Flutter actualizează referința la suprafață doar dacă se schimbă textura, geometria sau orientarea.

## Condiții pentru adaptare

La rezoluția curentă, Messenger încearcă 30 FPS dacă ambele dispozitive permit această frecvență. Pe o legătură stabilă, aplicația încearcă mai întâi rezoluția superioară disponibilă. Trecerea de la 30 la 60 FPS cere șase evaluări consecutive cu rapoarte noi, cel puțin 26 FPS trimise și primite, timp dus-întors de cel mult 100 ms și spațiu suficient pentru transmisie. La fiecare treaptă este necesar ca telefonul să poată reveni și la 30 FPS.

| Imagine | Țintă H.264 la 30 FPS | Țintă H.264 la 60 FPS | Buget minim pentru încercarea la 60 FPS |
|---|---:|---:|---:|
| SD 640 × 360 | 0,6 Mbps | 0,9 Mbps | 3,2 Mbps |
| HD 1280 × 720 | 1,6 Mbps | 2,4 Mbps | 8 Mbps |
| Full HD 1920 × 1080 | 3 Mbps | 4,5 Mbps | 10 Mbps |
| QHD 2560 × 1440 | 5 Mbps | 6,5 Mbps | 12 Mbps |
| UHD 3840 × 2160 | 8,5 Mbps | 10 Mbps | 14,4 Mbps |

Pe Wi-Fi local, valorile disponibile sunt estimate prin probe. Pe internet, aplicația folosește un buget intern adaptat la răspunsurile și stabilitatea legăturii. O rută MQTT rapidă are un plafon de 12 Mbps și poate încerca 60 FPS până la QHD. La 4K pe MQTT, limita este de 30 FPS. WebRTC poate atinge un buget de 14,4 Mbps și permite o încercare la 4K și 60 FPS. Valorile nu garantează debitul conexiunii sau performanța camerei.

Când există o sesiune Camera2 compatibilă, trecerea între 30 și 60 FPS ajustează cererea de captură și debitul encoderului fără închiderea camerei. Dacă o sesiune rapidă eșuează, aplicația reîncearcă la 30 FPS. Dacă nici acest profil nu funcționează, poate reveni la 24 FPS sau la transmisia JPEG. Schimbarea rezoluției poate necesita reconfigurarea camerei.

Două evaluări consecutive sub 46 FPS sau fără rapoarte noi, refuzul transmisiei ori pierderea rezervei de bandă determină coborârea de la 60 FPS. Aplicația așteaptă înainte să încerce din nou. La 30 FPS, trei evaluări sub 20 FPS sau cu transmisia aglomerată pot reduce suplimentar ritmul. Lipsa confirmărilor peste 3,5 secunde anulează profilul AVC. Schimbarea tipului conexiunii repornește evaluarea. Economisirea bateriei sau presiunea termică moderată limitează frecvența la 30 FPS. La presiune termică severă, aplicația limitează frecvența la 24 FPS.

## Rezultatele verificărilor

- Într-un apel Full HD simulat, cu interfața camerei și a decodorului simulate și rapoarte criptate între două instanțe, ținta a trecut de la 30 la 60 și înapoi la 30 FPS. La ținta de 60 FPS s-au numărat 51–52 FPS la trimitere și la primire. Când bugetul a scăzut de la 14,4 la 8,5 Mbps, ritmul a revenit la 26 FPS pentru ținta de 30. A fost deschisă o singură sesiune de captură H.264. Comutarea pe Economic a readus fluxul JPEG.
- Cele 13 probe H.264 au inclus 30 și 60 FPS la cele cinci rezoluții și 24 FPS la cele trei rezoluții superioare. Am generat 1.044 de cadre cu FFmpeg și libx264. După fragmentare, criptare, decriptare și reasamblare în ordine inversă a fragmentelor, fluxurile au fost identice octet cu octet. Am verificat temporizarea în antetul H.264, rezoluțiile și numărul de cadre decodate. Probele pot fi repetate cu `flutter test tool/verify_call_avc_test.dart`, cu FFmpeg, libx264 și FFprobe instalate.
- Testele dedicate acoperă negocierea cu versiuni vechi, limitarea impusă de receptor, schimbarea legăturii, suprasolicitarea, revenirea la frecvențe mai mici, respingerea rapoartelor repetate și redarea pe aceeași textură. Proba cu un server SMP local și WebRTC prin aiortc a verificat separat continuitatea apelului după pierderea simulată a conexiunii locale.

## Pachet și limite

Au trecut 1.023 de teste Flutter și 223 de teste JVM. Analiza Dart pentru lib, test, tool/simplex și verificarea H.264 a trecut fără probleme.

APK-ul Android de test are codul 6654 și același certificat de test ca versiunea 0.66.53. Permisiunile și cele 24 de resurse ale pictogramei au rămas neschimbate. Verificarea DEX nu a identificat referințe la Google Play Services, Google Play sau Firebase.

D8 a avertizat că din biblioteca Android de referință lipsesc unele superclase Java. Fișierul classes6.dex din APK corespunde celui compilat. Pachetul păstrează resurse și biblioteci precompilate din Ripplo 0.64.0, SimpleX Chat 7.1.7 și WebRTC SDK 144.7559.15.

Testele nu includ două telefoane fizice, comportamentul la încălzire pe termen lung, compatibilitatea fiecărei camere cu două suprafețe simultane, relee publice sau rețele 4G și 5G reale. Probele cu FFmpeg verifică integritatea fluxurilor. Măsurătorile din simulare nu stabilesc viteza maximă a unui telefon real.

SHA-256 pentru APK

```text
694a3e7ae77f6a650b454bf06f96b47b96350d17e258f55b0b708575bfb0f3a5
```
