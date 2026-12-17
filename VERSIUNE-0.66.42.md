# Messenger 0.66.42 pentru Android · Apeluri, fișiere mari și conversații

[APK Android de test](https://raw.githubusercontent.com/lwxifer10000/Messenger-/downloads/0.66.42/Messenger-v0.66.42.apk) · [SHA-256](https://raw.githubusercontent.com/lwxifer10000/Messenger-/downloads/0.66.42/SHA256SUMS-0.66.42.txt) · [Surse Messenger](https://github.com/lwxifer10000/Messenger-/tree/v0.66.42) · [Surse SimpleX Chat 7.1.7](https://github.com/simplex-chat/simplex-chat/tree/v7.1.7)

Actualizează **ambele telefoane** și fă o copie de siguranță înainte de instalare. Este o versiune de test. Dacă depinzi de RCS sau de primirea tuturor tipurilor de MMS, păstrează deocamdată aplicația SMS implicită actuală.

## Conversații mai compacte

<img src="test/goldens/messenger-attachments-dark.png" width="245" alt="Meniul de atașamente în tema întunecată">
<img src="test/goldens/messenger-attachments-light.png" width="245" alt="Atașamente în tema deschisă">
<img src="test/goldens/messenger-sms-unified-dark.png" width="245" alt="Conversații și SMS simulate">

Cardurile, butoanele, rândurile și ferestrele folosesc spațieri comune mai mici. Pictograma aplicației rămâne cea originală. Lista de contribuitori a fost scoasă din Setări. Creditele și licențele din proiect se păstrează.

- **+ → Poziția mea** cere GPS doar la apăsare. Verifică precizia și destinatarul înainte de trimitere. Poți folosi **Lipește GPS** cu o pereche de coordonate, inclusiv fără internet. Mesajul conține un singur punct. Deschiderea unei hărți depinde de aplicația instalată și de hărțile disponibile.
- **Emoji** conține 144 de simboluri în șase categorii și o listă de recente. Trimite un singur simbol pentru animația mare. Apasă pe el ca să o revezi. Mișcarea este locală, cu expresii desenate și efecte pe simboluri Unicode, și respectă setarea pentru mișcare redusă.

![Exemple de emoji animate în Messenger](docs/emoji-0.66.42.gif)

## Transferul unui fișier mare

1. Deschide conversația directă cu un contact care ți-a răspuns și este conectat local. Alege **+ → Fișier**, inclusiv pentru un videoclip mare.
2. Verifică numele și dimensiunea, apoi apasă săgeata de trimitere. Destinatarul are trei minute să deschidă conversația, să apese butonul de descărcare și să aleagă unde salvează.
3. Păstrează aplicațiile deschise și legătura activă. Așteaptă confirmarea. Dacă transferul mare se întrerupe, verifică destinația și pornește din nou. Se poate transfera un singur fișier mare odată.

| Legătură | Limita acestei versiuni |
|---|---|
| LAN, Wi-Fi Direct, Wi-Fi Aware | Se pot depăși 2 GB. Este necesar ca furnizorul Android să raporteze dimensiunea și ambele sisteme de fișiere să suporte fișierul. |
| Bluetooth direct, inclusiv L2CAP | Cel mult 2.000.000.000 de octeți. Fișierele mari pot dura mult. |
| Galerie, atașamente obișnuite și grupuri | 20 MiB pe fișier. Pentru fișierele mai mari folosește selectorul de fișiere într-o conversație directă. |
| Meshtastic | Text, poziții și miniaturi mesh compatibile. Fără documente mari. |
| SMP, MQTT și SMS | Fără transport de documente în această implementare. |
| MMS experimental | Mesaj complet de cel mult 1 MiB, limitat și de operator. În lipsa unei limite raportate se folosesc 300 KiB. |

Fișierele mari circulă în blocuri criptate. Nu se încarcă integral în memorie, nu sunt păstrate ca atașamente în istoricul Messenger și nu sunt retransmise automat prin alt serviciu. Dacă Wi-Fi cade în timpul unui transfer peste 2 GB, transferul se oprește.

## Apeluri audio și video

- Pe Wi-Fi local am modificat pornirea și recuperarea microfonului, redarea Opus și gestionarea cadrelor video. Calitatea se adaptează conexiunii. La 720p pe LAN rapid, intervalul minim de captură este 42 ms, aproximativ 24 cadre pe secundă. Rezultatul efectiv depinde de telefon și rețea.
- Apasă **Difuzor** pentru a schimba ieșirea audio. Pe Android 8 sau ulterior, dacă dispozitivul permite Picture-in-Picture, apasă pictograma ferestrei mici din apelul activ. Din fereastra mică poți opri microfonul sau încheia apelul.
- Apasă miniatura video pentru a schimba imaginea principală. Dacă ambele axe sunt inversate, folosește rotația la 180°. Rotația afectează și transmisia. Oglindirea camerei frontale afectează doar previzualizarea proprie și este oprită inițial.
- Pentru apeluri între rețele, pe ambele telefoane Android ARM64 activează **Setări → Rețea → Date mobile de rezervă**. La prima asociere conectează telefoanele local și la internet. Din profilul contactului activează **Apeluri prin SimpleX** pe fiecare dispozitiv. Începe apelul audio și activează camera când dorești.
- SimpleX transmite invitația criptată. După răspuns, WebRTC transportă vocea și imaginile. Nu este necesară aplicația SimpleX Chat. Modul direct folosește Cloudflare STUN și permite contactului să afle IP-ul tău. Unele rețele mobile necesită un server TURN prin TLS configurat de utilizator. În modul exclusiv prin TURN, lipsa releului oprește apelul. Apelurile configurate prin MQTT rămân o opțiune separată.

## SMS în lista principală

În **Setări → SMS / MMS** poți alege Messenger ca aplicație implicită și acorda accesul SMS. Conversațiile recente apar în lista principală cu eticheta SMS. Pentru istoricul complet, dosare și MMS deschide aceeași secțiune din Setări. Folosește **Conversație nouă → SMS nou** pentru a alege un număr din agenda telefonului.

În profilul contactului deschide **Apeluri SIM și SMS**. Salvează numărul și activează separat **SMS automat de rezervă** dacă accepți tarifele operatorului și lipsa criptării de la un capăt la altul. Alegerea se aplică numai textelor directe noi, cu SIM-ul implicit confirmat, când telefonul nu are internet și nu vede vecini locali. Nu se aplică grupurilor, citatelor, pozițiilor, fișierelor sau mesajelor vechi din coadă. „Predat sistemului Android” nu confirmă livrarea. Dacă rezultatul este incert, verifică istoricul SMS înainte de a retrimite.

## Audit și proveniență

Au trecut 933 de teste Flutter și 198 de teste JVM. Analiza Dart nu a găsit probleme. Am verificat semnătura APK-ului, cele 24 de resurse ale pictogramei și lista de permisiuni față de 0.66.41.

[Raportul de audit](AUDIT-0.66.42.md) descrie și verificările pe dispozitive care lipsesc. Probele automate au folosit date simulate și conexiuni locale.

Pachetul folosește același certificat de test ca 0.66.41. Codul aplicației a fost recompilat cu resurse și biblioteci precompilate din Ripplo 0.64.0. Motorul SimpleX Chat 7.1.7 și biblioteca [WebRTC pentru Android](https://github.com/webrtc-sdk/android) 144.7559.15 sunt incluse pentru ARM64. Vezi [licențele WebRTC](android/app/src/main/assets/WEBRTC-LICENSES.txt). Verificarea APK-ului nu a identificat servicii Google Play sau Firebase.
