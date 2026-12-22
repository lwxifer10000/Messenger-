# Secure Vault și camere private

Stadiu experimental pe ramura ultra/vault-rooms. Fără schimbări ale versiunii, ale schemei bazei de date sau ale identității.

## Acces și limite

În Setări → Confidențialitate → Secure Vault, utilizatorul confirmă accesul cu mecanismul Android existent. Ecranul solicită protecția ferestrei înaintea autentificării. Se închide la pierderea activității sau după două minute fără atingere. Câmpurile cer tastaturii dezactivarea sugestiilor și învățării. O tastatură compromisă poate ignora cererea.

Notițele folosesc baza criptată a telefonului. Autentificarea principală controlează interfața. Procesul Messenger are deja acces la cheia bazei. Nu există încă o cheie hardware separată pentru seif, import de fișiere sau miniaturi private. Nu dezinstala aplicația și nu înlocui baza curentă prin restaurare dacă vrei să păstrezi aceste date locale.

Cu blocarea aplicației activată, configurează PIN-ul alternativ din seif. Confirmă de două ori 8–16 cifre. Din ecranul blocat, butonul PIN oferă acces la un caiet local separat. Aplicația principală rămâne blocată. Caietul folosește o cheie derivată prin Argon2id cu sare aleatoare de 16 octeți, 19 MiB, două iterații și paralelism 1, plus AES-GCM. Încercările eșuate au temporizare progresivă persistentă. Nu există recuperare, schimbare de PIN sau a doua identitate de mesagerie. Butonul este vizibil când există un PIN. Apelurile pot întrerupe ecranul. Nu există garanții de negare plauzibilă.

## Mesagerie

Alege conversație privată nouă, durata și un contact asociat prin SimpleX. Fără expirare creează un fir privat permanent. Duratele de 15 minute, 1, 8 sau 24 de ore se calculează de la crearea locală. Camera apare la celălalt capăt la primul mesaj acceptat. Sunt necesare versiuni compatibile la ambele capete. Nu există negociere automată a compatibilității.

Doar text individual. Istoricul vechi rămâne vizibil în aplicația normală. Nu există încă ascunderea retroactivă, grupuri private, atașamente, ștergere manuală de camere sau transfer prin Bluetooth. Limitele sunt 64 de camere, 250 de mesaje într-o cameră, 2.000 de unități UTF-16 pe mesaj și 250 de notițe a câte 4.096 de unități. Conținutul serializat este limitat la 512 KiB per listă. Mesajele private nu intră în istoric, notificări sau căutarea normală.

Pachetele vaultText1 și vaultSaved1 folosesc sesiunea Signal existentă peste SimpleX. Identitatea, asocierea și consimțământul pentru contact sunt verificate prin fluxul Messenger. Nu există acceptare separată per cameră. Confirmarea indică salvarea raportată de clientul destinatar. Nu dovedește citirea. Reîncercarea manuală păstrează identificatorul logic și produce un nou pachet criptat. Confirmările sunt corelate după contact, cameră, termen și mesaj. Un client modificat poate minți despre salvare.

Camerele temporare folosesc suplimentar câte o cheie locală aleatoare, în aceeași înregistrare criptată cu mesajele sigilate. Termenul absolut depinde de ceasurile dispozitivelor. Expirarea elimină înregistrarea și cheia prin timer, la acces sau la inițializare după oprirea procesului. Nu există ștergere fizică garantată, revocarea copiilor externe sau expirare garantată pe un client modificat.

## Verificări reproductibile

Rulează flutter test --no-pub test/private_vault_test.dart test/private_flow_test.dart. Testele acoperă sesiunile revocate, persistența, PIN-ul, deduplicarea, lipsa de spațiu simulată, pierderea releului, expirarea și două instanțe Core folosind adaptoare de test pentru Signal și SimpleX. Testul de interfață acoperă butonul PIN și pierderea activității.

Înainte de distribuire, rulează RestorePolicyTest și verifică arhiva exportată și restaurată pe date sintetice. Testează pe două telefoane Android și GrapheneOS cu autentificare reală, capturi și ecran recent, notificări, apel în timpul blocării, restricții de fundal, schimbare de IP, mod offline și repornire peste termen. Verifică și comportamentul unei versiuni vechi la primirea unui tip necunoscut.

Rezultat local înaintea compilării APK — flutter analyze --no-pub fără probleme, 42 teste trecute în selecția de mai jos. Testele native și testele pe telefon nu au fost executate.

```sh
flutter test --no-pub -j 3 -r expanded test/private*test.dart test/components/lock_overlay_golden_test.dart test/privacy*test.dart test/delivery_recovery_test.dart test/inbox_recovery_test.dart
```
