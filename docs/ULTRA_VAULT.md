# Secure Vault și camere private

Stadiu experimental pe ramura ultra/vault-rooms. Fără schimbări ale versiunii, ale schemei bazei de date sau ale identității.

## Acces și limite

În Setări → Confidențialitate → Secure Vault, utilizatorul confirmă accesul cu mecanismul Android existent. Ecranul solicită protecția ferestrei înaintea autentificării. Se închide la pierderea activității sau după două minute fără atingere. Câmpurile cer tastaturii dezactivarea sugestiilor și învățării. O tastatură compromisă poate ignora cererea.

Notițele folosesc baza criptată a telefonului. Autentificarea principală controlează interfața. Procesul Messenger are deja acces la cheia bazei. Nu există încă o cheie hardware separată pentru seif sau miniaturi private. Nu dezinstala aplicația și nu înlocui baza curentă prin restaurare dacă vrei să păstrezi aceste date locale.

Cu blocarea aplicației activată, configurează PIN-ul alternativ din seif. Confirmă de două ori 8–16 cifre. Din ecranul blocat, butonul PIN oferă acces la un caiet local separat. Aplicația principală rămâne blocată. Caietul folosește o cheie derivată prin Argon2id cu sare aleatoare de 16 octeți, 19 MiB, două iterații și paralelism 1, plus AES-GCM. Încercările eșuate au temporizare progresivă persistentă. Nu există recuperare sau schimbare de PIN. Butonul este vizibil când există un PIN. Apelurile pot întrerupe ecranul. Nu există garanții de negare plauzibilă.

## Mesagerie

Alege conversație privată nouă, durata și un contact asociat prin SimpleX. Fără expirare creează un fir privat permanent. Duratele de 15 minute, 1, 8 sau 24 de ore se calculează de la crearea locală. Camera apare la celălalt capăt la primul mesaj acceptat. Sunt necesare versiuni compatibile la ambele capete. Nu există negociere automată a compatibilității.

În camerele private noi se transmite doar text, individual sau către grupuri. Reîncercarea este manuală. Firele obișnuite ascunse păstrează mecanismele de mesagerie existente.

Pachetele vaultText1 și vaultSaved1 folosesc sesiunea Signal existentă peste SimpleX. Identitatea, asocierea și consimțământul pentru contact sunt verificate prin fluxul Messenger. Nu există acceptare separată per cameră. Confirmarea indică salvarea raportată de clientul destinatar. Nu dovedește citirea. Reîncercarea manuală păstrează identificatorul logic și produce un nou pachet criptat. Confirmările sunt corelate după contact, cameră, termen și mesaj. Un client modificat poate minți despre salvare.

Camerele temporare folosesc suplimentar câte o cheie locală aleatoare, în aceeași înregistrare criptată cu mesajele sigilate. Termenul absolut depinde de ceasurile dispozitivelor. Expirarea elimină înregistrarea și cheia prin timer, la acces sau la inițializare după oprirea procesului. Nu există ștergere fizică garantată, revocarea copiilor externe sau expirare garantată pe un client modificat.

## Conversațiile existente

În Secure Vault → Gestionează conversațiile existente, ascunde sau reafișează un fir. Deschide conversația ascunsă direct din seif. Marcajul local vaultHidden păstrează istoricul, transporturile și identitatea în baza existentă. Filtrarea acoperă lista, arhiva, căutarea în listă, trimiterea mai departe, partajarea, radarul și lista mesajelor în așteptare. Accesul pe ruta obișnuită este blocat. Mesajele noi continuă să fie procesate. Alertele de mesaj sunt suprimate în Dart și în calea Android Opener.

Contactele, apelurile, contoarele agregate, notificările anterioare, exporturile și datele primite de ceilalți participanți pot dezvălui existența comunicării. Ascunderea controlează interfața. Nu recriptează istoricul cu o cheie separată. Versiunile vechi pot ignora marcajul.

La backup, NativeStore parcurge conversațiile, mesajele și restul înregistrărilor în aceeași tranzacție. VaultArchiveFilter exclude conversațiile marcate, mesajele și referințele asociate la blobs, ptr și outbox. Filtrarea nu șterge copiile mai vechi. Verificarea fișierelor orfane, transferurilor incomplete și a restaurării efective pe Android rămâne necesară.

## Profilul alternativ

Din ecranul blocat deschide PIN → Mesaje SimpleX. Citește condițiile furnizorilor înainte de conectare. Folosește o invitație SimpleX, distinctă de asocierea obișnuită Messenger. Profilul utilizează SimpleX nativ, cu director separat, parolă aleatoare protejată de cheia PIN-ului, identitate, contacte și istoric proprii. Poate crea sau accepta o invitație și schimba mesaje text. Afișează ultimele 100 de elemente și numărul de necitite raportat de motor. Verifică mesajele la cinci secunde cât timp ecranul de mesagerie este deschis. Nu activează profilul principal.

Conexiunea directă la releele SimpleX este opțională și indisponibilă în Maximum Privacy sau în modul radio exclusiv. Acest profil are criptarea SimpleX. Nu utilizează sesiunile Signal ale profilului principal, iar invitațiile incognito pot prezenta aliasuri diferite. Nu oferă încă apeluri, grupuri, notificări Android separate în fundal sau toate funcțiile Messenger. La blocare aplicația cere oprirea motorului. Biblioteca poate păstra controlerul în memoria procesului. Baza separată și butonul PIN pot fi observate.

## Camere de grup

Selectează conversație privată nouă și o durată. Sunt afișate grupurile eligibile cu membri asociați prin SimpleX. Fiecare mesaj burnText1 este trimis separat prin sesiunile Signal existente. Destinatarii se determină local. Se verifică revizia, apartenența și dreptul autorului de a scrie. Confirmările burnSaved1 sting individual destinatarii în așteptare. Reîncercarea țintește numai destinatarii rămași. Schimbarea reviziei blochează transmiterea și confirmările camerei vechi. Deschide o cameră nouă pentru noua componență. Protecția depinde de recepția actualizării componenței pe fiecare telefon.

## Fișiere

Setări → Confidențialitate → Importă în seif folosește selectorul de documente Android. Importul păstrează originalul și conținutul exact, inclusiv metadatele. Sunt acceptate fotografii, video și documente de până la 20 MiB per fișier. Fișierele trec prin memorie. Numele este normalizat. Conținutul și metadatele se salvează în înregistrări criptate separate sub ultraVault/. În seif poți exporta explicit o copie sau confirma ștergerea. Nu există deschidere automată, scanare antivirus sau player dedicat în seif. O întrerupere între cele două scrieri poate lăsa un blob criptat orfan.

## Verificări locale

- flutter analyze --no-pub fără probleme. 89 teste Flutter trecute în selecția de mai jos. Acoperă inclusiv două instanțe Core simulate, drepturi de grup, căutare, livrare, expirare și fișiere sintetice comparate octet cu octet.
- test/private_native_test.dart rulat separat cu TEST_SIMPLEX_LIB și TEST_SMP_FILE, bibliotecă Linux și releu SMP local pe 127.0.0.1. Două identități au schimbat text în ambele direcții. La reintrarea prin PIN în același proces au rămas profilul, contactul, mesajul și serverul. Prima variantă a testului încerca să configureze din nou serverul existent. La redeschidere se verifică acum configurația păstrată cu adaptorul real.
- Cele patru surse Kotlin relevante compilate incremental cu clasele Android existente. 8 teste JUnit RestorePolicyTest trecute, inclusiv filtrarea înregistrărilor criptate pe date sintetice.
- Fără APK, instalare sau publicare. De verificat pe Android și GrapheneOS cu autentificare, SAF, capturi, apeluri și notificări, restaurare din arhivă, schimbare de IP, proces oprit și versiuni mixte.

```sh
flutter test --no-pub -j 3 -r expanded test/private_flow_test.dart test/private_vault_test.dart test/chat_visibility_test.dart test/outbox*test.dart test/privacy*test.dart test/chat_migration_test.dart test/group_{roles,authority,membership,frames}_test.dart test/components/lock_overlay_golden_test.dart test/views/chats_view_golden_test.dart test/delivery_recovery_test.dart test/inbox_recovery_test.dart
```
