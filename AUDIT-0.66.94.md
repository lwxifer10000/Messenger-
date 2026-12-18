# Messenger 0.66.94 · Verificări și limite

Versiune de test pentru Android 12+ ARM64. Am verificat codul, comportamentul interfeței și pachetul semnat. Imaginile din ghid provin din versiunea 0.66.91 și folosesc date de test. Testele folosesc participanți simulați. Nu am instalat pachetul pe telefoane fizice.

## Schimbul pentru contacte existente

[Codul Dart](lib/core/messenger_session_upgrade.dart) transmite semnalul de compatibilitate într-un mesaj criptat. Un contact acceptat, cu identitate cunoscută, fără conflict și fără restaurare în curs, poate negocia o nouă sesiune. Mesajele de control circulă individual prin SimpleX sau direct, fără identificator de mesaj de chat, notificare ori confirmare de citire. Modul exclusiv LoRa și motorul de dezvoltare sunt excluse.

[SignalCore](android/app/src/main/java/io/github/nahida4479/ripplo/crypto/SignalCore.kt) verifică cheia completă de identitate, versiunea și existența sesiunii. Ordinea identificatorilor Signal stabilește un singur inițiator chiar dacă telefoanele trimit simultan. Cererea include 16 octeți aleatorii. Răspunsul trebuie să corespundă aceleiași cereri în intervalul de 48 de ore. Reîncercările folosesc aceeași ofertă, iar generarea unei oferte diferite este limitată la una pe zi pentru același contact.

Biblioteca libsignal 0.108.5 verifică semnăturile și inițiază o sesiune hibridă PQXDH cu o precheie Kyber-1024 destinată acelui contact. Biblioteca gestionează în continuare SPQR. La prima folosire de către destinatar, cheia privată de unică folosință este eliminată din stocarea locală. Starea schimbului se păstrează în depozitul criptat local și este exclusă din copiile de siguranță. Rotația la 30 de zile a precheilor reutilizabile rămâne activă.

Schimbul nu cere ștergerea sesiunii vechi. Libsignal poate procesa mesaje întârziate folosind stările anterioare pe care încă le păstrează. Duplicatele identificate de bibliotecă sunt refuzate separat, pentru a evita o resetare inutilă. La pierderea unei cereri sau oferte, un mesaj ulterior poate relua schimbul. Aplicația limitează încercările repetate la una pe etapă și contact în 30 de secunde.

[Profilul](lib/ui/views/contact_profile_view.dart) afișează folosirea unei chei de unică folosință când telefonul are o sesiune compatibilă și a înregistrat local inițierea cu această cheie sau consumul ei. Telefoanele pot afișa starea în momente diferite. Confirmarea identității reale prin codul QR rămâne separată. Mesajele anterioare, inclusiv cel care declanșează schimbul, păstrează protecția inițială.

## Verificări și limite

- [Testele native](android/app/src/test/java/io/github/nahida4479/ripplo/crypto/SignalPostQuantumTest.kt) acoperă consumul cheii, refuzul altei identități, expirarea, rotația, mesajele întârziate și duplicate. În proba bidirecțională, toate cele 128 de mesaje au conținut date SPQR înainte și după reîncărcarea sesiunilor. Am verificat și [restaurarea după rotație](android/app/src/test/java/io/github/nahida4479/ripplo/data/RestorePolicyTest.kt).
- [Testele pentru comenzile interne](test/session_upgrade_test.dart) verifică solicitări neacceptate, conflicte de identitate, tipuri și lungimi nevalide, LoRa și mesaje repetate.
- Am testat două instanțe libsignal pe JVM, cu transport local și SimpleX simulat, inclusiv trimitere simultană, declanșare printr-un singur mesaj, păstrarea codului de siguranță și continuarea conversației. O probă mixtă a folosit motorul nativ 0.66.93 cu semnalul de compatibilitate dezactivat. Am verificat și asocierea nouă prin link cu răspunsuri, confirmări și reacții.
- Testele native includ cereri reluate după repornire, răspunsuri cu semnătură incorectă, expirare, consumul unic, pierderea primului pachet al sesiunii noi, livrări întârziate în ambele sensuri și revenirea la o sesiune cu precheie reutilizabilă după recuperare.
- Aceste verificări interne nu constituie un audit criptografic independent. Mai trebuie verificată asocierea între telefoane fizice prin relee SimpleX reale. Protecția descrisă privește conținutul mesajelor. Autentificarea identității folosește în continuare criptografie clasică. Apelurile WebRTC, metadatele de transport și securitatea dispozitivelor au riscuri separate.

## Pachetul Android

Analiza statică Dart a trecut. Au trecut **1.150 teste Flutter** și **45 de teste JVM** pentru Signal, notificări, Bluetooth, locație, restaurare și fișiere. Am recompilat codul Flutter AOT pentru ARM64 și modulul Android Java/Kotlin. Am refolosit resursele și bibliotecile din [pachetul de bază](README.md#apk-de-test). Compilatorul a raportat API-uri depreciate și clase de bază lipsă din bibliotecile de compilare D8. Am verificat semnătura, arhitectura, versiunile, lipsa componentelor de telefonie și egalitatea permisiunilor cu 0.66.93.

- APK de 73.015.396 octeți
- SHA-256 al APK-ului `7869148b88c3c9e8d56b65e7a81f1bbe2a495b1604522fa6c547a6a677a3201e`
- SHA-256 al certificatului `9fec8def5509917e6a1abb0a018e56691df9f3e034ae832ffd2204306fb532d6`
