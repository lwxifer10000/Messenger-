# Messenger 0.65.5 · Fotografii prin Meshtastic

[APK Android de test](https://raw.githubusercontent.com/lwxifer10000/Messenger-/downloads/0.65.5/Messenger-v0.65.5.apk) · [Sume SHA-256](https://raw.githubusercontent.com/lwxifer10000/Messenger-/downloads/0.65.5/SHA256SUMS-0.65.5.txt) · [Surse](https://github.com/lwxifer10000/Messenger-/tree/v0.65.5)

**Pe LoRa primești o previzualizare color.** Pentru fișierul original ai nevoie și de o legătură rapidă între cele două telefoane. Ambele telefoane trebuie să ruleze Messenger 0.65.5 sau o versiune compatibilă. Un client Meshtastic obișnuit poate continua să schimbe texte și poziții, însă nu poate reconstrui aceste fotografii.

<img src="test/goldens/meshtastic-photos-dark.png" width="300" alt="Previzualizare primită și transfer întrerupt, cu date simulate">

## Cum trimiți fără internet

1. Conectează manual stația în **Setări → LoRa**. Verifică dacă stațiile folosesc canale compatibile și dacă ai voie să transmiți acest volum de date în regiunea ta.
2. Deschide **Chat Meshtastic**, selectează canalul și apasă **Alege un nod**. Fotografiile se trimit numai către un singur nod.
3. Cu editorul gol, apasă **Fotografie prin Meshtastic**. Alege un JPEG sau PNG de cel mult 20 MiB. Limitele de decodare sunt 50 de megapixeli pentru JPEG și 16 pentru PNG.
4. Verifică destinatarul, imaginea pe care o va vedea, numărul de fragmente și timpul minim estimat. Confirmă numai dacă poți lăsa stația conectată. Pentru imagini confidențiale, folosește conversația criptată Messenger.
5. Urmărește progresul. La expeditor, contorul arată fragmentele predate stației. Destinatarul vede fragmentele primite și poate apăsa **Confirmă primirea** după verificarea imaginii. Confirmarea este un mesaj radio manual și se poate pierde.

## Timpul și consumul de canal

Aplicația alege o latură maximă de 48, 64 sau 80 de pixeli după semnal, numărul de salturi și încărcarea raportată. Păstrează aproximativ proporțiile imaginii și folosește 16 culori. O imagine 4∶3 poate avea următoarele dimensiuni.

| Imagine | Date utile | Fragmente | Timp minim între primul și ultimul fragment |
|---|---:|---:|---:|
| 48 × 36 | 914 B | 5 | 2 min |
| 64 × 48 | 1.586 B | 9 | 4 min |
| 80 × 60 | 2.450 B | 13 | 6 min |

O singură operație foto poate fi activă la o stație. Messenger lasă minimum 30 de secunde între scrierile foto către stație și acordă prioritate celorlalte mesaje din coadă. Datele de telemetrie locală primite în ultimele zece minute suspendă transmiterea la o utilizare a canalului de cel puțin 25% sau la un timp de emisie raportat de cel puțin 5%. În lipsa datelor recente rămâne limita de timp. Durata reală poate fi mult mai mare. Firmware-ul, regiunea, configurația modemului și traficul din rețea pot întârzia sau împiedica livrarea. Aplicația nu schimbă setările radio și nu poate garanta respectarea limitelor regionale doar prin această temporizare.

## Dacă lipsesc fragmente

- **Pauză** oprește programarea următoarelor fragmente. Un pachet deja predat stației poate pleca în continuare. După reconectare, deschide aceeași conversație și apasă **Reia**. Transferul salvat nu repornește singur.
- Dacă expeditorul a terminat și imaginea este incompletă, destinatarul apasă **Cere ce lipsește**. Expeditorul apasă **Retrimite ce lipsește** după primirea raportului. Când nu a ajuns niciun fragment sau niciun raport, expeditorul poate alege **Retrimite tot**. O verificare de integritate eșuată impune retransmiterea tuturor fragmentelor.
- Sunt permise două runde suplimentare de trimitere și cinci răspunsuri per fotografie la destinatar, incluzând cererea originalului. Un pachet primit nu declanșează automat transmiterea de fotografii.
- Istoricul radio local păstrează criptat cel mult 12 transferuri per stație, inclusiv cele incomplete, separat de cele 100 de texte. Dacă toate locurile sunt ocupate de trimiteri proprii, șterge manual transferuri vechi pentru a primi altele. Arhiva se poate consulta offline. Ștergerea istoricului elimină și fotografiile locale. Reconfigurarea canalului poate șterge transferurile de pe acel canal.

## Cum primești originalul

După primirea previzualizării, apasă **Cere originalul**. Expeditorul vede cererea și decide dacă apasă **Trimite originalul**. Pentru a fi disponibil, contactul Messenger trebuie să fie verificat, să aibă atașamentele deblocate și să fie conectat direct prin LAN, Wi-Fi Direct sau Wi-Fi Aware. Funcția poate fi folosită fără internet în aceeași rețea locală.

**Verificați separat cui îi aparține ID-ul radio.** Aplicația nu asociază automat nodul cu un contact Messenger. Expeditorul alege contactul și selectează din nou fișierul. Aplicația verifică local amprenta SHA-256 și cere confirmarea înainte de a trimite fișierul neschimbat, cu eventualele metadate GPS. Urmăriți livrarea în conversația Messenger criptată. Dacă originalul a fost modificat, șters sau nu mai este disponibil, previzualizarea nu permite recuperarea lui.

## Compatibilitate și confidențialitate

MP1 este un format experimental Messenger pe portul privat Meshtastic 256. Folosește un antet de 26 B și maximum 192 B de date per fragment. Identificatorul include 8 octeți aleatorii și primii 12 octeți din SHA-256 calculat peste aceștia și previzualizare. Raportul folosește o mască de biți pentru fragmentele lipsă. Aplicația ignoră pachetele foto marcate MQTT, difuzările și pachetele adresate altui nod.

Previzualizarea conține dimensiunile, paleta și pixelii, fără EXIF. Protecția transmisiei depinde de stație, canal și firmware. Verificarea integrității detectează coruperea, dar nu autentifică persoana. Releele și punțile MQTT pot retransmite date în funcție de configurarea rețelei. Criptarea integrală Messenger se aplică trimiterii separate a originalului.

## Verificări și limite

Testele automate folosesc date și stații simulate. Au fost verificate livrarea către un nod selectat, compatibilitatea pachetelor cu formatul Meshtastic, reordonarea, duplicatele, coruperea, pauza, salvarea criptată, recuperarea selectivă și blocarea la congestie. Proba pe teren cu două telefoane Android și două stații fizice rămâne de făcut.

Codul Android este 6505. APK-ul folosește aceeași cheie de test ca 0.65.4. Fă o copie de siguranță înainte de instalare. Codul Kotlin, Java și Flutter este recompilat. Pachetul păstrează unele resurse și biblioteci precompilate din Ripplo 0.64.0. Compilarea integrală prin Gradle rămâne de verificat. [Detalii despre compilare](VERSIUNE-0.64.5.md).
