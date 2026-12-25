# Messenger 0.66.167 · audit local

Versiunea ARM64 6767, commit `cb7ac57c3c425ff61d7c66dec4f928da0adc268b`. Raportul acoperă codul și testele disponibile pentru recepție, apeluri, poziție, copii și recuperare. Nu certifică dispozitive fizice. Căile Android pornesc din `android/app/src/main/java/io/github/nahida4479/ripplo`.

## Prioritate ridicată

1. **Recepție după pornire.** În `MainActivity.kt:165–183` și `mesh/MeshService.kt:30–34`, serviciul consideră pornirea reușită imediat după lansarea Dart. În `lib/services/inbox_startup.dart:9–23` excepțiile se reîncearcă, însă lipsa autorizării în răspuns încheie imediat verificarea. În `lib/main.dart:109–121` aplicația așteaptă apoi o fereastră vizibilă. Nu există o confirmare către serviciu după inițializarea efectivă a recepției. Risc de mesaje întârziate dacă motorul nu devine gata. Recomand confirmare explicită, revalidarea limitată a stărilor tranzitorii și oprire la refuz. Nu se acordă permisiuni implicit. Test de acceptare cu repornire, telefon deblocat o dată, aplicație nedeschisă și canal Flutter inițial indisponibil.

2. **Restaurarea blochează coada de criptare.** În `bridge/RipploMeshPlugin.kt:1420,2170–2178,2422` citirea întregii arhive din furnizorul de documente și validarea ei folosesc același executor cu un singur fir ca operațiile Signal. Un fișier mare sau un furnizor lent poate amâna procesarea mesajelor din profilul încă activ. Riscul de întârziere nu dovedește pierderea mesajelor. Recomand pregătire anulabilă pe un executor separat, rezervarea exclusivă a importului și serializare la comutarea profilului. Test cu citire blocată și mesaje simultane.

3. **Eșec la închiderea profilului anterior.** În `lib/services/restore_session.dart:12`, prima închidere precedă blocul de tratare a erorilor. Dacă eșuează, coordonatorul nu mai face curățare sau redeschidere. `lib/services/app_lock.dart:129–143` păstrează ecranul protejat. Datele nu au fost încă înlocuite. Importul pregătit are o expirare de 120 s. Recomand abandonarea imediată a importului și reinițializare controlată când vechea sesiune s-a închis doar parțial. Testul trebuie să excludă două sesiuni active.

## Prioritate medie

4. **Fișier temporar după oprirea procesului.** `data/BackupEngine.kt:145,218–232` șterge `restore-staging.db` la începutul altui import sau la eliberarea normală. `mesh/Shared.kt:36–72` recuperează profilul, dar nu curăță baza temporară la pornire. După o oprire brutală poate rămâne o copie criptată voluminoasă. Recomand curățare o singură dată la pornire, sub protecție contra unui import activ. Verificare cu spațiu limitat și oprire înainte de activare.

5. **Sunetul apelurilor de grup pe două rute.** `lib/core/group_calls.dart:44–48,980–984,1035–1045,1243–1267` permite o reîncercare la 300 ms, transmite cel mult 255 ms în câmpul dedicat și limitează așteptarea la 465 ms. Exemplu teoretic cu o rafală locală pierdută, următoarea la 60 ms, întârziere locală de referință neglijabilă și 235 ms pe ruta alternativă. Redarea următoarei poate avansa la 525 ms, iar copia vine la 535 ms și poate fi respinsă ca veche. Este un risc de gol audio, fără dovada închiderii apelului. Recomand adaptarea retransmisiei la bugetul receptorului, fără creșterea permanentă a latenței. Test cu pierdere selectivă și latențe asimetrice.

6. **Live Location și consumul pe rute lente.** `lib/ui/components/chat_live_session.dart:174–177,277–305` cere o poziție proaspătă după o transmisie de cel puțin 5 s. Dacă ruta apare disponibilă, dar transferurile lente eșuează repetat, pauza rămâne de 2 s. `LiveLocationService.java:80–93` poate scoate GPS-ul din regimul de staționare. Recomand diferențierea unei livrări lente reușite de o serie de eșecuri, cu pauze progresive și reluare imediată la revenirea rutei. Păstrați expirarea pozițiilor și durata aleasă.

7. **Menținerea procesorului activ înaintea confirmării rutei.** `mesh/MeshEngine.kt:397–403,690–704` solicită până la 30 s de activitate pentru DATA și ACK înainte de rezultatul trimiterii. Când legătura tocmai a dispărut, trimiterea poate eșua după această solicitare. Timpul nu se cumulează la fiecare pachet cât blocarea este activă. Recomand măsurarea cu Battery Historian sau dumpsys batterystats și evitarea cererilor fără rută utilizabilă, păstrând protecția recepției.

## Limită documentată

8. **Copii automate.** `lib/data/backup_metadata.dart:64–74`, `lib/main.dart:121–124`, `bridge/RipploMeshPlugin.kt:2036–2039` și `lib/translations.dart:2920` prevăd verificarea la pornire și la revenirea în aplicație. Intervalul de 24 h este minimul dintre copii. Dacă se dorește o copie și fără redeschidere, trebuie planificată separat ca lucrare Android cu acces valid la dosar și condiții de baterie și spațiu.

## Limite suplimentare de verificat pe dispozitive

- Apel individual cu Wi-Fi, 4G/5G și invers, pe ambele telefoane, cu ecranul blocat. Măsurați pauzele audio/video și reconectările. Recuperarea este limitată în timp prin `lib/core/call_manager.dart:17–25,755–812`.
- Live Location cu ecranul stins, GPS indisponibil, permisiune retrasă și închidere de proces. Serviciul folosește START_NOT_STICKY. Nu reporniți urmărirea fără o autorizare valabilă. Verificați expirarea pe hartă și radar.
- Migrare cu două identități, cod greșit, furnizor lent, spațiu insuficient, oprire înainte și după decizia SQLite. După confirmare se finalizează noul profil. Verificați separat atașamentele, identitatea, recepția și folderul pentru copii.
- Android și GrapheneOS fără servicii Google, cu Doze și economisire de energie. Comparați consumul în repaus, în apel și cu GPS staționar pe aceeași durată și același dispozitiv.

## Dovezi

- Flutter Analyze fără probleme. Rulare locală cu 407 teste Flutter selectate și 21 de teste Python, toate trecute.
- Patru probe suplimentare de caracterizare din `/workspace/work167/audit167.dart`, executate temporar în directorul test. Ele confirmă comportamentul actual, nu reprezintă remedieri. Cu o autorizare inițial absentă, funcția de autorizare nu mai interoghează singură canalul în 10 minute simulate. O excepție la prima închidere produce numai apelul close. În 48 de ore fără resume apare o singură verificare a copiei. Cu rută raportată disponibilă și transmisii eșuate după 5 s, au fost 9 încercări într-un minut simulat, la secundele 0, 7, 14, 21, 28, 35, 42, 49 și 56, cu 8 solicitări fresh. Acestea nu reprezintă măsurători ale consumului fizic.
- Istoricul compilării [Android](https://github.com/lwxifer10000/Messenger-/actions/runs/51840018333) și al [regresiilor](https://github.com/lwxifer10000/Messenger-/actions/runs/51840018330) aparține publicării anterioare. Nu s-a lansat o nouă compilare de distribuție.
