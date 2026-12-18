# Messenger 0.66.97 · Verificări și limite

Versiune de test pentru Android 12+ ARM64. Previzualizările listei și ale antetului de grup provin din interfața Flutter cu date fictive. Nu am instalat pachetul pe telefoane fizice.

## Condiția de afișare

În Messenger, [lista membrilor grupului](lib/core/messenger_messages.dart) conține identificatorii celorlalți participanți. Telefonul utilizatorului își verifică sesiunea Signal cu fiecare dintre aceștia. [Cheia verde](lib/ui/components/session_key_badge.dart) apare numai când fiecare sesiune a trecut [verificarea locală](lib/core/messenger_core.dart) a utilizării unei chei postcuantice de unică folosință. Se aplică aceeași regulă în lista de conversații, în antet și în meniul grupului.

O listă lipsă, goală, prea mare, cu intrări invalide, duplicate sau cu identificatorul propriu nu poate produce o confirmare. Un contact lipsă, o identitate necorespunzătoare, o cerere în așteptare, un conflict sau o eroare de verificare mențin cheia ascunsă. La schimbarea sesiunii unui contact se retrage confirmarea anterioară și se reia verificarea pentru acea persoană. Rândurile vizibile și meniul pot folosi în comun rezultatul local pentru aceeași identitate. La eliberarea ultimului indicator care o folosește, aplicația închide ascultarea evenimentelor pentru acea sesiune.

Fiecare telefon cunoaște doar propriile sesiuni. Cheia nu certifică legăturile private dintre ceilalți participanți, identitatea persoanelor prin QR sau fiecare mesaj din istoric. Absența ei nu înseamnă că mesajele sunt necriptate. Indicatorul nu transmite starea către grup. [Mecanismul criptografic](AUDIT-0.66.94.md) și [verificarea sesiunii](AUDIT-0.66.95.md) rămân neschimbate.

## Teste și pachet

- [Testele interfeței](test/session_key_badge_test.dart) acoperă grupuri de 2, 3 și 20 de membri, ultima confirmare lipsă, grupuri cu participanți comuni, schimbarea listei, răspunsuri întârziate, conflicte, erori, resetări, nume lungi și actualizarea simultană a meniului și a antetului. Am verificat [textele din ambele limbi](test/i18n_test.dart).
- Analiza statică Dart a trecut. Au trecut **1.165 teste Flutter** și **46 de teste JVM**. Aceste verificări interne nu înlocuiesc un audit criptografic independent.
- Am recompilat codul Flutter AOT pentru ARM64. Am verificat că modulul Android Java/Kotlin, resursele, bibliotecile native de criptografie și permisiunile sunt identice cu cele din 0.66.96. Am verificat semnătura, arhitectura, versiunile și absența componentelor de telefonie.

APK de 73.019.494 octeți

SHA-256 al APK-ului `744df68fbde34d5798eac060be6492bea589148bdd7dcb8adc304b73131992e2`

SHA-256 al certificatului `9fec8def5509917e6a1abb0a018e56691df9f3e034ae832ffd2204306fb532d6`
