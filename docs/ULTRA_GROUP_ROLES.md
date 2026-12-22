# Roluri și moderare în grupuri

Implementare experimentală pe baza 0.66.110. Toți participanții trebuie să folosească o versiune care înțelege groupMod1. Versiunea publicată 0.66.110 ignoră aceste evenimente.

## Utilizare

Atinge numele grupului. Administratorul poate alege cine scrie și poate deschide meniul unui membru pentru a-i atribui rolul de Moderator, Utilizator sau Vizitator. Grupurile păstrează administratorul inițial. Un grup vechi fără proprietar identificat nu permite atribuirea privilegiilor.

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

Telefonul administratorului primește propunerile moderatorilor pe canalul autentificat al contactului, identifică solicitantul după expeditor, verifică rolurile, grupul și mesajul original disponibil local și ordonează deciziile. Destinatarii acceptă decizii numai de la proprietarul inițial, reverifică drepturile în succesiunea locală și confirmă după salvare. Atribuirea către moderator este atestată de administrator. Nu există semnătură independentă a moderatorului verificabilă de terți. Jurnalul din stocarea locală criptată păstrează cel mult 100 de evenimente fără text și dispare la pierderea privilegiilor. Nu este un registru imuabil.

O cerere de moderator poate rămâne în așteptare dacă administratorul este offline. O decizie concurentă invalidează o cerere pe o revizie veche. Administratorul reia livrarea în ordine per contact, la reconectare și periodic. La 256 de intrări neconfirmate se suspendă modificările noi, cu excepția eliminărilor și interdicțiilor. Participanții vechi sau permanent offline pot împiedica alte modificări la atingerea limitei. Un participant deconectat aplică ultima politică primită. Schimbările nu sunt simultane și nu pot controla un client modificat. Un grup restaurat dintr-o copie veche poate necesita resincronizare suplimentară.

Transferul proprietății, ștergerea distribuită definitivă și recuperarea unui decalaj de revizii după restaurare rămân deschise. Verificarea pe telefoane Android și GrapheneOS, inclusiv repornirea procesului și suspendarea în fundal, rămâne necesară.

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
