# Messenger 0.65.0 pentru Android

Versiune de test, cod 6500. [Descarcă APK-ul](https://raw.githubusercontent.com/lwxifer10000/Messenger-/downloads/0.65.0/Messenger-v0.65.0.apk). Include [optimizările din 0.64.5](VERSIUNE-0.64.5.md). Salvează o copie criptată a conversațiilor și codul de recuperare înainte de actualizare. Poți instala direct această versiune peste cea anterioară semnată cu aceeași cheie.

## Cum folosești stația

1. În **Setări → LoRa → Configurează stația**, alege manual propria stație Meshtastic. Dacă o altă aplicație o folosește deja prin Bluetooth, deconecteaz-o mai întâi. Dacă Messenger a ales o stație automat, oprește detectarea automată și deconecteaz-o înainte de selecția manuală.
2. Deschide **Noduri Meshtastic**. Verifică ID-ul stației și ultima oră raportată pentru nodurile din zonă. Poți căuta după nume sau ID și poți copia ID-ul atingând rândul. Butonul de reîmprospătare citește informațiile locale. Nu transmite o cerere de localizare.
3. Deschide **Chat Meshtastic**. Alege un canal activ raportat de stație. Implicit, trimiți tuturor celor care pot recepționa canalul. Pentru o conversație directă apasă **Alege un nod** și verifică ID-ul. Numele afișate pot fi identice.
4. Scrie textul, apasă **Continuă**, verifică din nou canalul și destinatarul, apoi apasă **Trimite**. Limita la trimitere este de 200 de octeți în UTF-8. Diacriticele și emojiurile pot ocupa mai mulți octeți. Pentru alt destinatar trebuie întâi să golești ciorna.
5. Mesajele cele mai noi apar primele. Lista **Mesaje directe recente** oferă acces la ultimele trei conversații directe primite, cu canalul aferent. Pentru celelalte alege canalul și nodul.

<p>
<img src="test/goldens/meshtastic-chat-dark.png" width="300" alt="Chat Meshtastic cu două canale și date simulate">
<img src="test/goldens/meshtastic-nodes-dark.png" width="300" alt="Bateria stației, semnal și noduri simulate">
</p>

Imaginile sunt generate de testele interfeței, cu date simulate.

## Ce înseamnă stările mesajelor

- **În așteptare** înseamnă că mesajul este în coada locală de transmisie a sesiunii curente.
- **Predat stației** înseamnă că operația de scriere pe conexiunea locală s-a încheiat. Recepția la destinație rămâne neconfirmată.
- **Confirmat de nod** apare când sosește o confirmare radio pentru mesajul direct, cu ID-ul și expeditorul așteptate. Aceasta nu confirmă citirea. Difuzările nu au confirmare individuală.
- O eroare de rutare raportată de stație sau de destinatar poate marca mesajul ca eșuat. În lipsa unei confirmări, starea poate rămâne **Predat stației**.

## Confidențialitate și limite

Chatul Meshtastic folosește portul standard TEXT_MESSAGE_APP (1). Conversațiile criptate Messenger folosesc în continuare portul 256. Mesajele standard au protecția oferită de firmware și de configurarea Meshtastic. Ele nu beneficiază de criptarea integrală a conversațiilor Messenger. O cheie de canal publică poate fi cunoscută de oricine. Evită informațiile sensibile.

Stația poate retransmite mesaje pe internet prin MQTT. Aplicația afișează un avertisment pentru canalele care raportează această opțiune. Absența avertismentului nu exclude retransmiterea prin alt nod. Chatul ignoră mesajele primite marcate ca sosite prin MQTT și mesajele adresate altor noduri.

Ultimele 100 de mesaje radio standard sunt ținute în memoria sesiunii. La deconectare se pot pierde inclusiv mesajele rămase în coadă. La reconfigurarea unui canal se golește istoricul său temporar și trebuie redeschis panoul. Istoricul și coada persistentă ale conversațiilor Messenger rămân separate. Nu există trimitere automată către SMS sau alte rețele din acest panou. Sunt acceptate doar texte.

Messenger citește canalele active și nu modifică setările sau cheile stației. Nu afișează și nu exportă cheile. Informațiile despre baterie, alimentare, tensiune, utilizarea canalului, timpul de emisie, RSSI, SNR și numărul de salturi depind de datele raportate. Prezența în listă nu garantează că nodul este accesibil acum.

## Conectare și verificări

Pe lângă Bluetooth și Wi-Fi, versiunea adaugă suport experimental USB CDC ACM la 115200 baud. Sunt necesare un telefon cu USB host/OTG, un cablu de date, permisiunea Android și o stație cu firmware Meshtastic compatibil. Alege doar un dispozitiv pe care îl recunoști. Adaptoarele CP210x și CH340 nu au drivere incluse.

Testele JVM folosesc pachete de referință serializate cu biblioteca Python meshtastic 2.7.11 și o stație simulată. Acoperă diacritice, telemetrie, confirmări, duplicate, destinatari, schimbarea sesiunii, izolarea între protocoale și reasamblarea cadrelor seriale. Testele Flutter verifică inclusiv selecția, confirmarea și blocarea unei ciorne după schimbarea stației.

Codul Android al aplicației și codul Flutter au fost recompilate. Pachetul păstrează resurse și biblioteci precompilate din Ripplo 0.64.0 și folosește o cheie de test. [Metoda de compilare](VERSIUNE-0.64.5.md) diferă de compilarea integrală cu Gradle. Instalarea și comunicarea cu stații fizice nu au fost verificate. Pentru prima probă folosește două stații configurate pe același canal, un text fără date sensibile și verifică recepția în ambele sensuri, întâi pe canal și apoi direct.

Pentru a compara cei 11 vectori din testele JVM cu formatul oficial, instalează în mediul Python de testare pachetul `meshtastic==2.7.11` și rulează `python tool/check_meshtastic_vectors.py` din rădăcina proiectului. Acest pachet nu este o dependență a aplicației Android.
