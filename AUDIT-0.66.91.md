# Messenger 0.66.91 · Verificări și limite

Versiune de test pentru Android 12+ ARM64. Am verificat codul, comportamentul interfeței și pachetul semnat. Capturile sunt realizate în Flutter cu date de test. Testele folosesc participanți simulați. Nu am instalat pachetul pe telefoane fizice.

## Confirmarea livrării prin SimpleX

- [Recepția și confirmările](lib/core/messenger_mobile.dart) folosesc în continuare evenimentele native. Dacă lipsește un eveniment, la următorul ciclu de sincronizare se verifică și starea locală a inboxului, la intervale de aproximativ 2 secunde în prim-plan și 4 secunde în fundal. Android trebuie să permită rularea aplicației. Nu se trimite un mesaj de prezență la fiecare verificare.
- La revenirea în prim-plan, Messenger solicită o verificare inclusiv dacă sincronizarea anterioară este încă activă. O schimbare a rețelei devansează o încercare rămasă, fără a reinițializa contorul.
- După preluarea de către releu, pentru un mesaj sau o reacție se pot cere până la cinci confirmări pe destinatar într-un ciclu de verificare. Primele trei sunt apropiate, ultimele două mai rare. Aplicația poate alterna între rute deja asociate. Cererea criptată conține identificatorul mesajului. Se păstrează politica existentă de reîncercare a livrării după o oră.
- [Destinatarul](lib/core/messenger_internet.dart) verifică identitatea expeditorului și salvarea mesajului înainte de a răspunde. Acceptarea de către releu sau pornirea telefonului nu dovedesc livrarea. Confirmarea de citire rămâne separată.
- [Testele SimpleX](test/simplex_test.dart) simulează un eveniment nativ pierdut, revenirea rapidă în aplicație, schimbarea rețelei după trei cereri pierdute și o reacție confirmată pe o a doua rută. Verifică și că un mesaj nesalvat rămâne fără confirmare. [O bifă](docs/messenger-0.66.91-relayWaiting.png) · [Două bife](docs/messenger-0.66.91-relayConfirmed.png).
- Nu am testat livrarea pe operatori mobili reali. Dacă aplicația este oprită sau ambele rute sunt indisponibile, confirmarea poate întârzia. Din starea văzută de expeditor nu se poate determina dacă întârzie mesajul sau răspunsul.

## Reacții în conversații

- [Interfața](lib/ui/views/message_actions.dart) reia animația simbolului când se schimbă componența grupului care a reacționat. Panoul oferă o previzualizare și un salt la mesajul inițial. Pentru locații afișează eticheta fără coordonate.
- [Conversația](lib/ui/views/conversation_view.dart) păstrează poziția unui mesaj vizibil când apar reacții mai sus în istoric. [Testele](test/message_actions_test.dart) acoperă animații active și dezactivate, modificări cu același număr de reacții, poziția de citire și revenirea la mesaj.
- [Demonstrația animată](docs/messenger-0.66.91-reactions.gif) cuprinde 144 de cadre din [interfața Flutter](tool/preview_rtc_settings_test.dart). [Grup](docs/messenger-0.66.91-groupReactions.png) · [Lista persoanelor](docs/messenger-0.66.91-reactionDetails.png).

## Pachetul Android

Analiza statică Dart a trecut. Au trecut **1.129 teste Flutter** și **24 de teste JVM** pentru notificări, Bluetooth, locație, restaurare și fișiere. Am recompilat codul Flutter AOT pentru ARM64 și modulul Android Java/Kotlin. Am refolosit resursele și bibliotecile din [pachetul de bază](README.md#apk-de-test). Compilatorul a raportat API-uri depreciate și clase de bază lipsă din bibliotecile de compilare D8. Am verificat semnătura, arhitectura, versiunile, lipsa componentelor de telefonie și egalitatea permisiunilor cu 0.66.90.

- APK de 72.990.820 octeți
- SHA-256 al APK-ului `860389e0743442753631c05da1649ee7e03348d7cca1fcca92caa66a209e5b51`
- SHA-256 al certificatului `9fec8def5509917e6a1abb0a018e56691df9f3e034ae832ffd2204306fb532d6`
