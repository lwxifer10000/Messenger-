# Messenger 0.66.52 · Verificări și limite

## Orientare și microfon

În 0.66.51, funcția care pregătea metadatele cadrului adăuga două sferturi de tură peste orientarea calculată din senzor și ecran. Această rotație suplimentară afecta atât previzualizarea, cât și imaginea trimisă. Am eliminat-o. Testul JVM acoperă cele 32 de combinații dintre patru orientări ale senzorului, patru rotații ale ecranului și cele două camere. Acest test nu poate detecta un senzor care raportează informații greșite.

Un nivel de intrare sub 0,003 putea genera avertismentul de microfon chiar și când soseau mostre valide. Acum aplicația verifică absența semnalului după reîncercarea capturii. Testele acoperă vocea slabă, semnalul zero, microfonul dezactivat și blocarea citirii. O captură de ecran nu poate confirma dacă microfonul fizic funcționa.

## Calitate pe Wi-Fi local

Aplicația estima debitul din timpul dus-întors al unui pachet de aproximativ 16 KiB. La 70 ms rezultau circa 1,88 Mbps, suficienți doar pentru nivelul video minim în versiunea veche. Măsurarea se putea repeta abia după două minute. Acesta este un exemplu de calcul. Captura arată o rezoluție de 320 × 180 și o țintă audio de 24 kbps, dar nu conține istoricul rețelei.

În regimul normal de energie, la fiecare ciclu de aproximativ cinci secunde, aplicația verifică dacă prin legătura locală au fost trimise cadre video în ultimele cinci secunde. Atunci extinde pachetul de control existent la 16, 32 sau 48 KiB de date de probă, în funcție de debitul estimat anterior. Încărcarea suplimentară maximă este de aproximativ 79 kbps pe direcție. Sonda mai mare reduce influența întârzierii fixe. Estimarea include încă întârzierile de procesare și de rețea. Apelurile prin MQTT și WebRTC își păstrează propria adaptare.

| Nivel automat pe Wi-Fi | Condiții pentru o cameră 720p |
|---|---|
| 1280 × 720 | HD negociat, cel puțin 8 Mbps estimați și timp dus-întors între 1 și 80 ms |
| 640 × 360 | Cel puțin 2 Mbps și timp dus-întors sub 150 ms, dacă HD nu este disponibil |
| 320 × 180 | Legătură video disponibilă de la 600 kbps și sub 350 ms, când condițiile de mai sus nu sunt îndeplinite |

Înainte de a urca un nivel, Messenger așteaptă trei evaluări favorabile ale stării apelului, la intervale de o secundă. Nu sunt necesare trei pachete de probă distincte. La 8 Mbps, ținta de compresie este de aproximativ 36,8 kB pe cadru HD, pentru aproximativ 15 cadre pe secundă. La viteze mai mari limita poate urca la aproximativ 24 cadre pe secundă. Ritmul efectiv depinde de conținut, de telefon și de rețea. Pierderile de pachete, o coadă de transmisie ocupată sau modul Economic pot reduce calitatea.

În testul JVM, am simulat răspunsuri de 70, 45, 30 și 210 ms. În testul Flutter cu două instanțe simulate, am aplicat debite corespunzătoare acestor timpi. Camera a trecut de la nivelul minim la SD și HD fără repornire, apoi a coborât la nivelul minim. Aceste rezultate verifică alegerea profilului. Nu reprezintă măsurători ale camerei fizice.

## Apeluri prin SimpleX

Opțiunea de continuare prin internet este activată implicit în modul direct și în modul exclusiv TURN. Sunt acoperite configurările existente fără câmpul de preferință, dezactivarea explicită, salvarea și redeschiderea setării. Configurările vechi nu disting între dezactivarea manuală și valoarea implicită veche. Un contact fără apeluri configurate nu primește automat acces.

Am conectat două instanțe Messenger folosind SimpleX Chat 7.1.7, un server SMP local și WebRTC prin aiortc. Am simulat pierderea legăturii locale și disponibilitatea datelor mobile. Am verificat deschiderea ambelor capete WebRTC, păstrarea apelului, a cronometrului și a capturii fără o nouă sonerie. Proba nu a folosit rețele mobile reale sau un serviciu TURN public.

## Verificarea versiunii Android

Au trecut 1.005 teste Flutter și 217 teste JVM. Analiza Dart pentru lib, test și tool/simplex a trecut fără probleme. Cele două capturi ale setării au fost generate separat.

Pachetul Android de test are codul 6652 și același certificat de test ca 0.66.51. Nu s-au adăugat permisiuni. Cele 24 de resurse ale pictogramei au rămas identice. Verificarea DEX nu a identificat referințe la Google Play Services, Google Play sau Firebase.

D8 a avertizat că din biblioteca Android de referință lipsesc unele superclase Java. Fișierul classes6.dex din APK corespunde celui compilat. Pachetul păstrează resurse și biblioteci precompilate din Ripplo 0.64.0, SimpleX Chat 7.1.7 și WebRTC SDK 144.7559.15.

Instalarea, rotația camerelor, sunetul și fluiditatea pe două telefoane fizice rămân de verificat. Pentru o probă, actualizați ambele telefoane, porniți un apel pe Wi-Fi local în modul Automat și verificați orientarea ambelor camere în portret și peisaj. Urmăriți rezoluția, cadrele pe secundă și timpul dus-întors timp de cel puțin 20 de secunde.

SHA-256 pentru APK

```text
40e51cb581590a9cf34671a7835178b6ed83fe187cf0a6ae5dc4a43777afcb13
```
