# Verificări tehnice pentru Messenger 0.66.63

## Mesaje și semnalizare

Pentru mesajele text eligibile către contacte asociate prin SimpleX, metoda `_routeMessage` încearcă mai întâi SMP. Coada de livrare așteaptă confirmarea autentificată. Dacă SMP nu poate prelua mesajul, ruta locală reutilizează identificatorul mesajului. Modul exclusiv radio își păstrează prioritatea. Versiunea folosește motorul existent SimpleX Chat 7.1.7 cu agentul SMP. Nu introduce XFTP.

La apelurile prin internet, SimpleX transmite invitația și negocierea inițială prin plicurile criptate Messenger. După acceptare se stabilește canalul de date WebRTC. Pe acesta se negociază sesiunea media prin schimbul ofertă/răspuns cu candidați ICE. Vocea și imaginea folosesc DTLS-SRTP între telefoane. Fluxurile media nu trec prin SMP. Apelurile locale pot negocia direct prin legătura Messenger.

## Android

- Am înlocuit RingRTC cu [WebRTC Android](https://github.com/webrtc-sdk/android), artefactul `io.github.webrtc-sdk:android-prefixed:150.7871.10`. Spațiul de nume al bibliotecii este `livekit.org.webrtc`. Apelurile individuale nu depind de LiveKit SFU, de tokenuri de cameră sau de un server administrat de utilizator.
- Motorul media rulează într-un serviciu Android privat în procesul `:directrtc`. Preferințele de negociere sunt Opus și VP8. Profilul de captură este 1280 × 720, maximum 30 FPS, cu plafon video de 3,5 Mbit/s. Debitul efectiv și rezoluția redată pot varia. Microfonul trece la WebRTC după stabilirea legăturii. Există o cale de recuperare a sunetului la întreruperea serviciului.
- Conexiunile locale folosesc doar candidați locali. Pentru internet, WebRTC acceptă STUN public Cloudflare și un serviciu TURN prin TLS configurat de utilizator. Modul exclusiv TURN restricționează candidații trimiși la cei ai releului și elimină adresele asociate. Profilurile existente exclusiv TURN păstrează restricția. O configurație invalidă nu autorizează o conexiune directă.
- [Licențele și amprenta bibliotecii](android/app/src/main/assets/WEBRTC-LICENSES.txt) sunt incluse în proiect. Construirea pachetului de test folosește codul Flutter compilat AOT și codul Java/Kotlin recompilat în DEX, cu resurse și biblioteci preluate din pachetul precedent. Acesta este un pachet de test semnat local. O compilare Gradle separată poate produce alți octeți.

## Verificări executate

- Analiza statică Dart a trecut. Au trecut 973 de teste Flutter. Acestea verifică inclusiv livrarea mesajelor, semnalizarea simulată, pierderea confirmărilor, schimbarea rețelei, setările de confidențialitate și interfața în română și engleză.
- Au trecut 231 de teste JVM, inclusiv verificările candidaților ICE și ale comunicării dintre procese.
- Testul de integrare a folosit două instanțe cu motorul SimpleX nativ pe Linux și un releu SMP local pentru livrare după revenirea destinatarului online.
- Am verificat semnătura APK-ului, actualizarea codului de versiune la 6663, Android minimum 31, ABI exclusiv ARM64 și alinierea segmentelor ELF la cel puțin 16 KiB. Pachetul nu conține bibliotecile RingRTC. Verificarea DEX nu a identificat referințele căutate la Play Services, Google Play sau Firebase.
- Amprenta SHA-256 a certificatului de test este `9fec8def5509917e6a1abb0a018e56691df9f3e034ae832ffd2204306fb532d6`.

## Limite și teste pe dispozitive

Previzualizările Flutter folosesc imagini simulate. Nu a fost măsurat un apel fizic, traficul printr-un operator mobil sau un releu TURN comercial. Stabilitatea pe Pixel 10a și dispariția închiderii raportate rămân de confirmat. Verificările automate nu constituie un audit criptografic independent.

Pentru validare pe două dispozitive, testează sunetul în ambele direcții pe Wi-Fi local și apoi pe rețele diferite. Pornește camera, schimbă obiectivul, verifică orientarea și revino din modul imagine în imagine. Repetă cu trecere de pe Wi-Fi pe date mobile. Pentru un furnizor TURN autorizat verifică separat modul automat, modul exclusiv și eșecul controlat după expirarea datelor de acces.
