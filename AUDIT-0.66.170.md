# Messenger 0.66.170 · audit de fiabilitate

Android ARM64, cod 6770, commit `bb07db1bf1702a819f081700c5443c3c8aa15c25`. Analiza acoperă livrarea în fundal, SimpleX, Nostr, apeluri, Live Location, backup, restaurare și consum. Nu este o certificare de securitate sau o măsurătoare fizică de autonomie.

## Trei constatări reproduse de două ori

### 1. Nostr și SimpleX · prioritate ridicată

După o respingere SimpleX, rezerva Nostr preia mesajul. Înainte de confirmare, un vecin LAN apare în listă, fără o legătură locală funcțională. Am semnalat reluarea cozii. În 900 ms testul a înregistrat două încercări SimpleX în total, una acceptată, și o trimitere Nostr. Termenul primei reîncercări Nostr este de cel puțin 60 s. Aceasta dovedește o transmitere suplimentară între rute, fără a demonstra dublarea în istoricul destinatarului.

La `lib/core/messenger_messages.dart:922`, prezența vecinului ocolește verificarea termenului. În `lib/core/messenger_handover.dart:177–224` aplicația poate alege totuși SimpleX. Recomand separarea încercării locale de retrimiterea prin internet și verificarea termenului înainte de o nouă încărcare automată. Păstrați reîncercarea manuală și verificarea confirmărilor.

### 2. Live Location · prioritate ridicată

Prima transmisie eșuează după 12 s. Ulterior, ruta poate livra imediat, iar fiecare citire GPS furnizează o poziție cu vechime de 4 s. În 60 s simulate apare o singură încercare de transmitere, cea inițială, și 16 cereri de poziție proaspătă. În `lib/ui/components/chat_live_session.dart:176,235–239,278` estimarea anterioară de 12 s se adună cu 4 s. Rezultatul depășește 15 s și blochează o nouă încercare care ar putea actualiza estimarea. `LiveLocationService.java:86–97` poate returna poziția memorată imediat după cererea de actualizare. Recomand expirarea estimării după o pauză sau o nouă rută și limitarea cererilor GPS repetate. Mențineți limita de prospețime a poziției.

### 3. Restaurare · prioritate medie

Am introdus în copia simulată un mesaj în așteptare cu încărcare SimpleX acceptată pe conexiunea 42. După restaurare, mesajul este corect marcat pentru retrimitere manuală. Rândul păstrează însă `smpAt`, `smpItems=0` pentru destinatar și `smpVia=42`. În `lib/data/app_database.dart:347–363` resetarea păstrează aceste câmpuri de pe vechiul telefon, în timp ce `data/RestorePolicy.kt:63–64` exclude asocierile. Dacă SimpleX este reactivat rapid, `lib/core/messenger_mobile.dart:2695–2704` poate trata vechea încărcare ca activă până la o oră de la trimiterea originală. Am demonstrat persistența câmpurilor, nu o întârziere de o oră pe telefon. La restaurare trebuie eliminate stările de transport dependente de dispozitiv, inclusiv termenele private, păstrând conținutul, ID-ul, destinatarii și confirmările reale. La o repornire obișnuită termenele trebuie păstrate.

## Riscuri identificate în cod

Aceste constatări descriu ramuri din cod, nu incidente măsurate pe telefoane. Căile Android pornesc din `android/app/src/main/java/io/github/nahida4479/ripplo`.

### Recepție în fundal · prioritate ridicată

`MainActivity.kt:165–195`, `mesh/MeshService.kt:29–38`, `lib/main.dart:109–126`. După 90 de secunde fără confirmare de la Flutter, verificarea programată iese dacă există voce activă sau Live Location. Nu programează alt control la terminarea acelei activități. Și după epuizarea celor două reîncercări, o instanță reținută poate fi tratată la următoarea cerere drept deja pornită. Riscul apare dacă instanța există, dar inițializarea nu s-a încheiat. De verificat cu o pornire blocată și apoi cu oprirea activității protejate. Recomand o stare explicită de inițializare și reverificare limitată la ieșirea din apel sau localizare, fără a distruge o sesiune activă ori a ocoli blocarea aplicației.

### SimpleX · prioritate ridicată

`lib/core/messenger_mobile.dart:2089–2092,2568–2571,2708–2764` și `lib/core/messenger_core.dart:120`. Verificarea fiecărui element SimpleX neconfirmat așteaptă în serie până la 5 s. Bucla mai multor contacte folosește aceeași sincronizare. Dacă șase interogări consecutive expiră, contactele următoare pot aștepta circa 30 s doar pentru aceste verificări. Este un calcul de limită, nu o latență observată. Recepția deja procesată pentru contactul curent nu suferă această întârziere. Recomand limită de timp pe ciclu, reluare echitabilă de la următorul mesaj și prioritate pentru primirea semnalizării apelurilor. Test cu două contacte și confirmări blocate pe primul.

### Apeluri de grup · prioritate medie

`lib/core/group_calls.dart:1034–1073`. Reîncercarea temporizată a sunetului verifică secvența și limita de 325 ms. Ramura de eroare a scrierii locale poate trimite același cadru prin RTC fără aceleași verificări, inclusiv după confirmare sau după expirarea celor 2 s de așteptare. Expirarea nu anulează operația de scriere. Riscul este trafic suplimentar și cadre vechi. Nu am demonstrat redare dublă. De verificat cu eroare locală întârziată după confirmare RTC. Recomand o singură decizie de retransmisie pe secvență. Pentru apelurile individuale, verificarea din `lib/core/messenger_rtc.dart:294–394` păstrează o rută pe care continuă să sosească media. Continuitatea fizică la schimbarea rețelei rămâne de măsurat.

### Copii automate · prioritate medie

`data/BackupJobService.kt:35–52,65–84`. Dacă scrierea în dosar eșuează temporar, blocul interior salvează eroarea și lasă `retry=false`. Android poate aștepta următoarea perioadă de 6 ore sau mai mult, dacă utilizatorul nu revine în aplicație. În plus, codul nu verifică rezultatul `schedule()`. Un refuz fără excepție nu este semnalat. Recomand diferențiere între erori tranzitorii și permisiuni revocate, reprogramare limitată pentru cele tranzitorii și verificarea rezultatului planificării. Test cu furnizor de documente temporar indisponibil și stocare insuficientă.

### Baterie · prioritate medie

`lib/core/messenger_mobile.dart:42–71,1778–1801`, `lib/core/messenger_core.dart:117`, `lib/core/messenger_private_routes.dart:70–89`. Pentru un mesaj trimis prin Nostr care așteaptă confirmarea, câmpul SimpleX `smpAt` poate lipsi. În acest caz, planificatorul din fundal revine la intervalul de 2 s chiar dacă termenul Nostr este în viitor și nu există altă activitate. Calea liniștită ar permite până la 8 s. Este frecvența programată, nu numărul de treziri fizice sau de transmisii. Recomand includerea termenului Nostr în calcul, cu păstrarea notificărilor imediate. De măsurat în aceleași condiții cu o coadă goală, cu o confirmare în așteptare și cu trafic activ.

## Verificări și reproducere

- Analiza Flutter locală fără probleme. 499 de teste existente trecute în 20 de fișiere. Testele au inclus întreruperea restaurării, pierderea confirmărilor, apelurile individuale și de grup, încărcarea jurnalului, poziția și comutarea rutelor.
- Cele trei probe suplimentare au eșuat conform descrierii în ambele rulări. Fișierul [AUDIT-0.66.170.patch](AUDIT-0.66.170.patch) reproduce condițiile în copii ale testelor existente. Pentru retestare folosiți o copie separată a sursei la commitul auditat, cu dependențele instalate. Patch-ul este exclusiv de diagnostic și înlocuiește temporar unele scenarii.
- Verificare locală a semnăturii și a sumei APK-ului arhivat la publicare. SHA-256 `1b13693209efeb7898a6e912db7dbfe1d3672c0ae4b90543a8667653fe47988c`. Cheie de test. Am verificat rezultatele existente [Android](https://github.com/lwxifer10000/Messenger-/actions/runs/51855165384) și [Flutter](https://github.com/lwxifer10000/Messenger-/actions/runs/51855165396) pentru același commit. Nu am relansat fluxurile.
- Lipsesc dispozitivele fizice. De validat pe Android și GrapheneOS, cu ecranul stins, Doze, relee reale, treceri Wi-Fi ↔ date mobile, GPS și restaurare pe alt telefon. Nu am modificat aplicația și nu am publicat nimic.

```sh
git apply AUDIT-0.66.170.patch
flutter test --no-pub -j 1 test/reserve_restore_test.dart test/chat_location_test.dart test/restore_continuity_test.dart --name 'asynchronous SimpleX|Slow failed live sends|group state after restore$'
```
