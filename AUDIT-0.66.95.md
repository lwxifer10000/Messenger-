# Messenger 0.66.95 · Verificări și limite

Versiune de test pentru Android 12+ ARM64. Am verificat indicatorul, sesiunea locală și pachetul semnat. Previzualizările în [tema închisă](docs/messenger-0.66.95-key-dark.png) și în [tema deschisă](docs/messenger-0.66.95-key-light.png) provin din interfața Flutter cu date de test. Nu am instalat pachetul pe telefoane fizice.

## Ce confirmă cheia verde

[Indicatorul din chat](lib/ui/components/session_key_badge.dart) folosește aceeași verificare locală ca profilul contactului. [SignalCore](android/app/src/main/java/io/github/nahida4479/ripplo/crypto/SignalCore.kt) verifică identitatea salvată, existența unei sesiuni Signal compatibile și evidența locală a inițierii sesiunii cu o precheie postcuantică de unică folosință. Pe telefonul care a generat cheia, confirmarea apare după consumarea ei. Telefoanele pot afișa pictograma la momente diferite.

Cheia descrie inițierea sesiunii. Verificarea persoanei prin QR, livrarea unui mesaj, citirea lui și protecția apelurilor sunt chestiuni distincte. Fiecare mesaj ulterior folosește mecanismele sesiunii Signal. Detaliile despre schimbul de chei se găsesc în [documentația versiunii 0.66.94](AUDIT-0.66.94.md).

La schimbarea sesiunii, modulul Android trimite interfeței o notificare locală fără conținutul mesajelor sau material criptografic secret. Interfața verifică din nou starea și ignoră răspunsurile întârziate ale verificărilor anterioare. Pictograma rămâne ascunsă pentru grupuri, cereri de contact, conflicte de identitate și verificări nereușite. Absența ei poate fi temporară și nu dovedește că mesajele sunt necriptate.

## Teste și pachet

- [Testele interfeței](test/session_key_badge_test.dart) acoperă actualizarea în conversație, revenirea din fundal, profilul contactului, răspunsuri întârziate, erori, conflicte de identitate, grupuri și nume lungi pe ecrane înguste.
- [Testele native](android/app/src/test/java/io/github/nahida4479/ripplo/crypto/SignalPostQuantumTest.kt) verifică inclusiv notificarea la inițierea și resetarea sesiunii cu două instanțe libsignal pe JVM. O eroare a observatorului nu trebuie să împiedice procesarea mesajului.
- Analiza statică Dart a trecut. Au trecut **1.156 teste Flutter** și **46 de teste JVM**. Aceste verificări interne nu înlocuiesc un audit criptografic independent.
- Am recompilat codul Flutter AOT pentru ARM64 și modulul Android Java/Kotlin. Am păstrat bibliotecile și resursele din pachetul 0.66.94. Compilarea a raportat avertismente privind API-uri depreciate și clase de bază lipsă din bibliotecile de compilare D8. Am verificat semnătura, arhitectura, versiunile, lipsa componentelor de telefonie și egalitatea permisiunilor cu 0.66.94.

APK de 73.015.396 octeți

SHA-256 al APK-ului `26c36eb07191d8e10cd5a32290899749534d7c26e6a5f9367679886db6bb056c`

SHA-256 al certificatului `9fec8def5509917e6a1abb0a018e56691df9f3e034ae832ffd2204306fb532d6`
