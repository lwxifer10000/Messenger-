# Messenger 0.65.1 pentru Android

[Descarcă APK-ul de test](https://raw.githubusercontent.com/lwxifer10000/Messenger-/downloads/0.65.1/Messenger-v0.65.1.apk) · [Cum funcționează Chat Meshtastic](VERSIUNE-0.65.0.md)

Actualizarea include funcțiile din 0.65.0. Fă o copie criptată a conversațiilor și păstrează codul de recuperare înainte de instalare. Pentru a verifica schimbul de mesaje nu trebuie să modifici configurația radio.

## Confirmări pentru mesajele directe

În **Setări → LoRa → Chat Meshtastic**, selectează canalul și apasă **Alege un nod**. După trimitere, verifică starea afișată sub mesaj.

- **Predat stației** înseamnă că scrierea către stația locală s-a încheiat. Recepția la destinație este încă necunoscută.
- **Confirmat de nod** include durata măsurată în milisecunde de la începutul scrierii către stație până la confirmarea primită de la nodul ales. Durata include și conexiunea locală. Nu indică momentul în care persoana a citit mesajul.
- **Neconfirmat după 2 min** apare la următoarea verificare periodică a sesiunii. Confirmările întârziate actualizează starea. O confirmare pierdută poate însemna că mesajul a ajuns, așa că aplicația nu repetă automat transmisia.
- Difuzările către toți membrii canalului nu au confirmări individuale. Stările se aplică chatului radio standard. Cele mai recente 100 de mesaje se păstrează numai pe durata sesiunii.

## Canale Meshtastic

În **Setări → LoRa → Canale Meshtastic** vezi numele, indicii și rolurile canalelor active. Aplicația semnalează canalele pe care stația raportează trimiterea prin MQTT.

Poți redenumi un canal secundar existent și poți opri trimiterea către MQTT pe acel canal. Aceste acțiuni **modifică stația fizică**. Înainte de o probă, păstrează o copie a configurației radio și folosește un canal secundar de test. Copia conversațiilor Messenger nu conține configurația radio.

1. Selectează manual propria stație prin Bluetooth sau USB CDC ACM. Prin Wi-Fi și la conectare automată, lista permite doar consultarea.
2. Alege un canal secundar. Numele trebuie să fie unic și să aibă cel mult 11 octeți în UTF-8. Diacriticele pot ocupa mai mulți octeți. Canalul principal, indicele zero și numele rezervat admin sunt protejate.
3. Apasă **Continuă**, verifică identificatorul stației, canalul, noul nume și opțiunea MQTT. **Înapoi** permite corectarea. Doar **Salvează** solicită scrierea.
4. Menține conexiunea până la terminarea verificării. Dacă stația repornește sau salvarea nu poate fi confirmată, reconectează-te și verifică setările înainte de o nouă încercare.

<p><img src="test/goldens/meshtastic-channels-dark.png" width="300" alt="Confirmarea unei modificări pe o stație simulată"></p>

**Redenumirea schimbă identitatea canalului radio.** Celelalte stații trebuie să folosească același nume și aceeași cheie. Redenumirea nu schimbă cheia. Istoricul temporar al canalului se golește la reconfigurare. O deconectare încheie întreaga sesiune. Oprirea trimiterii prin MQTT pe o stație nu împiedică alte stații să retransmită pe internet și nu dezactivează recepția MQTT.

Aplicația citește configurația locală, o compară cu cea din sesiunea curentă și refuză o scriere bazată pe date schimbate. Păstrează celelalte câmpuri ale configurației, inclusiv cheia. Cheile nu sunt afișate sau trimise în interfața Flutter. Pentru confirmarea modificării, aplicația recitește canalul și compară răspunsul cu datele solicitate. Nu există editare la distanță, adăugare sau ștergere de canale, schimbare a cheilor ori activare MQTT prin acest panou.

## Probă fără internet cu două stații

1. Folosește două telefoane și două stații configurate pentru aceeași regiune, aceiași parametri radio, același canal și aceeași cheie. Alege un canal de test cu MQTT oprit. Oprește datele mobile și Wi-Fi pe ambele telefoane. Păstrează Bluetooth activ dacă acesta face legătura cu stația locală.
2. Conectează fiecare telefon la propria stație. În **Noduri Meshtastic** verifică identificatorii. Lista poate include și noduri vechi.
3. Trimite un text scurt pe canal, fără informații personale. Verifică apariția lui pe celălalt telefon. Apoi trimite un mesaj direct, de exemplu „Recepție A”, și răspunde în sens invers cu „Recepție B”.
4. Compară apariția mesajelor la destinație cu starea afișată la expeditor. Notează modelul stației, firmware-ul, tipul conexiunii, durata confirmării și valorile RSSI/SNR disponibile. Nu partaja cheia sau codul QR de configurare.

## Verificări și limite

Testele rulează cu două sesiuni radio simulate, inclusiv mesaje bidirecționale, duplicate, confirmări întârziate, răspunsuri de la un nod greșit, configurații modificate extern și salvare cu recitire. Folosind biblioteca Python meshtastic 2.7.11, comanda `python tool/check_meshtastic_vectors.py` compară 16 exemple serializate cu datele din testele Kotlin. Captura interfeței folosește date de test.

Versiunea 0.65.1 are codul Android 6501 și este semnată cu o cheie de test. Codul Kotlin, Java și Flutter este recompilat. [Metoda de compilare](VERSIUNE-0.64.5.md) folosește și resurse și biblioteci precompilate din Ripplo 0.64.0. Nu s-a efectuat o compilare integrală cu Gradle. Instalarea și comunicarea cu stații fizice, inclusiv salvarea setărilor pentru diferite versiuni de firmware, rămân de verificat.
