# Messenger 0.66.85 · Verificări și limite

Versiune de test pentru Android 12+ ARM64. Am verificat codul, interfața Flutter și APK-ul semnat. Testele au folosit semnale și poziții simulate. Nu am instalat pachetul pe telefoane fizice.

## Radar și busolă

- Am reprodus schimbarea persoanei după blocarea ecranului. Înainte de corecție, la revenire apărea distanța de 1 m a unui alt utilizator în locul celei de circa 3,16 m a persoanei selectate. [Radarul](lib/ui/components/bluetooth_radar.dart) păstrează în memorie alegerea pe durata acestui ecran, oprește măsurătorile în fundal și șterge valorile la pauză. La revenire solicită măsurători noi. Selecția automată poate fi reactivată oricând.
- Am inclus timpul de răspuns în calculul vechimii semnalului. [Testele Bluetooth](test/proximity_test.dart) acoperă inclusiv blocarea, revenirea și expirarea datelor. În [captura simulată](docs/messenger-0.66.85-bluetoothCompass.png) persoana selectată rămâne la aproximativ 12 m, deși altă persoană are semnal mai puternic.
- [Modulul Android](android/app/src/main/java/io/github/nahida4479/ripplo/ChatLocationPlugin.java) ignoră citirile anterioare pornirii busolei, respinge valorile nesigure sau mai vechi de două secunde și încearcă senzorul geomagnetic dacă senzorul principal de rotație nu este disponibil.
- Estimările RSSI depind de telefon, obstacole și orientare. Sunt eligibile conexiunile directe BLE sau L2CAP cu utilizatori Messenger vizibili. În modul Bluetooth acul indică nordul magnetic. Precizia în teren și comportamentul senzorilor pe diferite dispozitive rămân de verificat.

## Locații partajate

- [Testele GPS](test/find_friend_test.dart) verifică retragerea unui punct din grup, sosirea unei poziții noi de la aceeași persoană, arhivarea conversației și trecerea la Bluetooth în timpul unei cereri GPS. Dacă poziția aleasă dispare, busola [ascunde direcția](docs/messenger-0.66.85-gpsLost.png) până la alegerea altui punct sau sosirea unuia nou de la aceeași persoană. Un punct din chat descrie o locație la momentul trimiterii.
- [În chat](lib/ui/components/location_sheet.dart), trecerea în fundal anulează cererea GPS în curs și șterge o previzualizare neconfirmată. Rezultatele vechi ale citirii din clipboard sunt ignorate. [Teste pentru trimiterea locației](test/chat_location_test.dart)

## Pachetul Android

Analiza Dart nu a găsit probleme. Au trecut **1.043 teste Flutter** și opt teste JVM din [DocumentIOTest](android/app/src/test/java/io/github/nahida4479/ripplo/bridge/DocumentIOTest.kt). Am recompilat codul Flutter AOT pentru ARM64 și modulul Java/Kotlin, apoi am refolosit resursele și bibliotecile din [pachetul de bază](README.md#apk-de-test). Compilarea Android a emis avertismente pentru API-uri depreciate și pentru clase de bază din bibliotecile folosite de D8. Am verificat semnătura, arhitectura, versiunile, lipsa componentelor de telefonie și egalitatea permisiunilor cu 0.66.84.

- APK de 72.953.957 octeți
- SHA-256 al APK-ului `a081d84f26c2f99f4543b19a451ef78b3112f38f8beb9fa7b30c5cd1946f5c55`
- SHA-256 al certificatului `9fec8def5509917e6a1abb0a018e56691df9f3e034ae832ffd2204306fb532d6`
