# Verificări tehnice pentru Messenger 0.66.72

## Interfața de apel

[Comenzile](lib/ui/components/call_controls.dart) folosesc pictograme din [Signal Android](https://github.com/signalapp/Signal-Android/tree/a5642218c72b961f98ebc60be5b2255c04f171cb), adaptate la Flutter sub licența AGPL-3.0-only. În apel, zona de apăsare măsoară 48 × 48 dp. Pentru acceptarea și respingerea unui apel primit, zona măsoară 64 × 64 dp. Spațiul dintre butoane se adaptează lățimii disponibile.

[Ecranul de apel](lib/ui/components/call_overlay.dart) păstrează comenzile audio și video, etichetele de accesibilitate și acțiunile pentru modul Imagine în imagine și oglindire. În timpul conectării camerei, utilizatorul poate anula pornirea apăsând din nou butonul.

Pe un ecran simulat de 640 × 320 dp, comenzile pentru apel primit, apel în curs de inițiere și apel audio activ depășeau marginea inferioară. După remediere, detaliile au o zonă derulabilă proprie și comenzile rămân accesibile.

## Verificări automate

- [Testele butoanelor](test/components/call_controls_test.dart) verifică etichetele în română, stările microfonului, difuzorului și camerei, dimensiunile și apăsarea independentă a comenzilor de răspuns și respingere. Bara video are cinci butoane pe același rând în scenariile de 320 × 640, 640 × 320 și 1024 × 768 dp.
- [Testele vizuale](test/components/call_overlay_golden_test.dart) acoperă apelul primit, efectuat și activ în temele deschisă și întunecată. Alte două capturi prezintă un [apel video](test/goldens/messenger-call72-dark.png) și un [apel cu microfonul și camera oprite](test/goldens/messenger-audio72-dark.png).
- Analiza statică Dart a trecut. Au trecut **1 033 teste Flutter și 251 de teste JVM**. Cele 64 de teste rulate separat pentru apeluri și interfață sunt incluse în totalul Flutter.

## APK de test

Pachetul `org.meshchat.messenger` are codul 6672, SDK minim 31, SDK țintă 36 și biblioteci exclusiv ARM64. Am verificat semnătura cu Android apksigner și am comparat conținutul arhivei cu versiunea 0.66.71. Codul DEX, permisiunile din manifest și bibliotecile native terțe au rămas identice. Certificatul este același ca în 0.66.71.

- SHA-256 al certificatului de test `9fec8def5509917e6a1abb0a018e56691df9f3e034ae832ffd2204306fb532d6`
- SHA-256 al APK-ului `afbc6e0e4e399dcd9a2a04aabe11b51da6365e9e560987656cea6236815da97c`

## Limite

Exemplele arată interfața Flutter cu date și cadre simulate. Valorile FPS sunt ilustrative. Nu am instalat acest APK pe un telefon fizic și nu am efectuat apeluri reale pentru această versiune. Modificările privesc interfața, iar motorul de apel și protocoalele de rețea au rămas aceleași.
