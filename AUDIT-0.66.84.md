# Messenger 0.66.84 · Verificări și limite

Versiune de test pentru Android 12+ ARM64. Am verificat codul, randările și pachetul semnat. Nu am instalat APK-ul pe telefoane fizice.

## Emoji

- Într-un chat de grup am verificat un nume lung, un emoji primit și unul trimis, cu ora pe 24 de ore și cu bife de citire. Pe un ecran cu lățimea de 320 de pixeli logici și text la 200%, zona fiecărui emoji rămâne pătrată, de 52 de pixeli logici pe latură. Ora și bifele stau sub ea. În conversațiile individuale am verificat și formatul AM/PM la 100% și 170%.
- [Meniul pentru mesaje](lib/ui/views/message_actions.dart) folosește aceeași componentă de afișare pentru un singur emoji. Tastatura Android poate introduce steaguri, tonuri de piele și alte secvențe de caractere Unicode. Redarea lor depinde de fonturile disponibile pe dispozitiv. Am verificat separat că cifrele, cuvintele și perechile de emoji rămân text obișnuit.
- [Chat de grup](docs/messenger-0.66.84-groupEmoji.png) · [Apăsare lungă](docs/messenger-0.66.84-emojiMenu.png) · [Teste de interfață](test/proximity_test.dart)

## Bluetooth

- Am reprodus pierderea semnalului unei persoane selectate, cu distanța estimată de 10 m. Versiunea anterioară comuta la un alt utilizator, cu o estimare de 1 m. [Radarul](lib/ui/components/bluetooth_radar.dart) păstrează acum selecția după identificatorul persoanei pe durata sesiunii active. Dacă semnalul se pierde, ascunde distanța și permite alegerea altui nume sau revenirea la semnalul cel mai puternic. Testul verifică și reconectarea aceleiași persoane cu un identificator de nod nou.
- Citirile duplicate nu prelungesc valabilitatea semnalului. Interfața șterge estimarea la expirarea celor 4,8 secunde, chiar dacă următoarea cerere întârzie. [Modulul Android](android/app/src/main/java/io/github/nahida4479/ripplo/bridge/BluetoothProximity.kt) acordă prioritate selecției când sunt deja opt clienți de măsurare activi.
- Se folosesc conexiunile Bluetooth directe cu utilizatori Messenger vizibili. RSSI permite doar estimarea distanței. Acul indică nordul magnetic în modul Bluetooth. Direcția către un punct GPS partajat se calculează separat. Testele folosesc semnale simulate. Acuratețea în teren, accesul GATT cu multe conexiuni și diferențele dintre telefoane rămân de verificat.
- [Semnal pierdut](docs/messenger-0.66.84-bluetoothLost.png) · [Metoda de estimare](AUDIT-0.66.83.md#radar-și-localizare)

## Pachetul Android

Analiza Dart nu a găsit probleme. Au trecut **1.038 teste Flutter** și opt teste JVM din [DocumentIOTest](android/app/src/test/java/io/github/nahida4479/ripplo/bridge/DocumentIOTest.kt). Am recompilat codul Flutter AOT pentru ARM64 și modulul Java/Kotlin, apoi am refolosit resursele și bibliotecile din [pachetul de bază](README.md#apk-de-test). Compilarea Android a emis avertismente pentru API-uri depreciate și pentru clase de bază din bibliotecile folosite de D8. Am verificat semnătura, arhitectura, versiunile, lipsa componentelor de telefonie și egalitatea permisiunilor cu 0.66.83.

- APK de 72.949.863 octeți
- SHA-256 al APK-ului `e24b6febf95a403ca60186a7e42dc16771cff5f7206382b5e6fbe111e15ec703`
- SHA-256 al certificatului `9fec8def5509917e6a1abb0a018e56691df9f3e034ae832ffd2204306fb532d6`
