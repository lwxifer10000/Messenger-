# Messenger 0.66.79 · Verificări și limite

Versiune de test ARM64 pentru telefoane și tablete Android 12 sau mai noi. Codul versiunii este 6679. Verificările sunt interne. Pachetul nu a fost instalat pe un telefon fizic în timpul acestor teste.

## Restaurare și sesiuni

- [RestorePolicy](android/app/src/main/java/io/github/nahida4479/ripplo/data/RestorePolicy.kt) limitează materialul libsignal exportat la identitate, număr de înregistrare și prechei semnate. Restaurarea verifică semnături, corespondența perechii de identitate și identificatorul din metadate când acesta există. [BackupEngine](android/app/src/main/java/io/github/nahida4479/ripplo/data/BackupEngine.kt) verifică profilul decriptat și formatul setărilor înainte de instalare. Parolele TURN, sesiunile de mesagerie și setările locale de asociere SimpleX nu se importă nici din arhive vechi.
- [Shared](android/app/src/main/java/io/github/nahida4479/ripplo/mesh/Shared.kt) păstrează o cheie învelită de Android Keystore și un marcaj criptat. La pornire verifică dacă baza de date a confirmat tranzacția. [Testele native](android/app/src/test/java/io/github/nahida4479/ripplo/data/RestorePolicyTest.kt) verifică schimbarea directoarelor întreruptă, respingerea cheilor amestecate și trimiterea printr-o sesiune libsignal nouă. Aceste teste nu simulează întreruperea alimentării telefonului în timpul unei scrieri în Keystore.
- [Testele sesiunilor](test/privacy_restore_test.dart) verifică persistența operației nereușite, reîncercarea după repornire sau la trimitere, respingerea unei identități diferite și sincronizarea a două încercări concurente. Contactele fără o fișă de asociere validă pot necesita o invitație nouă.
- O copie criptată conține cheia de identitate. Protejează separat copia și codul de restaurare. Restaurarea nu revocă automat un alt dispozitiv care deține aceeași identitate. Evită folosirea aceleiași copii pe două telefoane simultan.

## Fișiere locale

- [Memoria temporară](lib/data/attachment_file_cache.dart) urmărește fișierele audio și video decriptate pentru redare. Blocarea invalidează operațiile de scriere începute anterior. [Testele](test/attachment_file_cache_test.dart) includ scrieri eșuate, curățarea selectivă la pornire și păstrarea ciornelor active la blocare. Ștergerea logică nu garantează suprascrierea fizică a memoriei flash. Un proces suspendat de Android poate finaliza curățarea abia la reluare sau repornire.

## Invitații și interfață

- [Testele de contact](test/core_contacts_test.dart) acoperă invitații istorice, decodarea mesajului complet și un schimb de mesaje între două profiluri simulate. [Validarea interfeței](test/reading_size_test.dart) verifică previzualizarea contactului, butonul dezactivat pentru un link de instalare sau cod deteriorat, salvarea dimensiunii textului, ecranul de 320 dp la 140% în română și engleză și anularea dezactivării apelurilor.
- Schema Android `messenger-mesh://add/` nu necesită un site. Unele aplicații nu o fac apăsabilă și alte aplicații pot înregistra aceeași schemă. Lipește mesajul direct în Messenger dacă ai dubii. Persoana sau aplicația căreia îi trimiți invitația poate vedea numele, cheile publice și codul de asociere. Verifică identitatea separat.
- [Cele șase capturi](tool/preview_rtc_settings_test.dart) sunt randări Flutter cu profiluri fictive și stări simulate. Probele automate nu verifică accesul la o stație Meshtastic fizică, livrarea printr-un operator sau selectorul de aplicații Android.

## Verificarea pachetului

Analiza Dart a trecut. Au trecut **997 teste Flutter** și **227 de teste JVM**. Am recompilat codul Dart pentru ARM64 și codul Android, am actualizat manifestul și am păstrat resursele și bibliotecile native neschimbate din pachetul 0.66.78. Pachetul păstrează cheia de semnare de test, identificatorul și permisiunile din 0.66.78. Am verificat semnătura, arhitectura, manifestul și absența integrării cu telefonia și agenda.

APK SHA-256 `5ccc163b0a41e9c375598e288d45292ec4890562987ebb53a28454cc5199e010`

[Instalare și capturi](VERSIUNE-0.66.79.md)
