# Verificări tehnice pentru Messenger 0.66.67

## Apeluri

Raportarea de aproximativ 25 FPS în ambele sensuri, atât pe Wi-Fi cât și pe date mobile, nu identifică singură cauza. În versiunea precedentă, indicatorul de trimitere folosea cadrele randate pentru propria previzualizare. Acest ritm poate diferi de cel transmis prin rețea.

- Pentru WebRTC, TX folosește diferența dintre contoarele consecutive `framesSent` sau, în lipsa lor, `framesEncoded`. Rata în kbit/s provine din `bytesSent`. La schimbarea fluxului sau la resetarea contoarelor este necesară o nouă pereche de măsurători. RX măsoară afișarea locală a imaginilor primite. Nu reprezintă FPS-ul raportat de senzorul camerei interlocutorului.
- Profilul rămâne 1280 × 720, cu un plafon de până la 60 FPS. Aplicația preferă VP8 hardware, apoi H.264 hardware când VP8 hardware lipsește. WebRTC poate alege o altă variantă compatibilă. Am păstrat adaptarea ritmului și prioritatea pentru Opus.
- La pornirea camerei se reaplică limitele de codare, inclusiv după negociere. Valoarea video de pornire solicitată este 3,8 Mbit/s pe LAN și 1,8 Mbit/s prin internet. Plafonul a crescut de la 6 la 8 Mbit/s. WebRTC ajustează fluxul în funcție de condițiile reale.
- [Testul WebRTC local](tool/webrtc/README.md) a folosit cadre sintetice și doi participanți pe același calculator Linux. Au trecut trei conexiuni de date și trei conexiuni audio-video bidirecționale cu politici LAN și internet. În cele trei probe HD am măsurat 59,8 FPS la decodare în fiecare sens. Aceste valori nu confirmă o creștere pe Pixel 10a.

## Transferul unui videoclip de 2 GB

[Testul reproductibil](tool/gallery/README.md) a procesat 1 980 431 416 octeți de MP4 fragmentat plus o casetă validă de completare, pentru un total de 2 000 000 000 de octeți. FFprobe a identificat H.264, 1280 × 720 și 37 351 de pachete video la recepție. Amprenta SHA-256 a fost identică la ambele capete.

```text
6782afc0ed1418206e96359d16b58b8f5820e1bbba42b88e897fdfef3344f562
```

Testul a folosit două instanțe ale clasei de transfer criptat din aplicație în aceeași JVM, cu un heap de 128 MiB. Am verificat refuzul unui fișier de 2 000 000 001 octeți în galerie. Testele Flutter verifică și păstrarea locală a miniaturii și a identificatorului fișierului. Un furnizor Android care nu comunică dimensiunea poate împiedica transferul unui clip mare.

## Linkuri și diagnosticare

- Detectarea locală nu face cereri de rețea. Previzualizarea extinsă se încarcă la cerere prin HTTPS, cu limită de redirecționări și verificarea adresei publice la conectare. Citirea este limitată la 128 KiB de HTML și 768 KiB pentru copertă.
- Un test HTTPS local cu certificat temporar a verificat citirea titlului, redirecționarea, preluarea imaginii și respingerea unei redirecționări spre localhost. Conexiunea directă la example.org a fost refuzată în mediul de compilare. Nu am confirmat accesul extern din aplicație.
- Testele pentru YouTube și TikTok acoperă recunoașterea adreselor, domeniile înșelătoare, lansarea din Flutter și generarea adreselor de încorporare. WebView folosește ID-uri validate, fără punte JavaScript nativă. Sunt dezactivate accesul la fișiere și conținut local, conținutul mixt, permisiunile paginii și cookie-urile terțe. Platformele externe pot limita accesul.
- Diagnosticarea afișează starea releelor SimpleX, informațiile stației Meshtastic și legăturile locale. Au fost verificate ambele teme cu date simulate. Reîncercarea manuală rămâne disponibilă la o eroare de conectare.

## Pachet și limite

- Analiza statică Dart a trecut. Au trecut 996 de teste Flutter și 244 de teste JVM.
- Pachetul folosește Flutter AOT, DEX recompilat și resursele și bibliotecile native din APK-ul anterior. Am verificat certificatul de test neschimbat, versiunea 6667, Android minimum 31, ABI exclusiv ARM64 și alinierea bibliotecilor la cel puțin 16 KiB. Verificarea DEX nu a identificat Firebase sau Google Play Services.
- Nu am avut două dispozitive fizice Android pentru a testa camera și conexiunile Wi-Fi sau mobile, selectorul Android și transferul de 2 GB între telefoane ori redarea serviciilor video în WebView. Nu am măsurat consumul de baterie sau de date mobile pe telefon.
