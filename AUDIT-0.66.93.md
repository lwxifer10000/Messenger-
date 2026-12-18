# Messenger 0.66.93 · Verificări și limite

Versiune de test pentru Android 12+ ARM64. Am verificat codul, comportamentul interfeței și pachetul semnat. Imaginile din ghid provin din versiunea 0.66.91 și folosesc date de test. Testele folosesc participanți simulați. Nu am instalat pachetul pe telefoane fizice.

## Sesiunea Signal

[Motorul de mesagerie](android/app/src/main/java/io/github/nahida4479/ripplo/crypto/SignalCore.kt) folosește în continuare libsignal 0.108.5. Stabilirea sesiunii combină X25519 și Kyber-1024 prin PQXDH. Biblioteca gestionează și SPQR, mecanismul de actualizare a secretelor postcuantice pe parcursul conversației. Protecția hibridă exista deja în versiunea precedentă. Modificările din această versiune privesc gestionarea cheilor și verificarea locală a sesiunii.

- **Invitații.** [Asocierea SimpleX](lib/core/messenger_invites.dart) permite trimiterea unei prechei Kyber semnate, de unică folosință, pentru fiecare sens al unei noi asocieri compatibile. Autentificarea cererii și răspunsului acoperă invitația și ambele seturi de chei publice. După o cerere `J2`, telefonul acceptă numai un răspuns `A2` valid. Compatibilitatea cu cititoarele vechi permite în continuare inițierea în formatul `J1`. Codurile QR și linkurile vechi folosesc setul reutilizabil.
- **Folosirea cheii.** Aplicația [gestionează precheile](android/app/src/main/java/io/github/nahida4479/ripplo/crypto/SignalPreKeys.kt) separat de sesiunile deja stabilite. Cheia de unică folosință este legată de identitatea completă a destinatarului. La semnalul de consum al libsignal, aplicația șterge cheia privată din stocarea locală. Cheile nefolosite expiră la 90 de zile. Limita este de 256 de chei în așteptare. Linkul în sine expiră după 48 de ore. Distribuie invitația în privat și verifică persoana prin QR.
- **Rotație.** La inițializare și periodic în timpul utilizării, Messenger verifică vârsta perechii de prechei semnate EC și Kyber. Le înlocuiește după 30 de zile, păstrând identitatea și sesiunile. Precheile vechi sunt acceptate 90 de zile după înlocuire. Un mesaj text scurt eligibil poate transmite noile chei publice prin sesiunea criptată. Până la confirmare, aplicația încearcă din nou cel mult o dată pe zi pentru aceeași generație. Un contact inactiv poate rămâne cu date vechi. Dacă sesiunea se pierde după expirarea lor, poate fi necesară o invitație nouă.
- **Restaurare.** Copiile noi păstrează identitatea, identificatorul de înregistrare și perechea reutilizabilă curentă. Cheile retrase, cheile de unică folosință și starea sesiunilor rămân în afara exportului. Protejează și copiile mai vechi, care pot conține secrete valabile la data salvării.
- **Profil.** [Indicatorul](lib/ui/views/contact_profile_view.dart) verifică local identitatea cunoscută, existența unui lanț de trimitere și versiunea sesiunii Signal, cel puțin 4. Eticheta descrie tehnologia bibliotecii. Ea nu verifică SPQR în fiecare mesaj, folosirea unei chei unice în trecut, livrarea sau identitatea reală a persoanei.

## Verificări și limite

- [Testele native](android/app/src/test/java/io/github/nahida4479/ripplo/crypto/SignalPostQuantumTest.kt) acoperă consumul cheii, refuzul altei identități, expirarea, rotația, mesajele întârziate și duplicate. În proba bidirecțională, toate cele 128 de mesaje au conținut date SPQR înainte și după reîncărcarea sesiunilor. Am verificat și [restaurarea după rotație](android/app/src/test/java/io/github/nahida4479/ripplo/data/RestorePolicyTest.kt).
- [Testele de asociere](test/simplex_test.dart) acoperă versiunile mixte, răspunsul vechi la o cerere nouă și modificarea datelor de asociere. Separat, o probă locală cu două instanțe libsignal și transport SimpleX simulat a verificat asocierea, trimiterea unui mesaj pus în așteptare, răspunsurile, confirmările și reacțiile.
- Aceste verificări interne nu constituie un audit criptografic independent. Mai trebuie verificată asocierea între telefoane fizice prin relee SimpleX reale. Protecția descrisă privește conținutul mesajelor. Autentificarea identității folosește în continuare criptografie clasică. Apelurile WebRTC, metadatele de transport și securitatea dispozitivelor au riscuri separate.

## Pachetul Android

Analiza statică Dart a trecut. Au trecut **1.148 teste Flutter** și **43 de teste JVM** pentru Signal, notificări, Bluetooth, locație, restaurare și fișiere. Am recompilat codul Flutter AOT pentru ARM64 și modulul Android Java/Kotlin. Am refolosit resursele și bibliotecile din [pachetul de bază](README.md#apk-de-test). Compilatorul a raportat API-uri depreciate și clase de bază lipsă din bibliotecile de compilare D8. Am verificat semnătura, arhitectura, versiunile, lipsa componentelor de telefonie și egalitatea permisiunilor cu 0.66.92.

- APK de 73.007.207 octeți
- SHA-256 al APK-ului `7bb8843640b1f2c9bb6533728cca94f9a0709204a711e95ff450e56e5b6ff7a1`
- SHA-256 al certificatului `9fec8def5509917e6a1abb0a018e56691df9f3e034ae832ffd2204306fb532d6`
