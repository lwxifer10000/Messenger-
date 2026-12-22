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

O cerere de moderator poate rămâne în așteptare dacă administratorul este offline. O decizie concurentă invalidează o cerere pe o revizie veche. Administratorul reia livrarea în ordine per contact, la reconectare și periodic. Limita este de 256 de decizii neconfirmate per grup. Participanții vechi sau permanent offline pot împiedica alte modificări la atingerea limitei. Un participant deconectat aplică ultima politică primită. Schimbările nu sunt simultane și nu pot controla un client modificat. Un grup restaurat dintr-o copie veche poate necesita resincronizare suplimentară.

Transferul proprietății, schimbarea listei de membri, interdicțiile, ștergerea distribuită definitivă și recuperarea unui decalaj de revizii după restaurare rămân deschise. Verificarea pe telefoane Android și GrapheneOS, inclusiv repornirea procesului și suspendarea în fundal, rămâne necesară.

## Reproducere

```sh
flutter analyze --no-pub
TZ=Europe/Warsaw flutter test --no-pub -j 2 test/{group_roles_ui,i18n,group_internet,group_roles,group_calls,core_msgs,messenger_features,message_actions,proximity,message_receipt}_test.dart
```

Testele folosesc date sintetice. Scenariul extins din group_internet_test.dart dezactivează legăturile locale, sincronizează rolul și restricția, verifică eligibilitatea în ambele direcții, ridică restricția și continuă apelul. Pentru testele native pe gazdă se aplică [instrucțiunile laboratorului](ULTRA_GROUP_INTERNET.md).

## Rezultate locale

Analiza Flutter a încheiat fără observații. Cele 119 teste din comanda de mai sus au trecut. Rularea suplimentară de laborator a trecut toate cele trei teste din group_internet_test.dart, inclusiv cele două scenarii media cu patru instanțe, SMP local și WebRTC pe gazdă. Aceste trei teste se suprapun cu suita de 119. Testele de stocare folosesc un suport în memorie și verifică rândurile salvate. Nu s-a produs un APK pentru această etapă.
