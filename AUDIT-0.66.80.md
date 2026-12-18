# Messenger 0.66.80 · Verificări și limite

Versiune de test pentru Android 12+ ARM64, cod 6680. Verificări interne, fără audit criptografic independent și fără instalare pe telefoane fizice.

## Asocierea la distanță

[Formatul invitației](lib/crypto/contact_card_codec.dart) include numele, cheia publică de identitate, data expirării, o valoare aleatoare de 32 de octeți și invitația SimpleX. Suma de control detectează coruperea accidentală. Păstrează linkul privat. Cine îl obține poate încerca să se asocieze înaintea destinatarului. O aplicație care primește textul partajat sau care gestionează aceeași schemă de link poate vedea invitația. Dacă ai dubii, lipește mesajul direct în Messenger și compară identificatorul cu prietenul pe o cale de încredere.

[Asocierea](lib/core/messenger_invites.dart) folosește o singură conexiune SimpleX pentru fiecare invitație. Dovada folosește mecanismul de identitate existent și ține cont de sensul schimbului, de amprenta invitației și de datele de contact transmise. Pachetul cu prechei se schimbă în canalul SimpleX. Asocierea nu acordă automat statutul de contact verificat. Activarea exclusiv pentru invitație nu înscrie automat toate celelalte contacte.

- Invitațiile expiră după 48 de ore. Cele în curs sunt păstrate local pentru reluarea după o repornire. Dezactivarea SimpleX anulează asocierile în curs pe dispozitiv. După o restaurare, generează invitații noi.
- [Testele SimpleX](test/simplex_test.dart) includ două profiluri fără vecini locali, mesaje și confirmări în ambele sensuri, reacții, invitații expirate, întreruperea asocierii, repornire și respingerea unei dovezi incorecte.
- Testul de integrare a folosit biblioteca nativă SimpleX pe Linux și un releu SMP local, cu interfața de rețea mobilă simulată. Implementarea Android a identității Signal este înlocuită cu cea de test în această probă. Rămân de verificat rutarea Android a linkurilor și conectivitatea prin operatori mobili și relee publice pe telefoane reale.

## Interfață și istoric

[Reacțiile](lib/core/messenger_messages.dart) folosesc coada de mesaje și o referință fără textul citat. Un număr de ordine pe expeditor permite afișarea ultimei reacții chiar dacă ordinea de livrare diferă. Istoricul local poate păstra evenimentele anterioare. Schimbarea reacției nu garantează ștergerea mesajului de pe dispozitive mai vechi.

[Testele meniurilor](test/message_actions_test.dart) verifică apăsarea lungă pe ambele părți ale conversației, fixarea, selecția, răspunsul, dosarele, marcajul de necitit, arhivarea și reactivarea notificărilor. [Testele de aspect](test/reading_size_test.dart) verifică setările la 320 de pixeli logici și 140% în Android. [Capturile](tool/preview_rtc_settings_test.dart) folosesc date fictive.

## Verificarea pachetului

Analiza Dart a trecut fără probleme. Toate cele **1.003 teste Flutter** au trecut. Codul Dart a fost compilat AOT pentru ARM64. Am actualizat manifestul și am păstrat codul nativ și resursele Android din 0.66.79. Comparația arhivelor a identificat modificări numai în manifest, biblioteca aplicației și semnătură. Permisiunile sunt neschimbate. Am verificat arhiva, semnătura, alinierea bibliotecilor și absența componentelor de telefonie, agendă și Google Play Services.

- APK de 72.273.945 de octeți
- SHA-256 al APK-ului `2dfabd3d810a8cfe353d4e5f9596d751f243b506c7a3cd9fb8699233d87568d3`
- SHA-256 al certificatului `9fec8def5509917e6a1abb0a018e56691df9f3e034ae832ffd2204306fb532d6`
