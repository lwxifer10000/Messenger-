# Messenger 0.66.32 · Apeluri video locale până la 720p

[APK Android de test](https://raw.githubusercontent.com/lwxifer10000/Messenger-/downloads/0.66.32/Messenger-v0.66.32.apk) · [Sume SHA-256](https://raw.githubusercontent.com/lwxifer10000/Messenger-/downloads/0.66.32/SHA256SUMS-0.66.32.txt) · [Cod sursă](https://github.com/lwxifer10000/Messenger-/tree/v0.66.32)

## Cum alegi calitatea imaginii

Pornește un apel audio local, apoi apasă butonul camerei. În dreapta sus apare modul ales și rezoluția cadrului pregătit de telefonul tău. Fiecare persoană își controlează propria cameră. Poți urmări imaginea primită cu camera ta oprită.

- **Automat** folosește viteza și latența legăturii, dimensiunea cadrelor și disponibilitatea telefonului de a trimite următorul pachet. Inscripția „HD 720p” apare când imaginea locală are 1280 × 720 pixeli.
- **Economic** limitează imaginea trimisă la cel mult 320 × 240 și 5 cadre pe secundă. Apasă din nou pentru a reveni la Automat. Alegerea se păstrează la schimbarea camerei în același apel. Următorul apel începe în modul Automat.

<img src="https://raw.githubusercontent.com/lwxifer10000/Messenger-/v0.66.32/docs/video-0.66.32.png" width="260" alt="Interfața în modul Automat cu imagine locală HD 720p">
<img src="https://raw.githubusercontent.com/lwxifer10000/Messenger-/v0.66.32/docs/economic-0.66.32.png" width="260" alt="Modul Economic cu imagine locală de 320 × 180">

Capturi din interfața Flutter cu două imagini de test și un contact fictiv. Imaginea mare vine de la interlocutor. În colțul de jos se vede previzualizarea locală, fără oglindire. Rezoluția afișată indică imaginea pregătită pentru trimitere. Livrarea fiecărui cadru depinde de conexiune.

## Când este disponibil HD

Pentru HD instalează versiunea 0.66.32 pe ambele telefoane și folosește o legătură locală prin Wi-Fi, Wi-Fi Direct sau Wi-Fi Aware. Camera care transmite trebuie să ofere modul 1280 × 720 prin Android Camera2. Dacă interlocutorul folosește 0.66.31, apelul video rămâne disponibil până la 640 × 480. Cu versiunile care permit doar voce, camera rămâne indisponibilă.

| Legătura estimată în modul Automat | Rezoluția maximă | Ținta de fluiditate |
| --- | --- | --- |
| Cel puțin 12 Mbps și timp dus-întors măsurat de cel mult 80 ms | 1280 × 720 | Până la 15 cadre/s |
| Cel puțin 4 Mbps și timp dus-întors sub 150 ms, când HD nu e disponibil | 640 × 480 | Până la 10 cadre/s |
| Cel puțin 600 kbps și timp dus-întors sub 350 ms, când viteza sau latența nu permit mai mult | 320 × 240 | Până la 5 cadre/s |
| Bluetooth, Wi-Fi mai lent sau pierderi audio repetate | Doar voce | Camera oprită |

Telefonul păstrează proporțiile imaginii. Pentru o cameră 16∶9, rezoluțiile mai mici pot fi 640 × 360 și 320 × 180. La pierderea legăturii, Messenger încearcă să reia vocea timp de până la 15 secunde de la ultimul pachet audio valid. Camera se repornește manual. Apelurile prin internet mobil sau Meshtastic rămân indisponibile.

## Ce s-a schimbat în transmisie

Aplicația scade din intervalul dintre două cadre timpul folosit pentru captură, compresie și trimitere. Pe Android, trimite datele video criptate direct în format binar către componenta de rețea. Refolosește memoria de lucru a camerei și decodifică previzualizarea mică la cel mult 320 de pixeli lățime.

Fiecare cadru JPEG împreună cu orientarea are cel mult 60.000 de octeți înainte de criptare. Dacă imaginea depășește limita, aplicația încearcă o compresie mai puternică și apoi o rezoluție mai mică. Când coada de transmisie refuză un cadru, Messenger reduce temporar calitatea video. Vocea are prioritate.

## Verificări și limite

Au trecut 847 de teste Flutter și 183 de teste JVM. Analiza Dart nu a găsit probleme.

Am simulat două telefoane și am verificat criptarea, decriptarea și afișarea unui JPEG de 1280 × 720, rotația, comutarea între moduri și compatibilitatea cu 0.66.31. Un test separat a verificat 300 de pachete video la dimensiunea maximă și 300 de pachete audio în ambele sensuri, inclusiv respingerea datelor modificate. Îl poți reproduce cu `flutter test tool/call_video_stress_test.dart`.

Acestea sunt teste software. Pe două telefoane fizice rămân de măsurat fluiditatea reală, încălzirea, consumul bateriei și sincronizarea cu sunetul. Pentru verificare, arată camerei o foaie cu text, schimbă între camere, apoi apasă pe Automat și verifică dacă doar rezoluția ta scade. Dacă întrerupi Wi-Fi cu Bluetooth conectat, verifică dacă vocea continuă și camera rămâne oprită.

## Instalare

APK-ul Android are codul 6632 și aceeași cheie de test ca 0.66.31. Fă o copie de siguranță înainte de actualizare. Dezinstalarea șterge datele locale.

Actualizarea nu adaugă permisiuni sau servicii Google. Codul Kotlin, Java și Flutter este recompilat. Pachetul păstrează resurse și biblioteci precompilate din Ripplo 0.64.0. Compilarea integrală prin Gradle rămâne de verificat. Vezi [metoda de compilare](https://github.com/lwxifer10000/Messenger-/blob/v0.66.32/VERSIUNE-0.64.5.md).
