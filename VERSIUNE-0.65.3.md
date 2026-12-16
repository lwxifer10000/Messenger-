# Messenger 0.65.3 pentru Android

[Descarcă versiunea de test](https://raw.githubusercontent.com/lwxifer10000/Messenger-/downloads/0.65.3/Messenger-v0.65.3.apk) · [Conectarea stației](VERSIUNE-0.65.0.md) · [Canale și confirmări](VERSIUNE-0.65.1.md) · [Istoric radio și GPS](VERSIUNE-0.65.2.md)

Înainte de actualizare, salvează conversațiile Messenger și codul de recuperare. Istoricul radio local rămâne separat de această copie. Dacă Android refuză actualizarea, păstrează instalarea existentă până când verifici datele.

## Verifică legătura cu stația

Deschide **Setări → LoRa → Conexiunea cu stația**. Panoul afișează starea curentă, ora conectării sau a următoarei încercări, numărul de întreruperi și ultima problemă detectată. Datele se actualizează la evenimente. Deschiderea panoului citește starea locală, fără să ceară o scanare sau să trimită un mesaj radio.

<p><img src="test/goldens/meshtastic-health-dark.png" width="300" alt="Panou de diagnostic cu două întreruperi, ora următoarei încercări și butonul Reîncearcă acum. Date simulate."></p>

- În timpul pauzei apasă **Reîncearcă acum** pentru a solicita o nouă conectare. Aplicația ignoră comenzile duplicate sau expirate. Schimbarea stației anulează încercarea veche. O operație deja începută de Android se poate termina înainte de pornirea celei noi.
- **Deconectează** elimină selecția manuală inclusiv în timpul așteptării. Dacă detectarea automată prin Wi-Fi este activă, Messenger poate continua să caute stații. Oprește și detectarea automată dacă vrei să oprești căutarea.
- Contoarele sunt locale și se resetează la selectarea stației sau repornirea transportului. O întrerupere înseamnă pierderea unei conexiuni deja stabilite. O căutare fără rezultat contează doar ca eșec. Dacă legătura cade în primul minut, aplicația păstrează seria de eșecuri pentru calculul pauzei.
- **Conectat** confirmă legătura telefonului cu stația. Livrarea către un alt nod are propria confirmare. Reconectarea nu retrimite automat textele din Chat Meshtastic. Conversațiile Messenger au o coadă de livrare separată.

## Dacă stația nu răspunde

| Simptom | Ce poți verifica |
| --- | --- |
| Bluetooth oprit sau permisiuni lipsă | Activează Bluetooth. Pe Android 12 sau mai nou permite accesul la dispozitivele din apropiere. Pe versiunile mai vechi verifică permisiunea de localizare pentru scanare. |
| Stație ocupată sau conectare eșuată | Deconectează aplicația care folosește deja stația. Verifică alimentarea și distanța. |
| USB indisponibil | Verifică alimentarea, suportul USB Host și cablul de date. Selectează din nou stația dacă adresa USB s-a schimbat sau Android a cerut permisiunea. |
| Configurare inițială incompletă | Verifică firmware-ul și reconectează stația. Aplicația așteaptă un ID de nod valid și răspunsul Meshtastic corespunzător cererii curente. Un răspuns vechi nu activează legătura. |
| Stație Wi-Fi absentă | Verifică dacă telefonul și stația sunt în aceeași rețea locală. Pentru o căutare manuală, deschide configurarea stației. |

## Pauze și economisirea bateriei

Pauzele obișnuite sunt de **15, 30, 60, 120 și apoi 300 de secunde**. Dacă stația este ocupată, Bluetooth este oprit sau permisiunile lipsesc, aplicația poate aștepta direct 5 minute. După cel puțin un minut de conexiune stabilă, o nouă întrerupere pornește de la 15 secunde. Ora afișată este aproximativă. Verificarea periodică, restricțiile Android în fundal și durata căutării pot întârzia conectarea. Schimbarea orei telefonului nu modifică durata pauzei.

Pentru stația Wi-Fi selectată, aplicația evită scanările Bluetooth. Pentru o stație Bluetooth deja asociată, încearcă direct adresa cunoscută. Căutarea automată extinsă în rețeaua locală se face cel mult o dată la cinci minute în timpul aceleiași instanțe a transportului. Între căutări, Messenger poate folosi mDNS și adresa memorată. Butonul de reîncercare scurtează pauza de conectare, dar păstrează limita căutărilor extinse automate. Scanarea manuală rămâne disponibilă. Economia efectivă de energie nu a fost măsurată pe telefon.

## Verificări și probă pe teren

Testele JVM includ o stație simulată prin TCP pe interfața locală, două sesiuni cu întrerupere, identificarea răspunsurilor întârziate, schimbarea orei, limitarea căutărilor și refuzul comenzilor vechi. Testele Flutter verifică panoul în română și comenzile către Android. Captura folosește date simulate.

Pe un telefon de test, conectează stația și verifică ora conectării. Oprește stația, urmărește starea și apoi repornește-o. Verifică mai întâi reconectarea automată, apoi repetă proba cu **Reîncearcă acum**. Încearcă și o deconectare manuală în timpul pauzei, cu detectarea automată oprită. Pentru livrare radio, verifică separat primirea unui text nou pe o a doua stație. Repetă cu ecranul blocat și urmărește consumul în aceleași condiții pe ambele versiuni.

Versiunea 0.65.3 are codul Android 6503 și folosește o cheie de test. Codul Kotlin, Java și Flutter este recompilat. Pachetul păstrează resurse și biblioteci precompilate din Ripplo 0.64.0. [Detalii despre metoda de compilare](VERSIUNE-0.64.5.md). Compilarea integrală prin Gradle și verificările pe telefoane și stații fizice rămân de făcut.
