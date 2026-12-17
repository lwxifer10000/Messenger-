# Messenger 0.66.74 · Confirmări de citire

[Implementarea](lib/core/messenger_reads.dart) transmite doar identificatorii solicitați în conversații individuale, în loturi de maximum 24. Sunt păstrate până la 256 de identificatoare recente pentru fiecare listă de așteptare. Reîncercarea folosește legătura disponibilă. Confirmările nu sunt garantate dacă releul pierde un mesaj deja preluat.

Destinatarul verifică activarea locală, expeditorul autentificat, conversația și mesajul înainte de aplicarea unei confirmări. O confirmare de citire poate sosi înainte de confirmarea obișnuită de livrare. Starea rămâne separată de coada de retrimitere.

[Testele locale](test/core_msgs_test.dart) acoperă acordul, mesajele anterioare activării și oprirea înainte de expediere. [Testele SimpleX](test/simplex_test.dart) verifică schimbul simulat prin releu, persistența și absența duplicatelor. [Testele vizuale](test/message_receipt_test.dart) verifică spațiul ocupat lângă oră. Am revizuit imaginile de referință afectate de noua opțiune în ambele teme.

Am recompilat codul Flutter și manifestul. Codul nativ Android și bibliotecile terțe provin din versiunea 0.66.73.

## Verificări

Analiza statică Dart a trecut. Au trecut **1045 teste Flutter**. Am verificat semnătura APK-ului, structura ARM64 și alinierea bibliotecilor, precum și identitatea pachetului Android față de 0.66.73. Versiunea folosește aceeași cheie de test, fără permisiuni suplimentare. Nu am instalat APK-ul pe dispozitive fizice. Pentru utilizarea zilnică recomand o copie de siguranță criptată înainte de instalare.

APK SHA-256 `898cba00bb99b40082c82aa6d954b35f0a8d340fb000990160cd4795bfb0c44c`

[Instalare și utilizare](VERSIUNE-0.66.74.md)
