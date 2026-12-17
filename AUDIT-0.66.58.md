# Messenger 0.66.58 · Verificări și limite

## Ce s-a schimbat pe Android

Pachetele pentru telefoane și tablete necesită Android 12 sau mai nou (API 31, target 36). Am eliminat proiectul iOS, generarea pictogramelor iOS, varianta x86 și bibliotecile audio specifice iOS, web și Windows. Simulatoarele de transport folosite în teste rămân în surse. Aplicația pornește cu interfața Android nativă. Verificarea tipului dispozitivului cere ecran tactil și exclude tipurile cunoscute de ceas, televizor, sistem auto, PC, dispozitiv încorporat și XR. Această verificare depinde de caracteristicile declarate de producător. Telefonia și camera sunt opționale. Nu există obligația de a instala o cartelă SIM.

## Apeluri între două persoane

- [RingRTC 2.78.2](https://github.com/signalapp/ringrtc/tree/v2.78.2) și versiunea WebRTC inclusă în acesta asigură singura cale video pe Android. Au fost retrase vechiul cod de captură și codare AVC, decodorul, biblioteca WebRTC separată și testele specifice acestora.
- Apelul Messenger trebuie acceptat înaintea inițierii sesiunii media. RingRTC folosește cheile de identitate verificate ale celor două contacte. Ofertele, răspunsurile și candidații ICE sunt transportați în mesajele de control criptate ale apelului. Există confirmări, retransmisii și expirarea negocierii. Accesul la cameră necesită o acțiune locală și permisiunea Android.
- În rețeaua locală se acceptă candidați UDP de tip gazdă cu IPv4 privat sau link-local. Nu sunt configurate servicii STUN ori TURN pentru această rută. Pe internet, modul direct folosește STUN Cloudflare. Modul exclusiv TURN folosește datele configurate local. Invitația și controlul apelului continuă să depindă de rutele Messenger disponibile.
- RingRTC preia microfonul și redarea când conexiunea reușește. Vocea Messenger rămâne pentru negociere, Bluetooth și recuperare, în limita conexiunii disponibile. Nu există o a doua metodă video pe Android.
- Camera cere cel mult 1280 × 720 la 30 FPS, în concordanță cu [configurația pentru apeluri individuale din RingRTC](https://github.com/signalapp/ringrtc/blob/v2.78.2/src/android/api/org/signal/ringrtc/CallManager.java). Conexiunea și dispozitivul pot reduce calitatea. EglRenderer aplică rotația la redare. Contoarele reprezintă cadrele primite de componentele de afișare, fără garanția livrării fiecărui cadru.
- Biblioteca este open source. Folosirea ei nu oferă acces la infrastructura Signal. [Interfața de apel Signal](https://github.com/signalapp/Signal-Server/blob/cab0ce62dec141e03083ec76c47cdfc6056f432d/service/src/main/proto/org/signal/chat/calling.proto) cere autentificare. Messenger nu conectează identitățile sale la rețeaua Signal.

## Verificări

- Am verificat sursele Dart incluse în compilare și am rulat analiza statică, testele Flutter și testele JVM. Testele acoperă încadrarea și validarea mesajelor de control, respingerea sesiunilor expirate, confidențialitatea TURN, consimțământul pentru cameră, alegerea pachetului de actualizare și tipul de dispozitiv.
- Am verificat semnătura fiecărui APK, manifestul rezultat, pragul API 31, arhitectura, bibliotecile native și licențele incluse. Am comparat resursele pictogramei cu versiunea 0.66.57. Au fost eliminate cele două permisiuni Bluetooth destinate versiunilor anterioare Android 12. Nu s-au adăugat permisiuni.
- Capturile din [ghid](VERSIUNE-0.66.58.md) sunt produse de `flutter test tool/preview_ringrtc_test.dart`. Folosesc componenta reală de apel cu avataruri și valori simulate. Nici capturile, nici testele JVM și Flutter nu măsoară latența, calitatea sunetului sau rata de cadre pe hardware real.

## Construcția de test

Codul Dart, Java și Kotlin al aplicației a fost recompilat. Pachetele folosesc resurse și componente precompilate din Ripplo 0.64.0. Compilarea obișnuită Gradle nu a fost verificată în acest mediu. D8 a emis avertismente privind superclasele Java absente din biblioteca de referință. Motorul SimpleX este inclus numai pe ARM64. Am verificat bibliotecile RingRTC față de [arhiva oficială](https://build-artifacts.signal.org/libraries/maven/org/signal/ringrtc-android/2.78.2/ringrtc-android-2.78.2.aar).

| Element | SHA-256 |
| --- | --- |
| RingRTC Android 2.78.2 AAR | `aaa18f6aef89801eba6e59b6aa5bc4b0fcaaa36d9c4ab2c2cb7a4835e79fcdb2` |
| Certificat de test, același ca în 0.66.57 | `9fec8def5509917e6a1abb0a018e56691df9f3e034ae832ffd2204306fb532d6` |
| APK ARM64 | `f692da4a3efefedb0c9a0869a1d36996b6e00e6655fe660f38e657bfe4b0ed88` |
| APK ARMv7 | `24b8ed10cb83845bdd4302a3710b35e97e031059491ce7d84a996a4fe43857b0` |

## Ce rămâne de verificat pe dispozitive fizice

Instalarea peste 0.66.57, convorbirile între telefon și tabletă, sunetul în ambele sensuri, orientarea celor două camere, conectarea la rețele mobile restrictive, revenirea după întrerupere și modul imagine în imagine. Aceste rezultate nu sunt confirmate de testele simulate.
