# Messenger 0.66.31 · Apeluri locale cu video opțional

[APK Android de test](https://raw.githubusercontent.com/lwxifer10000/Messenger-/downloads/0.66.31/Messenger-v0.66.31.apk) · [Sume SHA-256](https://raw.githubusercontent.com/lwxifer10000/Messenger-/downloads/0.66.31/SHA256SUMS-0.66.31.txt) · [Cod sursă](https://github.com/lwxifer10000/Messenger-/tree/v0.66.31)

## Cum pornești camera

1. Instalează 0.66.31 pe ambele telefoane Android. Conectează-le la aceeași rețea Wi-Fi sau folosește o legătură Wi-Fi Direct ori Wi-Fi Aware disponibilă în Messenger.
2. Sună un contact aflat în apropiere. Apelul începe cu voce. Poți primi imaginea celeilalte persoane și cu propria cameră oprită.
3. Apasă butonul camerei și permite accesul dacă Android îl solicită. Camera frontală pornește prima. Butonul cu două săgeți comută pe camera din spate. Apasă din nou butonul camerei ca să continui doar cu voce.
4. Apasă pe durata apelului pentru statisticile audio. Dacă viteza scade sau se pierd pachete, aplicația reduce traficul și acordă prioritate vocii.

<img src="https://raw.githubusercontent.com/lwxifer10000/Messenger-/v0.66.31/docs/call-0.66.31.png" width="260" alt="Apel audio cu butoane pentru microfon, cameră și închidere">
<img src="https://raw.githubusercontent.com/lwxifer10000/Messenger-/v0.66.31/docs/video-0.66.31.png" width="260" alt="Cadru de test primit, previzualizare locală și comutator pentru camera din spate">

Capturi din interfața Flutter cu un contact fictiv. În imaginea din dreapta se văd două cadre JPEG de test, rotite în sensuri diferite. Aplicația afișează imaginea fără oglindire.

## Ce se întâmplă când cade semnalul

După ce ai primit sunet, Messenger așteaptă până la 15 secunde de la ultimul pachet audio valid. Dacă dispare legătura sau lipsesc două secunde de sunet, pe ecran apare „Se reface legătura…”. O conexiune Bluetooth directă disponibilă poate prelua vocea. Un pachet audio nou și autentificat permite reluarea aceluiași apel, cu durata și starea microfonului păstrate. După expirarea intervalului, inițiază un apel nou.

Camera se oprește când treci în fundal, când se întrerupe legătura sau când rămâne disponibil doar sunetul. După revenire, pornește-o manual. Aplicația elimină imaginea primită dacă timp de trei secunde nu mai primește cadre noi. Am corectat și păstrarea accidentală a microfonului oprit la următorul apel.

## Calitate și limite

| Legătura locală | Voce Opus | Video experimental |
| --- | --- | --- |
| Wi-Fi de cel puțin 4 Mbps cu latență sub 150 ms | 32 kbps | Până la 640 × 480 și 10 cadre/s |
| Alte conexiuni Wi-Fi de cel puțin 600 kbps cu latență sub 350 ms | 24 kbps | Până la 320 × 240 și 5 cadre/s |
| Bluetooth, Wi-Fi mai lent sau pierderi repetate | 12–16 kbps | Camera oprită |

Valorile sunt ținte. Aplicația folosește viteza și latența estimate de conexiunea locală și urmărește pierderile audio. La îmbunătățirea legăturii așteaptă trei măsurători favorabile înainte să crească rata audio. Frecvența reală a cadrelor depinde de telefon, codare și rețea. Versiunea aceasta nu oferă HD.

Apelurile sunt între două telefoane conectate local, fără server video sau servicii Google. Versiunile mai vechi rămân compatibile pentru voce. Apelurile prin internet mobil sau Meshtastic nu sunt disponibile. Ține Messenger deschis pe ambele telefoane în timpul testului.

Camera folosește Android Camera2. Fiecare cadru este criptat cu AES-GCM folosind cheia apelului. Vocea și imaginea au contoare separate și valori de inițializare distincte pentru fiecare sens. Cadrele întârziate sau duplicate sunt ignorate. Pentru fiecare legătură, coada de trimitere admite cel mult un cadru video în așteptare. Aplicația nu salvează imaginile apelului în istoricul conversației.

## Verificări

Au trecut 841 de teste Flutter și 180 de teste JVM. Analiza Dart nu a găsit probleme.

Simulările acoperă trecerea pe Bluetooth, pachete modificate și duplicate, expirarea apelului, refuzul accesului la cameră, schimbarea camerei și sosirea unui cadru după închidere. Un test separat a decodat și a afișat simultan două cadre JPEG de 640 × 480. Verificarea APK-ului acoperă semnătura, permisiunile și componentele pentru armeabi-v7a, arm64-v8a și x86_64.

Rămân de verificat pe două telefoane fizice accesul la camere, calitatea sunetului, orientarea, sincronizarea și reconectarea. Pentru a verifica orientarea, arată camerei o foaie cu text și citește-o pe ambele ecrane. Întrerupe apoi Wi-Fi pentru câteva secunde, cu Bluetooth activ. Verifică dacă vocea revine, camera rămâne oprită și durata apelului continuă.

## Instalare

APK-ul Android are codul 6631 și aceeași cheie de test ca 0.66.30. Fă o copie de siguranță înainte de actualizare. Dezinstalarea șterge datele locale.

Actualizarea nu adaugă permisiuni sau servicii Google. Codul Kotlin, Java și Flutter este recompilat. Pachetul păstrează resurse și biblioteci precompilate din Ripplo 0.64.0. Compilarea integrală prin Gradle rămâne de verificat. Vezi [metoda de compilare](https://github.com/lwxifer10000/Messenger-/blob/v0.66.31/VERSIUNE-0.64.5.md).
