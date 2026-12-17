# Messenger 0.66.77 · Verificări și limite

Versiune de test pentru Android 12+ ARM64, cod 6677. Aceste verificări interne acoperă modificările versiunii. Nu am testat instalarea sau apelurile pe dispozitive fizice.

## Datele vechi din Messenger

- [Migrarea fișierelor](android/app/src/main/java/io/github/nahida4479/ripplo/data/LegacyCleanup.kt) elimină din spațiul privat al aplicației baza MMS și fișierele auxiliare, pachetele temporare cu identificator UUID, preferințele vechi, cheia ciornelor și canalele de notificare retrase. Operațiile se repetă la pornire dacă Android a întrerupt actualizarea.
- [Testul de profil](test/retired_routes_test.dart) verifică două reporniri. Aplicația șterge copiile proprii marcate cu ruta de operator sau starea veche de expediere, înlătură citatele lor, corectează rezumatul conversației și păstrează textele obișnuite, inclusiv numerele scrise în chat. Curățarea precedă recuperarea cozii de mesaje. Identificatorii istorici necesari recunoașterii acestor date rămân în codul de compatibilitate.
- [Controlul manifestului și al APK-ului](tool/check_no_telephony.py) a trecut pentru sursă și pachetul semnat. Setul de permisiuni este același ca în 0.66.76. Messenger nu cere acces la telefonie sau la agenda Android.
- Ștergerea logică din aplicație nu garantează ștergerea fizică de pe memoria flash. Sistemul de operare, alte dispozitive, exporturile și copiile de siguranță externe pot păstra date. Recuperarea unei copii dintr-o versiune veche declanșează curățarea profilului restaurat.

## Metadate locale și adrese IP

- [Indexul privat](android/app/src/main/java/io/github/nahida4479/ripplo/data/PrivateIndex.kt) folosește HMAC-SHA-256 pentru căutări și AES-GCM pentru cheile logice și identificatorii de grupare. Se folosesc chei distincte, derivate dintr-un secret local protejat prin Android Keystore. Valorile rămân criptate prin mecanismul existent. Numele categoriilor de date, dimensiunile, numărul de rânduri și gruparea înregistrărilor cu același index pot fi încă deduse.
- [Migrarea SQLite](android/app/src/main/java/io/github/nahida4479/ripplo/data/NativeStore.kt) rulează în tranzacția de actualizare, în loturi de 256. Într-un test separat pe Linux, cu adaptor SQLite local în locul API-ului Android și chei de test, am verificat anularea tranzacției, migrarea a 531 de rânduri, citirea unei valori de 850.343 de octeți, căutări, modificări, restaurarea cu altă cheie și absența identificatorilor fictivi în clar din fișierul închis. Android Keystore și spațiul necesar migrării unui istoric mare rămân de verificat pe dispozitiv.
- [Testele WebRTC](android/app/src/test/java/io/github/nahida4479/ripplo/calls/DirectIceTest.kt) verifică eliminarea adreselor secundare, a porturilor asociate și a indiciilor de rețea din descrierile trimise. Când conectarea e directă, interlocutorul poate vedea IP-ul. STUN, releele SimpleX, TURN sau serviciile video văd IP-ul sursă la conectare. Modul exclusiv TURN necesită un releu configurat și funcțional. Pentru un releu nou, [interfața](lib/ui/components/rtc_settings.dart) propune acest mod, iar preferințele existente se păstrează.
- Previzualizările video externe sunt oprite în lipsa unei alegeri explicite. Aceasta împiedică o cerere automată către serviciul video la simpla afișare a mesajului. Deschiderea linkului poate iniția conexiunea.

## Interfață și pachet

- [Tipografia](lib/ui/design_tokens.dart) folosește fontul sans-serif Android, grosime medie pentru acțiuni și text de chat 16/22. Referința este [tema Signal Android](https://github.com/signalapp/Signal-Android/blob/a5642218c72b961f98ebc60be5b2255c04f171cb/core/ui/src/main/java/org/signal/core/ui/compose/theme/SignalTheme.kt). Codurile rămân monospațiate.
- Am actualizat 143 de imagini de referință Flutter și am verificat separat [două ecrane în română](tool/preview_appearance_test.dart) cu date fictive. Testele folosesc Roboto. Pe telefoanele cu alte fonturi textul poate ocupa spațiu diferit.
- Analiza statică Dart a trecut. Au trecut **977 de teste Flutter** și **221 de teste JVM**. Am verificat semnătura, arhitectura ARM64, alinierea bibliotecilor, integritatea arhivei APK și schimbările față de pachetul precedent. Am recompilat codul Dart și Android al aplicației. Bibliotecile terțe și resursele provin din pachetul de test 0.66.76. Semnarea folosește aceeași cheie de test.

APK SHA-256 `bc66e95084406f401574027dcb38c15655c4fae45f18c4adc02ba169d51842f3`

[Instalare și configurare](VERSIUNE-0.66.77.md)
