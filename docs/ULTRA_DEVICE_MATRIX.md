# Validare Android în perechi

Stare inițială **BLOCKED** în mediul de laborator. Nu există rezultate de pe telefoanele utilizatorilor. Se folosesc două profiluri de test cu identități distincte și un al treilea participant numai pentru grupuri. Nu dezinstala Messenger de pe un telefon cu istoric real. Nu revoca asocieri și nu restaura backupuri peste date reale.

## Condiții de măsurare

Înregistrează doar modelul, versiunea Android, varianta de sistem, versiunea Messenger, tipul instalării și politica de baterie/date. Etichetează dispozitivele A și B. Folosește mesaje de test numerotate și ceasuri sincronizate. Observă pe fiecare telefon starea înainte de schimbare, la 10 s, la 90 s și după revenirea conexiunii. Notează separat trimiterea, acceptarea la releu, prima afișare la B, persistența după redeschidere, confirmarea la A și citirea deliberată la B.

Pe fiecare pereche se inversează rolurile. Repetă de 20 de ori pentru schimbarea unui singur capăt și apoi a ambelor capete. Dacă ruta nu poate fi forțată din setări, marchează drept neconfirmată alegerea ei până la verificarea transportului real. Nu presupune că Bluetooth pornit înseamnă livrare prin Bluetooth.

| ID | Izolare și intervenție | Criteriu de acceptare |
|---|---|---|
| HW01 | Bluetooth activ pe ambele, Wi-Fi și date oprite, radio deconectat. Verifică separat BLE și L2CAP unde sunt disponibile | B păstrează o singură copie după redeschidere. A primește confirmarea și elimină intrarea din coadă. Fără stare de citire la primire |
| HW02 | Ca HW01, întrerupe legătura după primire și restabilește-o. Nu apăsa retrimitere | Fără duplicare, confirmarea se recuperează automat dacă există încă o rută. Pierderea exactă a două cadre necesită și testul de injecție din delivery_recovery_test |
| HW03 | Contact deja asociat SimpleX, comutare Wi-Fi sau BT spre rețea mobilă și invers, inclusiv perioadă offline | Istoricul și identitatea se păstrează. Verifică mesajele din coadă și semnalizarea în ambele sensuri. Un contact fără asociere SMP este caz separat |
| HW04 | Operatori diferiți, schimbare 4G/5G și invers, IPv4/IPv6, CGNAT, VPN și DNS privat în teste separate | Notează ruta efectivă, timpul până la livrare și starea abonamentelor. Documentează indisponibilitatea, fără confirmări false |
| HW05 | B în fundal, blocat, Doze, economisire de date, notificări oprite și proces terminat de OS, separat | Deosebește mesaj nesalvat, mesaj salvat fără notificare și confirmare neîntoarsă. După force stop verifică reluarea numai după redeschidere explicită |
| HW06 | Instalare nouă și upgrade semnat peste versiunea anterioară pe Android și GrapheneOS fără Play | Aceeași identitate și istoric după upgrade, fără reasociere nejustificată. Verifică semnătura, sesiunea și ultima confirmare după repornire |
| HW07 | Apel audio și video cu schimbarea rețelei pe rând la fiecare capăt, cameră și microfon oprite separat, TURN-only | Măsoară media decodată în ambele direcții unde este activată. O singură sesiune, fără sonerie repetată, fără reactivare sau rută directă în modul strict |
| HW08 | Export SAF criptat, anulare, spațiu limitat, restaurare pe dispozitiv de test cu cod corect, apoi arhivă alterată și cod greșit | Compară numărul și conținutul rândurilor și hashurile fișierelor eligibile. Eșecurile nu înlocuiesc datele. Verifică reconstrucția sigură a sesiunilor și un nou schimb bidirecțional |
| HW09 | Transfer întrerupt la schimbarea rețelei și la repornire, fișiere originale versus galerie | Hash identic doar unde se promite originalul. O singură copie finală, niciun succes înaintea verificării și salvării |
| HW10 | Grup de test, doi destinatari, o legătură întârziată, apoi o schimbare a componenței | Confirmări individuale. Confirmarea unui membru nu încheie livrarea pentru altul. Membrii eliminați nu primesc conținut nou |
| HW11 | Apeluri recente pe ambele telefoane, apel finalizat, pierdut, respins, cu video doar dintr-un sens, trecere Wi-Fi–mobil și repornire | O intrare la fiecare capăt, direcție corectă, filtru video după utilizare. Reapelarea respectă permisiunea de microfon, consimțământul pentru conexiuni directe și TURN exclusiv. Ștergerea conversației elimină apelurile din listă |
| HW12 | Trei și patru telefoane de test, inclusiv GrapheneOS, contacte reciproce, Wi-Fi local. Inițiază separat audio și video, refuză microfonul, schimbă camera, oprește microfonul, deconectează un invitat, părăsește apelul, apoi întrerupe legătura. Repetă cu TURN exclusiv | Fiecare sursă se aude separat. Camera invitatului pornește numai la cerere. Retragerea voluntară permite continuarea celorlalți. Pierderea neanunțată oprește sesiunea după timeout. Fără apel local în modul TURN exclusiv |
| HW13 | Cereri cu refuz, lipsă răspuns, unanimitate, retragere, pierderea conexiunii, ieșirea în fundal în timpul înregistrării | Fără fișier înainte de unanimitate. Verifică REC și oprirea vizibilă pe fiecare ecran, măsoară întârzierea revocării și verifică eliberarea camerei și a microfonului |
| HW14 | Deblocare refuzată apoi permisă, redare după repornire, întreruperea scrierii, spațiu insuficient, expirare și ștergere manuală, exportul backupului | Nicio redare înainte de autentificare. Compară fiecare pistă. Verifică absența fișierelor din galerie și backup, curățarea fișierelor parțiale și păstrarea înregistrărilor valide |
| HW15 | Patru telefoane Android, inclusiv GrapheneOS, în rețele separate. Trei participanți inițiali, vot refuzat apoi acceptat, al patrulea acceptă. Repetă cu TURN exclusiv și indisponibil | Verifică fiecare pereche audio/video. Niciun flux către al patrulea înainte de acceptare. Verifică traficul ICE pe dispozitive de laborator. Fără conexiune directă în modul exclusiv |
| HW16 | În timpul apelului schimbă Wi-Fi cu date mobile pe un singur telefon, apoi pe două. Întrerupe traficul fără închidere explicită. Repetă cu microfonul și camera oprite | Cronometrează refacerea fiecărei piste și confirmă că legăturile sănătoase continuă. Verifică lipsa unei noi sonerii, starea comenzilor și oprirea înregistrării la refacere |
| HW17 | Intră manual în PiP, folosește dezactivare microfon, revenire, închidere, blocare ecran și rotație. Repetă cu PiP indisponibil | Fără previzualizarea conversațiilor, microfonul respectă comenzile, revenirea păstrează apelul, închiderea eliberează camera și microfonul. Verifică lipsa înregistrării în PiP |

## Cum se interpretează rapoartele

În diagnosticul conexiunii, secțiunea Livrare, folosește voluntar „Copiază raportul de livrare”. Păstrează doar variațiile contoarelor într-o fereastră izolată. Contoarele sunt agregate și nu identifică un mesaj individual.

- La A, bleLinks arată vecinii disponibili. savedWaiters indică așteptări active. localChecks și savedReceipts ajută la separarea cererilor de dovezile primite.
- La B, pendingInbox și pendingReceipts separă procesarea locală de coada confirmărilor. Verifică și mesajul după redeschidere.
- Pentru SMP, validated și running nu garantează abonarea. Compară subscribed, pendingSubscription și evoluția outbox. Nu deduce starea unui anumit contact dintr-un total global.
- Dacă B a primit și A nu are confirmarea, notează momentul exact fără a retrimite manual mesajul. Nu exporta conversații, capturi cu identificatori, IP-uri, adrese de releu, coduri de backup sau logcat brut.
