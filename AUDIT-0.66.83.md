# Messenger 0.66.83 · Verificări și limite

Versiune de test pentru Android 12+ ARM64. Am verificat codul, randările și pachetul semnat. Nu am instalat APK-ul pe telefoane fizice.

## Chat

[Mesajele cu emoji](lib/ui/views/conversation_view.dart) au o zonă pătrată pentru animație și un rând separat pentru oră și confirmările de livrare. [Testul de interfață](test/proximity_test.dart) măsoară cele două emoji, ora în format de 12 ore și bifele de citire la 100% și 170%. [Captura](docs/messenger-0.66.83-symbols.png) folosește o conversație fictivă.

## Radar și localizare

- [Estimarea Bluetooth](lib/ui/components/bluetooth_radar.dart) filtrează identitățile vizibile. [Modulul Android](android/app/src/main/java/io/github/nahida4479/ripplo/bridge/BluetoothProximity.kt) folosește conexiuni BLE sau L2CAP directe deja active. Pentru a citi RSSI, înregistrează temporar un client GATT pe conexiunea existentă, pentru cel mult opt dispozitive simultan. Nu transmite adrese Bluetooth către Flutter. Oprește măsurătorile la ieșirea din ecran și la trecerea în fundal.
- Pentru stabilitate folosim mediana ultimelor cinci citiri distincte. O citire cu vechime peste 4,8 secunde este respinsă la verificare. Modelul presupune −59 dBm la un metru și un exponent de 2,2. Semnalul depinde de dispozitiv și de obstacole. Distanța nu este calibrată. RSSI nu indică direcția.
- [Busola](lib/ui/components/friend_dial.dart) urmărește nordul magnetic în modul Bluetooth. Cu GPS și un punct ales, folosește corecția pentru nordul geografic. Punctul primit în chat reprezintă o poziție partajată la un moment dat. Un telefon fără senzor adecvat nu poate indica orientarea reală.
- [Gestionarea cererilor GPS](lib/ui/components/location_sensors.dart) separă operațiile simultane și ignoră răspunsurile întârziate la o cerere anulată. Am verificat în teste trecerea în fundal pe [harta LoRa](test/radio_atlas_test.dart), selecția punctelor, trecerea prin nord, refuzul permisiunii și revenirea din fundal. Semnalul Bluetooth, senzorii și coordonatele au fost simulate. Acuratețea în teren rămâne de verificat.

## Redare media

Au trecut cele opt teste [DocumentIOTest](android/app/src/test/java/io/github/nahida4479/ripplo/bridge/DocumentIOTest.kt). [Verificarea în Chromium](tool/player/player.cjs) a folosit paginile generate de codul Kotlin și răspunsuri simulate pentru YouTube și TikTok, inclusiv încărcări întârziate. Nu am măsurat volumul pe telefon sau testat serviciile video în direct.

## Pachetul Android

Analiza Dart nu a găsit probleme. Au trecut **1.034 teste Flutter**. Am recompilat codul Flutter AOT pentru ARM64 și modulul Java/Kotlin, apoi am refolosit resursele și bibliotecile din [pachetul de bază](README.md#apk-de-test). Compilarea Android a emis avertismente pentru API-uri depreciate și pentru clase de bază din bibliotecile folosite de D8. Am verificat semnătura, arhitectura, versiunile, lipsa componentelor de telefonie și egalitatea permisiunilor cu 0.66.82.

- APK de 72.949.863 octeți
- SHA-256 al APK-ului `d0a218e7fccf72ef4a4186914fd10d8e77b32084082a94cc0b346c56ed90e67e`
- SHA-256 al certificatului `9fec8def5509917e6a1abb0a018e56691df9f3e034ae832ffd2204306fb532d6`
