# Messenger 0.66.59 · Apeluri HD prin RingRTC

## Ce înseamnă HD

Messenger cere camerei un singur format, 1280 × 720, la maximum 30 de cadre pe secundă. Programul caută o cameră cu formatul exact pe partea aleasă și o preferă pe cea care poate atinge 30 FPS. În lipsa unei camere compatibile, Messenger semnalează problema și permite continuarea cu sunet. Apăsarea pe indicatorul de conexiune nu mai schimbă calitatea.

RingRTC 2.78.2 rămâne singurul motor video. Messenger folosește exclusiv profilul normal pentru transferul media și permite accelerarea hardware VP9 și H.265 în funcție de capabilitățile dispozitivului și de codec-urile negociate. Verificarea hardware aparține [RingRTC](https://github.com/signalapp/ringrtc/blob/v2.78.2/src/android/api/org/signal/ringrtc/CallManager.java). Opțiunile de economisire a bateriei pentru scanare și Meshtastic sunt independente de apelul video.

Rețeaua, acordul dintre dispozitive și încărcarea lor influențează fluxul codificat. RingRTC poate reduce temporar detaliile, rezoluția transmisă sau ritmul cadrelor. O suprafață HD de redare nu recuperează detaliile pierdute la transmisie. Pictograma HD indică profilul ales de aplicație.

## Ce s-a optimizat

- Suprafața de redare rămâne la 1280 × 720 sau 720 × 1280, în funcție de orientare. Schimbările dimensiunii cadrelor decodate nu mai provoacă realocări repetate. EGL aplică rotația o singură dată.
- Când Flutter semnalează preluarea cadrelor, fiecare suprafață limitează numărul de cadre în așteptare. Dacă semnalul lipsește, limitarea se dezactivează după 100 ms pentru a permite recuperarea. Previzualizarea locală și imaginea interlocutorului au contoare separate.
- Schimbarea camerei folosește mecanismul de comutare WebRTC din RingRTC. Sesiunea, canalul video și textura rămân active. La repornirea rapidă a camerei, primul cadru este raportat imediat după redare.
- Contorul FPS folosește momentele la care EGL finalizează afișarea în textura locală. Nu măsoară latența dintre dispozitive, cadrele confirmate la distanță ori rata de reîmprospătare a ecranului.

## Rezultatele verificărilor

Am simulat 60 de secunde de redare, cu 1.800 de cadre la 30 FPS. Pentru fiecare cadru am simulat finalizarea randării la 5 ms și preluarea de către Flutter la 14 ms, cu timp exprimat în milisecunde întregi. În 0.66.58, raportarea la intervale de minimum 450 ms și însumarea la fiecare secundă puteau indica între 28 și 42 FPS. Cu algoritmul nou, fiecare interval complet a indicat 30 FPS. Testul verifică exactitatea contorului la ritm constant.

Am rulat cu succes 1.027 de teste Flutter și 221 de teste JVM. Analiza statică Dart nu a raportat probleme. Testele JVM acoperă selecția formatului, cadrele întârziate, lipsa temporară a semnalelor Flutter, schimbarea orientării și repornirea camerei. Testele Flutter verifică menținerea profilului HD la variațiile rutei, comutarea fără renegocierea permisiunii și afișarea stării pe telefon și tabletă. [Capturile](VERSIUNE-0.66.59.md) folosesc imagini și valori simulate.

Nu am testat un apel între dispozitive fizice. Rămân de măsurat latența cap la cap, calitatea imaginii pe date mobile și Wi-Fi, consumul și comportamentul camerelor specifice fiecărui dispozitiv.

## Pachete Android

Versiune de test cu Android 12 minim și aceeași cheie ca 0.66.58. Compilarea locală a codului Kotlin, Java și Dart folosește resurse și componente precompilate din Ripplo 0.64.0. D8 a emis avertismente privind superclasele Java absente din biblioteca de referință. Compilarea obișnuită Gradle nu a fost verificată în acest mediu. Am verificat semnăturile, arhitecturile, pragul API 31, permisiunile și bibliotecile RingRTC. SimpleX este inclus numai pe ARM64.

| Element | SHA-256 |
| --- | --- |
| Certificat de test | `9fec8def5509917e6a1abb0a018e56691df9f3e034ae832ffd2204306fb532d6` |
| APK arm64-v8a | `39e09a7bfc787a9c2ad720e4286c0ff4537bbf1aa980256bfede5bfd6f033546` |
| APK armeabi-v7a | `32f183490dc049e0afc9c320a13033b68efade4cad05b888a5e4ce536e2d9c50` |
