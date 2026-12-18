# Messenger 0.66.88 · Verificări și limite

Versiune de test pentru Android 12+ ARM64. Am verificat codul, comportamentul interfeței și pachetul semnat. Capturile sunt realizate în Flutter cu date de test. Testele folosesc participanți simulați. Nu am instalat pachetul pe telefoane fizice.

## Reacții și notificări

- Am reprodus derularea nedorită la un citat după deschiderea meniului de reacții. [Conversația](lib/ui/views/conversation_view.dart) folosește acum gestul de apăsare lungă din Flutter, astfel încât acesta anulează atingerea scurtă a citatului. [Testele meniului](test/message_actions_test.dart) verifică separat cele două gesturi, ciorna și numărul de reacții în grup.
- Am verificat [livrarea locală](test/core_msgs_test.dart) între două persoane și într-un grup cu trei participanți. Adăugarea, schimbarea și retragerea reacției păstrează previzualizarea, ora și numărul de mesaje necitite. La deschiderea istoricului, [codul de mesagerie](lib/core/messenger_messages.dart) repară o previzualizare din versiunile precedente dacă ora și textul coincid cu ultima reacție stocată.
- Retragerea se păstrează în istoricul criptat pentru ordonarea corectă a evenimentelor. [Testele Flutter](test/core_contacts_test.dart) verifică livrarea în ordine inversă și notificările. [Android](android/app/src/main/java/io/github/nahida4479/ripplo/platform/Opener.kt) păstrează retragerea pentru sincronizare și suprimă alerta. Un ✖️ trimis ca mesaj obișnuit rămâne vizibil. Dispozitivele cu versiuni mai vechi pot afișa în continuare simbolul pentru o retragere.
- Toate cele șase reacții rapide folosesc animațiile din galeria de 144 de emoji. [Exemplu în grup](docs/messenger-0.66.88-groupReactions.png).

## Pachetul Android

Analiza statică Dart a trecut. Au trecut **1.103 teste Flutter** și **24 de teste JVM** pentru notificări, Bluetooth, locație, restaurare și fișiere. Am recompilat codul Flutter AOT pentru ARM64 și modulul Android Java/Kotlin. Am refolosit resursele și bibliotecile din [pachetul de bază](README.md#apk-de-test). Compilatorul a raportat API-uri depreciate și clase de bază lipsă din bibliotecile de compilare D8. Am verificat semnătura, arhitectura, versiunile, lipsa componentelor de telefonie și egalitatea permisiunilor cu 0.66.87.

- APK de 72.978.532 octeți
- SHA-256 al APK-ului `3361d2fc164e43fd8b3155b5fcf829e795d36f9ae00b2dceab0c5b10c2673f64`
- SHA-256 al certificatului `9fec8def5509917e6a1abb0a018e56691df9f3e034ae832ffd2204306fb532d6`
