# Messenger 0.66.81 · Verificări și limite

Versiune de test pentru Android 12+ ARM64, cod 6681. Verificări interne, fără audit criptografic independent și fără instalare pe telefoane fizice.

## Confirmări și invitații

- [Testele SimpleX](test/simplex_test.dart) simulează pierderea confirmării după ce telefonul destinatarului a salvat un mesaj, urmată de apariția unei legături locale. Expeditorul obține confirmarea fără a mai trimite textul. În cazul de control, releul acceptă textul, dar destinatarul nu îl primește. O simplă confirmare de transport lasă mesajul în așteptare.
- Verificarea locală folosește un pachet criptat către contactul cunoscut. [La recepție](lib/core/messenger_contacts.dart) se verifică identitatea și regulile de conectare. Răspunsul privește doar o solicitare pentru un mesaj încă în coadă. [Verificarea mesajului salvat](lib/core/messenger_internet.dart) este comună cu SimpleX. Un mesaj șters între timp poate rămâne fără confirmare. Funcția se aplică textului, inclusiv reacțiilor. Fișierele XFTP au procedura lor.
- [Asocierea prin link](lib/core/messenger_invites.dart) limitează retransmiterile, păstrează în stocarea criptată confirmarea în așteptare și ignoră cererile pentru invitații locale revocate. Revocarea nu șterge datele de pe alte telefoane sau din infrastructura SimpleX. Asocierile sunt neverificate până la verificarea separată a identității.
- Integrarea a folosit biblioteca nativă SimpleX pe Linux și un releu SMP local. Am simulat schimbarea rețelei și identitatea Signal cu implementările de test. Am verificat un mesaj pus în coadă în lipsa expeditorului invitației, întoarcerea acestuia, livrarea în ambele sensuri și reacțiile. Aceste verificări nu reproduc condițiile tuturor operatorilor mobili sau suspendarea aplicației de către Android.

## Interfață

- [Testele meniurilor](test/message_actions_test.dart) acoperă selecția, marcarea, arhivarea și afișarea reacțiilor în așteptare. [Migrarea](test/chat_migration_test.dart) verifică eliminarea etichetei de dosar după două porniri, inclusiv păstrarea câmpurilor de arhivare, fixare, membri și mesaje necitite.
- [Paleta](test/tokens_test.dart) are 20 de coduri unice. Distanța minimă dintre cele 190 de perechi de mostre este peste 0,10 în OKLab. Textul butoanelor atinge un contrast de cel puțin 4,5 la 1 pentru fiecare accent presetat. Percepția nuanțelor depinde de ecran și de vederea utilizatorului.
- [Pictogramele](scripts/icons.sh) provin din sursele SVG incluse în proiect. Am comparat toate cele 21 de fișiere PNG actualizate în pachet cu resursele Android generate.

## Pachet

Analiza Dart nu a găsit probleme. Au trecut 1.010 teste Flutter și, în rularea separată, testul de migrare și cel de integrare cu SimpleX nativ. Codul Flutter a fost compilat AOT pentru ARM64. Pachetul combină acest cod cu manifestul actualizat, noile pictograme și componentele native neschimbate din 0.66.80. Am verificat semnătura, arhitectura și alinierea bibliotecilor, permisiunile și absența integrării cu telefonia și agenda.

- APK de 72.839.180 de octeți
- SHA-256 al APK-ului `852229a2cf69e107c8de60e99a5c0fe4bd56156fa3f3c23ed6ed82dc3e1652f5`
- SHA-256 al certificatului `9fec8def5509917e6a1abb0a018e56691df9f3e034ae832ffd2204306fb532d6`
