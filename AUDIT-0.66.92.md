# Messenger 0.66.92 · Verificări și limite

Versiune de test pentru Android 12+ ARM64. Am verificat codul, comportamentul interfeței și pachetul semnat. Imaginile din ghid provin din versiunea 0.66.91 și folosesc date de test. Testele folosesc participanți simulați. Nu am instalat pachetul pe telefoane fizice.

## Securitatea mesageriei

- [La primire](lib/core/messenger_contacts.dart), aplicația compară cheia de identitate cu cea cunoscută a contactului, dacă aceasta există. [Confirmările prin SimpleX](lib/core/messenger_internet.dart) pentru o reacție nouă verifică și numărul modificării și mesajul la care se referă.
- [Răspunsurile și reacțiile](lib/core/messenger_messages.dart) folosesc identificatorul mesajului și pe cel al autorului. Fragmentele și categoriile de fișiere furnizate de expeditor nu sunt folosite la citare. Când există un original salvat, aplicația verifică autorul și conversația inclusiv înaintea retragerii. O referință primită înaintea originalului poate fi păstrată fără text. [Interfața](lib/ui/views/conversation_view.dart) afișează citatul doar din istoricul disponibil în aceeași conversație și folosește eticheta pentru locații. Această regulă se aplică și mesajelor vechi la afișare. Versiunile anterioare pot afișa un răspuns nou fără textul citat.
- [Testele de mesagerie](test/core_msgs_test.dart) acoperă nepotrivirea unui citat, izolarea dintre conversații, autorul care nu face parte din grup, ordinea de sosire și retragerile. [Testele interfeței](test/message_actions_test.dart) verifică citarea din istoricul vechi.
- Aceste verificări nu schimbă algoritmii criptografici. Verifică separat identitatea contactului prin codul QR. Un destinatar poate copia mesajele pe care le-a primit, iar retragerea nu poate șterge copiile independente.

## Blocare și recuperare

- [Blocarea](lib/services/app_lock.dart) refuză autentificarea când lipsește blocarea sigură a telefonului sau când rezultatul sosește cât timp aplicația este ascunsă. La schimbarea profilului, rezultatele vechi sunt ignorate. [Interfața blocată](lib/app_shell.dart) exclude conversațiile de la citirea prin servicii de accesibilitate, de la focalizare și de la atingere.
- [Codul de recuperare](lib/ui/components/backup_card.dart) se afișează după autentificare, cu protecția Android `FLAG_SECURE`. Când Messenger trece în fundal, codul dispare din interfață. Copierea și salvarea în managerul de parole sunt acțiuni separate. Câmpurile de introducere maschează cifrele și cer tastaturii să nu învețe din ele.
- [Protecția ferestrei și a clipboardului](android/app/src/main/java/io/github/nahida4479/ripplo/bridge/WindowPrivacy.kt) separă blocarea aplicației de afișarea codului. După 60 de secunde, Messenger încearcă să elimine numai propria copie a codului. Poate reîncerca la revenirea în aplicație. Android poate suspenda aplicația sau restricționa accesul la clipboard. Un istoric al tastaturii, un dispozitiv compromis sau o copie făcută în altă aplicație nu pot fi controlate de Messenger.
- [Teste pentru blocare](test/services/lock_test.dart) · [Teste pentru recuperare](test/components/backup_card_test.dart) · [Teste pentru fereastră și clipboard](android/app/src/test/java/io/github/nahida4479/ripplo/bridge/WindowPrivacyTest.kt).
- Verificările sunt interne. Pentru validarea pe dispozitiv sunt necesare probe cu autentificarea Android, capturile de ecran, ecranul de aplicații recente, managerul de parole și clipboardul telefonului. Protocolul criptografic și bibliotecile terțe nu au fost auditate independent în această etapă.

## Pachetul Android

Analiza statică Dart a trecut. Au trecut **1.142 teste Flutter** și **26 de teste JVM** pentru notificări, Bluetooth, locație, restaurare și fișiere. Am recompilat codul Flutter AOT pentru ARM64 și modulul Android Java/Kotlin. Am refolosit resursele și bibliotecile din [pachetul de bază](README.md#apk-de-test). Compilatorul a raportat API-uri depreciate și clase de bază lipsă din bibliotecile de compilare D8. Am verificat semnătura, arhitectura, versiunile, lipsa componentelor de telefonie și egalitatea permisiunilor cu 0.66.91.

- APK de 72.994.917 octeți
- SHA-256 al APK-ului `9389b97bd66f0b6347c2fd3eeb53c29de895c98dd8bcc9ea1a44775d6689d787`
- SHA-256 al certificatului `9fec8def5509917e6a1abb0a018e56691df9f3e034ae832ffd2204306fb532d6`
