# Messenger 0.66.89 · Verificări și limite

Versiune de test pentru Android 12+ ARM64. Am verificat codul, comportamentul interfeței și pachetul semnat. Capturile sunt realizate în Flutter cu date de test. Testele folosesc participanți simulați. Nu am instalat pachetul pe telefoane fizice.

## Reacții după reconectare

- Am reprodus trimiterea multiplă în [testul pentru coada de mesaje](test/outbox_regression_test.dart). După o schimbare, coada păstra atât reacția inițială, cât și pe cea nouă. [Messenger](lib/core/messenger_messages.dart) așteaptă acum salvarea noii reacții înainte să o scoată din coadă pe cea anterioară.
- Am verificat modificări rapide, înlocuirea în timpul criptării, păstrarea unei reacții la alt mesaj, un răspuns scris cu același emoji și redeschiderea istoricului cu marcaje de timp în ordine inversă. [Recuperarea cozii](lib/core/messenger_core.dart) compară numărul modificării pentru fiecare pereche de conversație și mesaj. Restaurarea unei copii de siguranță păstrează regula de retrimitere manuală.
- În testul cu trei participanți, primul destinatar primește reacția și apoi retragerea, iar destinatarul deconectat primește doar retragerea. O reacție deja predată unui releu sau transmisă pe rețea poate fi văzută înainte de sosirea modificării. Nu am testat livrarea pe relee publice sau pe telefoane reale.
- [Testele SimpleX](test/simplex_test.dart) simulează întreruperea încărcării pe releu și pierderea confirmării după ce telefonul destinatar a primit reacția. Primul caz păstrează doar ultima reacție la reconectare, iar al doilea permite retragerea ei fără a aștepta vechea confirmare.
- [Lista de mesaje în așteptare](docs/messenger-0.66.89-pendingReactions.png) folosește aceeași componentă animată ca meniul din chat. [Testele interfeței](test/outbox_view_test.dart) verifică etichetele în română și engleză și diferența dintre reacții, retrageri și emojiurile din text.

## Pachetul Android

Analiza statică Dart a trecut. Au trecut **1.111 teste Flutter** în suita principală, **2 teste suplimentare cu releu SimpleX simulat** și **24 de teste JVM** pentru notificări, Bluetooth, locație, restaurare și fișiere. Am recompilat codul Flutter AOT pentru ARM64 și modulul Android Java/Kotlin. Am refolosit resursele și bibliotecile din [pachetul de bază](README.md#apk-de-test). Compilatorul a raportat API-uri depreciate și clase de bază lipsă din bibliotecile de compilare D8. Am verificat semnătura, arhitectura, versiunile, lipsa componentelor de telefonie și egalitatea permisiunilor cu 0.66.88.

- APK de 72.982.630 octeți
- SHA-256 al APK-ului `562d440d158ab63f97660a945fb3d714fd2c9a10722a819e6ba8c0f9cb72c6b6`
- SHA-256 al certificatului `9fec8def5509917e6a1abb0a018e56691df9f3e034ae832ffd2204306fb532d6`
