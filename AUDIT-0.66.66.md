# Verificări tehnice pentru Messenger 0.66.66

## Setări WebRTC

La prima asociere SimpleX, un contact eligibil fără setări salvate primește profilul direct cu STUN Cloudflare și continuare Wi-Fi prin internet. Sunt păstrate verificările pentru identitatea contactului, permisiuni, modul exclusiv radio și acceptarea apelului. Dezactivarea memorează o alegere explicită pentru contact. Ștergerea contactului elimină preferințele.

Testele de repornire au evidențiat un separator de cale duplicat în citirea setărilor. Am corectat prefixul folosit la recuperarea preferințelor WebRTC și la curățarea rutelor SimpleX asociate. După repornire, cele patru teste verifică dezactivarea, STUN și continuarea Wi-Fi oprite, modul exclusiv TURN și o înregistrare TURN invalidă. În ultimul caz conectarea rămâne blocată pentru a evita expunerea adresei IP.

## Sunet și imagine

- Profil unic 1280 × 720, cu limita de captură calculată pentru camera selectată și modul de captură standard Android. Dacă o cameră refuză ritmul ridicat, aplicația reîncearcă o dată la 30 FPS.
- Între două rapoarte WebRTC trec aproximativ două secunde. Două eșantioane consecutive cu procesor sau rețea suprasolicitate reduc plafonul la 30 FPS. Cinci eșantioane favorabile permit revenirea la 60 FPS. Adaptarea la rețea folosește aceeași sesiune de cameră. Controlul de congestie poate livra un ritm mai mic.
- Plafon video de 6 Mbit/s și plafon Opus anunțat de 64 kbit/s. Vocea are prioritate la alocarea benzii. Negocierea păstrează parametrii de corecție a erorilor furnizați de WebRTC.

## Galerie și emoji

- Selectorul Android transmite aplicației informațiile fișierului. Pentru transferuri mari, procesul nativ reține adresa temporară a fișierului și trimite către Flutter doar un identificator opac și metadate. Transferul folosește blocuri criptate de 60 KiB. O singură trimitere în flux poate fi activă la un moment dat.
- Am verificat pragul de 20 MiB, dimensiunile de 1 999 999 999, 2 000 000 000 și 2 000 000 001 de octeți, refuzul fișierelor prea mari pe Wi-Fi, anularea la schimbarea chatului și selectarea unui fișier prin internet. Testul JVM al transferului direct a comparat SHA-256 pentru un flux sintetic de 2 147 483 719 octeți.
- Emojiurile trimise individual ocupă 52 × 52 de pixeli logici. Selectorul rămâne la 38 × 38. Testele acoperă oprirea animației, reluarea la atingere și reducerea mișcării.

## Rezultate

- Analiza statică Dart a trecut. Au trecut 988 de teste Flutter și 241 de teste JVM.
- [Testul local WebRTC](tool/webrtc/README.md) a conectat doi participanți Linux cu semnalizarea procesată prin clasele Kotlin din aplicație. Au trecut trei conexiuni de date și trei conexiuni audio-video bidirecționale, inclusiv cu adrese ICE primite separat. Testul STUN a folosit un serviciu local izolat.
- Cu sursa HD sintetică, ritmurile de decodare în cele două sensuri au fost de 59,0 și 59,2 FPS, 59,8 și 59,2 FPS, respectiv 58,6 și 59,4 FPS în ferestre de câte cinci secunde. Aceste măsurători caracterizează testul Linux.
- APK-ul a fost asamblat cu Flutter AOT, DEX recompilat și resursele și bibliotecile pachetului 0.66.65. Verificarea a confirmat semnătura cu același certificat de test, versiunea 6666, Android minimum 31, ABI exclusiv ARM64 și alinierea bibliotecilor la cel puțin 16 KiB. Verificarea DEX nu a găsit Firebase, Google Play Services sau biblioteci Google Play.

## Limite

Nu am avut două dispozitive Android fizice pentru a măsura camera, microfonul, afișarea pe Pixel 10a și legătura prin operator. Nu am testat în acest mediu selectorul Android cu un fișier real de 2 GB, STUN public sau un cont TURN extern. Un furnizor de fișiere care nu raportează corect dimensiunea poate împiedica transferul unui fișier mare. Unele rețele mobile necesită TURN.
