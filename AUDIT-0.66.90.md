# Messenger 0.66.90 · Verificări și limite

Versiune de test pentru Android 12+ ARM64. Am verificat codul, comportamentul interfeței și pachetul semnat. Capturile sunt realizate în Flutter cu date de test. Testele folosesc participanți simulați. Nu am instalat pachetul pe telefoane fizice.

## Reacții animate în chat și în grupuri

- [Bara de reacții](lib/ui/views/message_actions.dart) folosește aceleași emojiuri ca galeria. Fiecare simbol este identificat prin emoji, numărul de participanți și selecția proprie. Când se schimbă numărul de participanți, se reia animația simbolului respectiv. Retragerea și evenimentele întârziate folosesc aceeași ordine a modificărilor ca în 0.66.89.
- [Conversația](lib/ui/views/conversation_view.dart) calculează lista de reacții înainte de a afișa mesajele și panoul de detalii. Primirea unei reacții nu mai declanșează derularea automată la ultimul mesaj. Panoul prezintă autorii și permite filtrarea pe emoji, schimbarea sau retragerea reacției proprii. Se aplică aceleași permisiuni ca la apăsarea lungă.
- [Testele de interfață](test/message_actions_test.dart) acoperă repornirea selectivă a animației, opțiunea Android de reducere a mișcării, actualizarea filtrelor când o persoană retrage reacția, păstrarea ciornei, conversațiile individuale, grupurile și poziția de citire. Am verificat o lățime de 320 de pixeli logici cu text mărit la 135%.
- [Demonstrația animată](docs/messenger-0.66.90-reactions.gif) cuprinde 144 de cadre generate din [interfața Flutter](tool/preview_rtc_settings_test.dart) cu date fictive. [Grup](docs/messenger-0.66.90-groupReactions.png) · [Lista persoanelor](docs/messenger-0.66.90-reactionDetails.png).
- Am păstrat protocolul, criptarea și mecanismul de retrimitere. Nu am măsurat performanța animațiilor pe telefoane fizice.

## Pachetul Android

Analiza statică Dart a trecut. Au trecut **1.119 teste Flutter** și **24 de teste JVM** pentru notificări, Bluetooth, locație, restaurare și fișiere. Am recompilat codul Flutter AOT pentru ARM64 și modulul Android Java/Kotlin. Am refolosit resursele și bibliotecile din [pachetul de bază](README.md#apk-de-test). Compilatorul a raportat API-uri depreciate și clase de bază lipsă din bibliotecile de compilare D8. Am verificat semnătura, arhitectura, versiunile, lipsa componentelor de telefonie și egalitatea permisiunilor cu 0.66.89.

- APK de 72.990.820 octeți
- SHA-256 al APK-ului `1c226935323c905d22b3424301f896d7280fc4373080fbc999bd7daaedda9b65`
- SHA-256 al certificatului `9fec8def5509917e6a1abb0a018e56691df9f3e034ae832ffd2204306fb532d6`
