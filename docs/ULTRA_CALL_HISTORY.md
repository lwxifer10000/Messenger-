# Apeluri recente în Messenger Ultra

Implementare parțială a cerinței 13. Previzualizările Flutter folosesc contacte și date sintetice.

[Temă întunecată](../test/goldens/calls-recent-dark.png) · [Temă luminoasă](../test/goldens/calls-recent-light.png)

## Ce se schimbă

Ordinea taburilor este Conversații, Apeluri, Contacte, Setări. Ecranul de contacte păstrează căutarea persoanelor din apropiere și radarul. În Apeluri, apasă pe rând pentru a deschide conversația sau pe receptor pentru a reapela. Apelul începe prin mecanismul audio existent. Video necesită activarea camerei. Apelurile pierdute au text explicit și culoare distinctă.

Lista cuprinde cel mult 200 de referințe recente, numai pentru apeluri individuale înregistrate în istoric de la această modificare. Filtrele sunt Toate, Pierdute, Audio și Video. Direcția, rezultatul, durata și utilizarea video provin din sesiunea locală. Data este ora încheierii pe dispozitiv. Câmpul video urmărește trimiterea acceptată sau recepția cadrelor și supraviețuiește închiderii camerei. Nu dovedește că destinatarul a vizionat imaginea. Negocierea capabilităților fără cadre rămâne în categoria Audio.

## Persistență și confidențialitate

CallManager finalizează apelul, iar Messenger Core adaugă metadatele callRecord în mesajul de sistem existent. Db păstrează în recentCallsV1 o listă criptată de ID-uri, fără nume, text, conținut audio sau video. Citirea rezolvă numai mesaje locale de sistem și contacte existente. Nu se citesc integral conversațiile. La ieșirea din tab citirea se oprește între rânduri. Ștergerea mesajului elimină rezultatul vizibil. ID-ul aleator poate rămâne în index până la rotație. Istoricul vechi rămâne în conversații, fără deducerea informațiilor lipsă din traduceri.

Salvarea mesajului și a indexului sunt două scrieri separate. O întrerupere între ele poate lăsa un apel vizibil numai în conversație. Reapelarea folosește Core.startCall, verificarea consimțământului și politica de rutare existente. Nu s-au introdus permisiuni sau acces la jurnalul telefonic Android. Nu sunt incluse apelurile de grup, capturarea sau redarea înregistrărilor.

## Probe reproductibile

- Testele din test/call_history_test.dart acoperă scrieri concurente, redeschiderea stocării de test cu cheia corectă, eliminarea dublurilor, limita de 200 la 204 apeluri, ignorarea textelor istorice fără metadate, invitația repetată, microfon refuzat, filtre, deschiderea conversației și ștergerea.
- test/views/calls_view_golden_test.dart compară ambele teme în română și verifică ecranul îngust la 320 dp și factor de scalare 1,5. test/app_smoke_test.dart verifică taburile, glisarea și revenirea.
- test/internet_calls_test.dart verifică apelul în ambele sensuri cu transporturi simulate. În testul suplimentar porniți un releu SMP izolat pe 127.0.0.1. Configurați TEST_SMP_FILE cu calea fișierului de adresă, TEST_SIMPLEX_LIB și dependențele bibliotecii native Linux. Rulați comanda de mai jos.

```bash
TEST_CALL_SMP=1 flutter test --no-pub test/internet_calls_test.dart --plain-name 'recent calls with native SMP'
```

Trei rulări au trecut cu doi clienți SimpleX nativi și semnalizarea prin SMP local. În fiecare rulare avem un singur rând pentru fiecare participant cu direcția opusă și video dintr-un singur sens. Camera simulată a celeilalte persoane nu a pornit. Legătura media, stocarea și stratul Mesh sunt de test.

Separat, [testul WebRTC local](../tool/webrtc/README.md) cu opțiunea --hd a decodat în ambele sensuri audio și video sintetic 1280 × 720. Pe Linux, cele trei perechi de valori măsurate în cadre pe secundă au fost 60,0/59,8, 59,6/59,8 și 59,6/59,6. Nu sunt rezultate de pe telefon. Verificarea integrală pe Android și GrapheneOS rămâne deschisă în [HW11](ULTRA_DEVICE_MATRIX.md).
