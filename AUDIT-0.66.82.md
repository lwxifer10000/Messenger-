# Messenger 0.66.82 · Verificări și limite

Versiune de test pentru Android 12+ ARM64, cod 6682. Am verificat codul și pachetul local. Nu am instalat această versiune pe un dispozitiv fizic.

## Caută persoane

- [Ecranul](lib/ui/views/nearby_people_view.dart) păstrează cele trei destinații din bara principală. Selectorul local schimbă lista cu radarul sau busola. Am eliminat câmpul de căutare după nume.
- [Punctele](lib/ui/views/find_friend_view.dart) vin din conversația aleasă. Pentru fiecare expeditor se folosește ultimul mesaj de poziție valid, cu data afișată. Mesajele retrase, atașamentele, expeditorii din afara conversației și cererile de contact în așteptare sunt excluse. Punctele pot fi vechi sau introduse manual. Ele nu dovedesc poziția actuală a persoanei.
- Aplicația citește GPS-ul local după apăsarea butonului. La trecerea în fundal sau închiderea ecranului oprește senzorul și anulează cererile active. Sensul acului depinde de orientarea raportată de Android. În lipsa unei direcții fiabile cadranul păstrează nordul sus. Precizia afișată reprezintă estimarea telefonului propriu.
- Partajarea unui punct necesită confirmare și folosește mesajele obișnuite. Deschiderea unei aplicații externe de hărți îi transmite punctul ales. Un mesaj de poziție rămâne în istoricul conversației.

## Avataruri, emoji și partajare

- [Testele](test/find_friend_test.dart) verifică filtrarea punctelor, actualizarea GPS, refuzul permisiunii și anularea unei cereri care răspunde târziu. Verifică și glisarea între categoriile emoji, înlocuirea textului selectat, compatibilitatea JPEG, durata animației și anularea distribuirii unui link TikTok simulat.
- Un personaj nou selectat are un identificator limitat la cele 48 de variante locale în segmentul de comentariu al imaginii JPEG. Imaginea se poate decoda separat. Fotografiile existente rămân neschimbate. Android poate reduce animațiile.
- [Receptorul Android](android/app/src/main/java/io/github/nahida4479/ripplo/bridge/RipploMeshPlugin.kt) acceptă text stilizat și linkuri în ClipData, inclusiv formatele text/html și text/uri-list. Previzualizarea din selector identifică local linkurile TikTok și YouTube. Pentru date partajate ca fișier prin această intrare Android limita existentă este de 20 MiB. Aceasta nu afectează linkurile sau atașarea din galeria Messenger.
- Poziția Messenger în meniul de distribuire depinde de Android și de aplicația sursă. Nu am verificat TikTok pe telefon. Capturile folosesc date fictive. Testele simulează GPS-ul și nu măsoară precizia senzorului fizic.

## Blocarea aplicației

[Verificările de afișare](test/components/lock_overlay_golden_test.dart) acoperă patru dimensiuni logice, două scări de text și ambele limbi. Am verificat și [titlul transmis către Android](test/services/lock_test.dart). Amplasarea panoului biometric și instrucțiunile proprii ale sistemului depind de Android. Nu am testat un senzor fizic.

## Volumul videoclipurilor din linkuri

- Dialogul de redare direcționează tastele laterale către volumul media Android. Aplicația lasă sistemul să aplice nivelul curent pentru difuzor sau căști. Nu scrie în setările de volum ale telefonului. La pornire, playerul YouTube elimină atenuarea internă, iar playerul TikTok primește comanda de activare a sunetului. La volum media zero, ieșirea rămâne silențioasă. Intensitatea percepută poate varia în funcție de înregistrare.
- Au trecut cele 8 teste din [DocumentIOTest](android/app/src/test/java/io/github/nahida4479/ripplo/bridge/DocumentIOTest.kt). [Verificarea în Chromium](tool/player/player.cjs) folosește pagina HTML generată de codul Kotlin și răspunsuri simulate. Acoperă un nivel redus și sunet oprit inițial în YouTube, redarea și silențierea manuală, inclusiv reluarea în YouTube și repetarea în TikTok. Nu am măsurat ieșirea audio pe un telefon și nu am testat serviciile video în direct.

## Pachetul Android

Analiza Dart nu a găsit probleme. Au trecut **1.020 teste Flutter**. Am verificat separat randările în limba română. Am compilat codul Flutter AOT pentru ARM64 și modulul nativ Java/Kotlin, apoi am actualizat pachetul de bază descris în [README](README.md#apk-de-test). Am verificat semnătura, arhitectura, biblioteca SimpleX, lipsa componentelor de telefonie și conținutul pictogramei de blocare. Permisiunile din manifest au rămas aceleași ca în 0.66.81.

- Dimensiunea APK-ului este de 72.933.479 octeți.
- SHA-256 al APK-ului `22814529732fda61e1f50fa02bf6b82c39ff226587879aeaa15ded4e8683eb92`
- SHA-256 al certificatului `9fec8def5509917e6a1abb0a018e56691df9f3e034ae832ffd2204306fb532d6`
