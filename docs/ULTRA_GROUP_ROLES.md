# Roluri și moderare în grupuri

Implementare experimentală pe baza 0.66.110. Toți participanții trebuie să folosească o versiune care înțelege groupMod1. Versiunea publicată 0.66.110 ignoră aceste evenimente.

## Utilizare

Atinge numele grupului. Administratorul poate alege cine scrie și poate deschide meniul unui membru pentru a-i atribui rolul de Moderator, Utilizator sau Vizitator. Administratorul poate propune un succesor din meniul membrului. Un grup vechi fără proprietar identificat nu permite atribuirea privilegiilor.

| Acțiune | Administrator | Moderator | Utilizator | Vizitator |
|---|---|---|---|---|
| Citire | Da | Da | Da | Da |
| Scriere, reacții și atașamente | Da | Conform politicii | Conform politicii | Nu |
| Apeluri | Da | Da | Da | Nu |
| Schimbare rol sau politică | Da | Nu | Nu | Nu |
| Restricție temporară | Alți membri | Utilizatori obișnuiți | Nu | Nu |
| Ridicare anticipată | Da | Nu | Nu | Nu |
| Editare sau ascundere text | Da | Exceptând administratorul, dacă poate scrie | Nu | Nu |

Apelurile rămân indisponibile în grupurile existente de anunțuri. Restricția temporară păstrează rolul de bază. La expirare se aplică rolul curent și politica de scriere. O lună reprezintă 30 de zile. Dispozitivele compară ora locală cu termenul stabilit de administrator, deci ceasurile decalate pot produce diferențe.

Ține apăsat un mesaj text pentru editare sau ascundere. Mesajul original rămâne separat în istoric pentru confirmări și retransmisii. Editarea afișează numele și rolul persoanei care a intervenit. Ascunderea este o decizie de afișare pe clienții compatibili. Nu șterge copiile, citatele, notificările anterioare sau exporturile. Atașamentele și reacțiile nu au această opțiune.

## Încredere și limite

Telefonul administratorului primește propunerile moderatorilor pe canalul autentificat al contactului, identifică solicitantul după expeditor, verifică rolurile, grupul și mesajul original disponibil local și ordonează deciziile. Destinatarii acceptă decizii numai de la administratorul curent, reverifică drepturile în succesiunea locală și confirmă după salvare. Atribuirea către moderator este atestată de administrator. Nu există semnătură independentă a moderatorului verificabilă de terți. Jurnalul din stocarea locală criptată păstrează cel mult 100 de evenimente fără text și dispare la pierderea privilegiilor. Nu este un registru imuabil.

O cerere de moderator poate rămâne în așteptare dacă administratorul este offline. O decizie concurentă invalidează o cerere pe o revizie veche. Administratorul reia livrarea în ordine per contact, la reconectare și periodic. La 256 de intrări neconfirmate se suspendă modificările noi, cu excepția eliminărilor și interdicțiilor. Participanții vechi sau permanent offline pot împiedica alte modificări la atingerea limitei. Un participant deconectat aplică ultima politică primită. Schimbările nu sunt simultane și nu pot controla un client modificat. Un grup restaurat dintr-o copie veche poate necesita resincronizare suplimentară.

Ștergerea distribuită definitivă rămâne deschisă. Verificarea pe telefoane Android și GrapheneOS, inclusiv repornirea procesului și suspendarea în fundal, rămâne necesară.

## Gestionarea membrilor

- **Adaugă membru** oferă contacte acceptate cu o carte de contact. Administratorul verifică identitatea și trebuie să cunoască persoana. În **Cine poate scrie** poate permite și moderatorilor să propună adăugări. Opțiunea este inițial oprită. Grupul are maximum 20 de membri, inclusiv administratorul.
- **Elimină membrul** cere confirmare. Administratorul poate elimina orice alt membru. Moderatorul poate elimina utilizatori și vizitatori, cu validarea administratorului. Membrii care primesc decizia nu mai acceptă mesaje și apeluri de la persoana eliminată în grup. Aceasta își păstrează istoricul, cu trimiterea dezactivată.
- **Interzice accesul** este rezervat administratorului. Interdicția privește identitatea Messenger respectivă, fără a bloca mesajele directe. În **Membri cu interdicție**, ridicarea interdicției nu readaugă persoana. Este necesară o invitație separată, după confirmarea eliminării.
- Numărul de persoane care încă nu au confirmat o decizie este vizibil administratorului. Până la sincronizare, un dispozitiv poate trimite folosind lista veche. Mesajele deja expediate nu pot fi recuperate. O versiune anterioară poate ignora complet restricțiile. Nu folosi grupuri mixte pentru conversații sensibile.

### Protocol și testare

Invitația de readmitere conține lista curentă, cărțile de contact, politica, rolurile și termenele, fără istoric, ciorne, jurnal sau interdicții. Fiecare telefon verifică identitățile și revizia. Numărul reviziei la intrare delimitează mesajele și atașamentele eligibile pentru retrimitere. O editare a unui mesaj anterior intrării este înlocuită pentru noul participant cu o avansare a reviziei fără text. Anulările sosite înaintea invitațiilor sunt reținute pentru ultimele 128 de grupuri per contact.

În laborator, readmiterea după apelul video cu patru instanțe a depășit timpul de așteptare. Transportul SimpleX limitează textul la 12.000 de caractere, iar cărțile de contact codificate pot depăși limita. Listele mari sunt acum fragmentate înainte de criptarea Signal pe fiecare pereche. Fiecare fragment trece prin verificarea identității înainte de reasamblare. Verificarea SHA-256 acoperă lista completă. Sunt acceptate cel mult 32 de fragmente și 16 asamblări simultane, cu expirare la următoarea recepție după două minute. Fragmentele incomplete nu confirmă înscrierea. La repornire, expeditorul reia decizia neconfirmată.

## Reproducere

```sh
flutter analyze --no-pub
TZ=Europe/Warsaw flutter test --no-pub -j 2 test/{group_frames,membership_ui,group_membership,group_roles_ui,i18n,group_internet,group_roles,group_calls,core_msgs,messenger_features,message_actions,proximity,message_receipt}_test.dart
```

Testele folosesc date sintetice. Scenariul extins din group_internet_test.dart dezactivează legăturile locale, sincronizează rolul și restricția, verifică eligibilitatea în ambele direcții, ridică restricția și continuă apelul. După încheiere, elimină și readmite al patrulea participant prin SimpleX. Pentru testele native pe gazdă se aplică [instrucțiunile laboratorului](ULTRA_GROUP_INTERNET.md).

## Rezultate locale

Analiza Flutter a încheiat fără observații. Cele 124 de teste din comanda de mai sus au trecut. Rularea suplimentară de laborator a trecut toate cele trei teste din group_internet_test.dart, inclusiv cele două scenarii media cu patru instanțe, SMP local și WebRTC pe gazdă. Aceste trei teste se suprapun cu suita de 124. Testele de stocare folosesc un suport în memorie și verifică rândurile salvate. Nu s-a produs un APK pentru această etapă. Nu au fost testate grupuri de 20 de telefoane, actualizări între versiuni sau sisteme radio reale.

## Transferul administrării

În profilul grupului, administratorul deschide meniul unui utilizator sau moderator fără restricții, alege **Transferă administrarea** și confirmă. La destinatar, oferta apare în profilul grupului la **Invitație de administrare**. Toți trebuie să aibă o versiune compatibilă și contacte acceptate pentru legăturile necesare. Așteaptă confirmarea deciziilor anterioare înainte de a începe.

1. Administratorul verifică disponibilitatea protocolului la fiecare membru pe canalul autentificat. Grupul, revizia, lista ordonată a identităților, candidatul și identificatorul aleatoriu de 128 de biți delimitează operația. Confirmarea pregătirii nu constituie acceptare.
2. Candidatul acceptă sau refuză explicit. Administratorul poate anula înainte să proceseze acceptarea. Dacă oferta a plecat, anularea așteaptă confirmarea candidatului. Comenzile de moderare sunt suspendate pe durata tranziției.
3. Administratorul salvează renunțarea și lista confirmărilor lipsă. Devine membru obișnuit. Ceilalți membri salvează schimbarea înainte să confirme. Succesorul primește decizia finală și interdicțiile doar după aceste confirmări. Nu există revenire automată la administratorul anterior.
4. Fazele persistă la repornire normală. La reconectare și periodic se reiau pașii neconfirmați. Pierderea definitivă a unui dispozitiv după acceptare poate lăsa grupul fără administrator activ. Protocolul presupune clienți conformi și identități necompromise, fără garanție de consens împotriva dispozitivelor clonate sau a unui administrator care distribuie decizii contradictorii.

## Recuperarea permisiunilor

La import, înaintea pornirii transporturilor, aplicația elimină comenzile vechi, transferurile neîncheiate și jurnalul privilegiat. Blochează participarea la conversațiile cu administrator cunoscut până la verificare. În profilul grupului, **Se verifică permisiunile** permite reluarea manuală. O provocare nouă expiră în două minute. Răspunsurile rămân în memorie și nu supraviețuiesc repornirii.

- Pentru un membru cu administrator neschimbat, acesta confirmă politica actuală. Pentru restaurarea administratorului sau schimbarea lui sunt necesare răspunsuri identice de la toți ceilalți membri, minimum doi. Nu se acordă local o promovare absentă din copie pe baza declarațiilor altora.
- Se verifică identitățile din listă, revizia, rolurile, dreptul de invitare, politica de scriere, restricțiile și reviziile de intrare. Interdicțiile sunt comunicate la recuperare numai administratorului recunoscut. După salvare, acesta poate retrimite comenzile restante prin circuitul obișnuit de confirmări.
- Liste diferite, răspunsuri contradictorii, lipsa martorilor sau restaurarea simultană a tuturor dispozitivelor pot menține blocarea. Asocierea SimpleX și sesiunile de transport se refac separat conform regulilor existente. Verificarea nu recuperează istoricul lipsă, modificările textelor sau mesajele din perioada blocată. Nu este o recuperare dintr-un dispozitiv compromis.

### Verificarea transferului și recuperării

```sh
flutter analyze --no-pub
TZ=Europe/Warsaw flutter test --no-pub -j 2 test/{group_authority,privacy_restore,restore_continuity,core_profile,group_frames,membership_ui,group_membership,group_roles_ui,i18n,group_internet,group_roles,group_calls,core_msgs,messenger_features,message_actions,proximity,message_receipt,services/backup,components/backup_card}_test.dart
```

174 teste trecute, analiză fără observații. Un test inițial a depășit 15 secunde deoarece prima comandă restantă ajungea în perioada de verificare. Semnalul de revenire declanșează acum retransmisia. Testele acoperă repornirea în timpul transferului, un participant offline, anularea, refuzul, acceptarea veche, restricțiile după import și trimiterea ulterioară. Se folosesc stocare în memorie, marcajul de restaurare și Signal de test.

În rularea suplimentară cu SMP nativ local și WebRTC pe gazdă au trecut cele trei teste din group_internet_test.dart. Scenariul video a transferat grupul către membrul readmis, apoi a simulat o stare veche pe fostul administrator și a obținut confirmările prin SMP. Aceste teste se suprapun cu suita de 174. Nu s-au verificat importul fizic, Signal pe Android sau actualizarea prin APK.
