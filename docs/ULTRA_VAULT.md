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

Din ecranul blocat deschide PIN → Mesaje SimpleX. Citește condițiile furnizorilor înainte de conectare. Folosește o invitație SimpleX, distinctă de asocierea obișnuită Messenger. Profilul utilizează SimpleX nativ, cu director separat, parolă aleatoare protejată de cheia PIN-ului, identitate, contacte și istoric proprii. Poate crea sau accepta o invitație și schimba mesaje text. Afișează ultimele 100 de elemente și numărul de necitite raportat de motor. Verifică mesajele la patru secunde cât timp ecranul de mesagerie este deschis. Nu activează profilul principal.

Conexiunea directă la releele SimpleX este opțională și indisponibilă în Maximum Privacy sau în modul radio exclusiv. Acest profil are criptarea SimpleX. Nu utilizează sesiunile Signal ale profilului principal, iar invitațiile incognito pot prezenta aliasuri diferite. Profilul permite crearea de grupuri SimpleX, aderarea prin link și schimbul de mesaje text. Aceste grupuri sunt separate de grupurile Messenger. La blocare aplicația cere oprirea motorului dacă nu ai activat alertele de fundal. Biblioteca poate păstra controlerul în memoria procesului. Baza separată și butonul PIN pot fi observate.

## Camere de grup

Selectează conversație privată nouă și o durată. Sunt afișate grupurile eligibile cu membri asociați prin SimpleX. Fiecare mesaj burnText1 este trimis separat prin sesiunile Signal existente. Destinatarii se determină local. Se verifică revizia, apartenența și dreptul autorului de a scrie. Confirmările burnSaved1 sting individual destinatarii în așteptare. Reîncercarea țintește numai destinatarii rămași. Schimbarea reviziei blochează transmiterea și confirmările camerei vechi. Deschide o cameră nouă pentru noua componență. Protecția depinde de recepția actualizării componenței pe fiecare telefon.

## Fișiere

Setări → Confidențialitate → Importă în seif folosește selectorul de documente Android. Importul păstrează originalul și conținutul exact, inclusiv metadatele. Sunt acceptate fotografii, video și documente de până la 20 MiB per fișier. Fișierele trec prin memorie. Numele este normalizat. Conținutul și metadatele se salvează în înregistrări criptate separate sub ultraVault/. În seif poți exporta explicit o copie sau confirma ștergerea. Poți deschide fișierele compatibile direct în seif. Nu există deschidere automată sau scanare antivirus. O întrerupere între cele două scrieri poate lăsa un blob criptat orfan.

## Verificări locale

- flutter analyze --no-pub fără probleme. 89 teste Flutter trecute în selecția de mai jos. Acoperă inclusiv două instanțe Core simulate, drepturi de grup, căutare, livrare, expirare și fișiere sintetice comparate octet cu octet.
- test/private_native_test.dart rulat separat cu TEST_SIMPLEX_LIB și TEST_SMP_FILE, bibliotecă Linux și releu SMP local pe 127.0.0.1. Două identități au schimbat text în ambele direcții. La reintrarea prin PIN în același proces au rămas profilul, contactul, mesajul și serverul. Prima variantă a testului încerca să configureze din nou serverul existent. La redeschidere se verifică acum configurația păstrată cu adaptorul real.
- Cele patru surse Kotlin relevante compilate incremental cu clasele Android existente. 8 teste JUnit RestorePolicyTest trecute, inclusiv filtrarea înregistrărilor criptate pe date sintetice.
- Fără APK, instalare sau publicare. De verificat pe Android și GrapheneOS cu autentificare, SAF, capturi, apeluri și notificări, restaurare din arhivă, schimbare de IP, proces oprit și versiuni mixte.

```sh
flutter test --no-pub -j 3 -r expanded test/private_flow_test.dart test/private_vault_test.dart test/chat_visibility_test.dart test/outbox*test.dart test/privacy*test.dart test/chat_migration_test.dart test/group_{roles,authority,membership,frames}_test.dart test/components/lock_overlay_golden_test.dart test/views/chats_view_golden_test.dart test/delivery_recovery_test.dart test/inbox_recovery_test.dart
```

## Extensie locală pentru profilul alternativ și previzualizare

- Din Mesaje SimpleX creează un grup cu un nume, apoi comunică linkul doar persoanelor invitate. Pe al doilea profil folosește aderarea prin link. Linkurile acordă acces și trebuie protejate.
- Pentru apel deschide un contact individual compatibil pe ambele dispozitive. Permite microfonul în Android. Destinatarul poate accepta sau refuza din profilul deschis. După acceptare, camera se pornește separat. Apelul se încheie când ieși din profil. Poți păstra apelul activ în fereastra Imagine în imagine pe dispozitive compatibile.
- Activează alertele din Mesaje SimpleX înainte de a pune aplicația în fundal. Serviciul Android rămâne vizibil. Motorul verifică la aproximativ cinci secunde modificările din conversații și consultă istoricul recent pentru semnalizare. O alertă generică poate acoperi mai multe mesaje. Închiderea manuală sau deblocarea profilului principal oprește monitorizarea. Aceasta poate continua după reautentificarea cu PIN-ul alternativ, cât timp serviciul și procesul există.
- În seif selectează previzualizarea. Fotografiile au zoom, PDF are navigare pe pagini, video are redare, pauză și deplasare în timp. Decodarea depinde de Android. Pentru DOCX, XLSX și EPUB se extrage doar text, fără execuția formulelor sau scripturilor și fără garanția ordinii ori a formatării. TXT, MD, JSON, LOG și CSV necesită UTF-8 și cel mult 1.000.000 de octeți. DOC și XLS vechi nu sunt acceptate.
- Testul nativ local cu două identități a acoperit grupul în ambele direcții, primirea în profil blocat a unui mesaj individual și a unuia în grup, două apeluri către funcția de alertare și regăsirea mesajelor după reautentificare. Nu testează sistemul Android. Testele Flutter de apel substituie captura și transportul media. Testele JVM verifică citirea din memorie și extragerea textului, fără codec Android.
- De verificat pe două telefoane cu date de test. Testează acceptare, refuz, oprire microfon și cameră, pierdere de rețea și blocare. Compară canalele Android cu notificări permise și refuzate. Verifică Doze, recepția după o oră, închiderea profilului și eliberarea playerului inclusiv la blocarea ecranului în timpul încărcării.

## Apeluri de grup în profilul alternativ

Deschide PIN → Mesaje SimpleX → grup → Apel audio sau Apel video. Sunt acceptate grupurile cu 2–4 membri activi eligibili, inclusiv inițiatorul. Participanții trebuie să folosească versiuni compatibile. Invitarea se face pentru întregul grup. Verifică destinatarii înainte de apel. Mesajele tehnice de semnalizare, inclusiv posibile adrese IP, pot fi citite de întregul grup, chiar și de cei care nu acceptă. Nu folosi dacă expunerea adresei este inacceptabilă.

Un participant poate refuza sau ieși. Închiderea de către inițiator încheie apelul. Camera pornește oprită. Pentru fiecare pereche se formează un canal WebRTC direct, deci viteza de încărcare necesară crește cu numărul de participanți. Dacă o pereche nu se poate conecta, pot exista legături parțiale. Lista arată doar conexiunile locale. Nu există redirecționare a fluxurilor celorlalți. Schimbarea componenței eligibile observate local sau lipsa reverificării timp de 25 de secunde oprește sesiunea. Starea din motor poate întârzia față de schimbările de pe alte telefoane.

Serviciul de alerte folosește tipul Android specialUse, fără pornire la boot sau după force stop. Verifică pe Android și GrapheneOS accesul la notificări, indicatorul de serviciu, consumul în repaus, revocarea permisiunii și oprirea la deblocarea profilului principal. Pentru distribuție prin magazine trebuie verificată eligibilitatea tipului de serviciu.

## Primirea apelurilor când profilul este blocat

1. Permite notificările și microfonul în Android. Conectează profilul alternativ și activează alertele. Canalul de apeluri poate afișa pe ecranul blocat numele aplicației și un apel primit. Sunetul și vizibilitatea depind de Android, de canal și de Nu deranja.
2. Apasă notificarea, deblochează telefonul dacă este necesar și alege PIN în Messenger. După autentificarea în același profil poți accepta sau refuza invitația încă valabilă. Mesageria principală rămâne blocată. Invitația are până la 60 de secunde de la emitere. Amânarea în Doze, lipsa rețelei sau ceasurile desincronizate pot face ca apelul să expire. Un singur apel este semnalat la un moment dat. Nu există relansare automată după terminarea procesului.
3. Imagine în imagine este opțională. Închiderea manuală a ferestrei poate încheia apelul. Blocarea ecranului în timpul unui apel conectat trece la modul de apel protejat descris mai jos.
4. După schimbarea rețelei, controlerul SimpleX alternativ primește starea actualizată. Dacă WebRTC semnalează pierderea unei conexiuni active, inițiatorul acelei conexiuni renegociază canalul prin SimpleX. Maximum trei încercări într-o fereastră de 43 de secunde. Sunt necesare versiuni compatibile. Lipsa unei rute directe sau indisponibilitatea SimpleX împiedică recuperarea. Verificarea grupului poate închide mai devreme o sesiune neverificabilă.

Test fizic rămas pe Android și GrapheneOS cu două și trei telefoane. Verifică patru combinații audio/video și individual/grup cu ecranul blocat, anularea în timpul introducerii PIN-ului, refuzul, modul Doze, retragerea permisiunilor și un apel principal simultan. În PiP verifică mute, revenirea și închiderea. Alternează Wi-Fi și datele mobile și verifică audio și video în ambele sensuri, inclusiv după întrerupere.

## Apel activ cu ecranul blocat

- După conectarea unui apel individual sau de grup poți schimba aplicația sau bloca ecranul. Vocea și semnalizarea folosesc sesiunea curentă și serviciul Android de apel. Nu este necesară activarea alertelor pentru a păstra un apel deja conectat. Dezactivarea microfonului se păstrează.
- În apel video, pornește camera și apasă „Menține camera activă în fundal” înainte de blocare, numai dacă dorești să continui transmiterea. Setarea este valabilă exclusiv în apelul respectiv. Serviciul Android afișează starea camerei. Fără acord sau dacă Android refuză, aplicația oprește camera locală la trecerea în fundal și păstrează apelul audio. Camera nu repornește singură.
- La revenire ecranul protejat permite oprirea microfonului sau a camerei și închiderea apelului. Pentru a vedea din nou participanții și imaginile, introdu PIN-ul alternativ. La terminarea apelului protejat este necesară autentificare separată pentru acces la conversații.
- Suportul este experimental. Oprirea procesului, revocarea accesului la microfon, pierderea prelungită a rețelei, modificarea membrilor grupului sau restricțiile Android pot încheia apelul. Nu există relansare automată a capturii după oprirea procesului.

### Verificare pe dispozitive

Cu două și trei telefoane, repetă separat pentru audio și video, cu și fără cameră autorizată în fundal. Blochează telefonul pe rând la fiecare participant pentru cel puțin două minute, inclusiv din PiP. Confirmă de la distanță vocea în ambele sensuri, mișcarea imaginii numai când a fost autorizată și încetarea imaginii când camera este oprită. Verifică notificarea, deblocarea cu PIN incorect și apoi corect, apelul următor fără acord moștenit, reapelarea după închidere și oprirea capturii din notificare. Repetă cu Doze și schimbarea rețelei pe Android standard și GrapheneOS.
