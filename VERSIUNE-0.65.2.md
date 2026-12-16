# Messenger 0.65.2 pentru Android

[Descarcă versiunea de test](https://raw.githubusercontent.com/lwxifer10000/Messenger-/downloads/0.65.2/Messenger-v0.65.2.apk) · [Conectarea unei stații](VERSIUNE-0.65.0.md) · [Configurarea canalelor](VERSIUNE-0.65.1.md)

Înainte de actualizare, salvează o copie criptată a conversațiilor Messenger și codul de recuperare. Istoricul radio introdus în această versiune este local și separat de copia conversațiilor. Mesajele radio din 0.65.1 au fost ținute în memorie și nu se pot recupera după închiderea sesiunii vechi.

## Istoric radio offline

Deschide **Setări → LoRa → Istoric radio** și alege ID-ul stației. Mesajele cele mai noi apar primele, cu ora, canalul și identificatorul celuilalt nod. Poți consulta istoricul și după deconectare, fără internet sau stație pornită.

- Pentru fiecare stație selectată manual se păstrează până la 100 de texte, în total pe toate canalele. La atingerea limitei, mesajele vechi sunt înlocuite. Istoricul nu este o arhivă nelimitată.
- Arhiva se află în zona privată a aplicației, exclusă din backupul automat Android. Messenger folosește AES-GCM cu o cheie derivată prin HMAC-SHA-256 din cheia locală protejată de Android Keystore. Fișierele conțin date criptate, iar numele lor nu afișează ID-ul stației.
- Dacă datele nu pot fi autentificate sau stația nu a trimis configurația necesară, aplicația avertizează și evită suprascrierea arhivei. La reconectare, verifică dacă configurația canalului corespunde celei salvate. Modificarea unui canal, inclusiv redenumirea, poate șterge istoricul lui.
- Pentru ștergere, deschide stația, mergi la finalul listei afișate, apasă **Șterge istoricul radio** și confirmă ID-ul. Se șterg datele locale ale stației și pozițiile temporare din sesiunea curentă. Copiile altor persoane rămân la ele.
- Dezinstalarea, ștergerea datelor sau înlocuirea cheii locale la restaurare pot face istoricul inaccesibil.

## Retrimitere controlată

În **Setări → LoRa → Chat Meshtastic**, selectează același canal și nod. Pentru un text direct eșuat sau neconfirmat, apasă **Retrimite**, verifică textul, canalul și ID-ul nodului, apoi apasă **Confirmă**.

Aplicația limitează retrimiterea la două încercări suplimentare. Nu retransmite la reconectare. O nouă încercare folosește același ID de pachet, fără a adăuga o nouă bulă în conversație. Confirmările întârziate pot anula o încercare încă în coadă. Aceste măsuri reduc riscul duplicatelor, fără garanția livrării o singură dată. Unele stații pot ignora un ID văzut recent.

Un text fără confirmare poate fi deja la destinatar. Dacă întreruperea a survenit în timpul trimiterii, verifică mai întâi cu destinatarul. Difuzările, pozițiile GPS și textele care încep cu `geo:` nu au buton de retrimitere. Nodul trebuie să fie în lista stației, iar câmpul de mesaj trebuie să fie gol.

## Poziția GPS, radarul și busola

1. În **Chat Meshtastic** selectează canalul și, pentru o trimitere directă, apasă **Alege un nod**. Implicit, destinatarul este întregul canal.
2. Cu editorul gol, atinge pictograma de locație de lângă **Continuă**. Alege **Locația mea actuală** sau **Lipește coordonate**.
3. Verifică destinatarul, coordonatele și precizia. Doar **Trimite** expediază punctul. Funcția trimite o singură poziție folosind formatul standard Meshtastic POSITION_APP, portul 3. Nu solicită permisiunea de localizare în fundal.
4. Atinge **În apropiere** pe o poziție primită. **Actualizează poziția mea GPS** calculează local direcția și distanța. Poți comuta între radarul conversației și busola către un punct. Verifică ora punctului. Fără un senzor compatibil, nordul rămâne sus.

**Confidențialitate.** Mesajele Meshtastic folosesc protecția oferită de stație și canal. Criptarea arhivei de pe telefon nu extinde criptarea conversațiilor Messenger asupra traficului radio. Alte stații pot salva sau retransmite coordonatele, inclusiv pe internet prin MQTT. Nu trimite o poziție precisă pe un canal public dacă vrei să rămână privată.

Pachetele GPS din chatul radio sunt temporare. Pentru pozițiile primite, aplicația păstrează cel mai recent punct al fiecărui nod pentru canalul și destinatarul respectiv, în limita a 100 de înregistrări de poziție pe sesiune. Coordonatele trimise ca text obișnuit sunt păstrate ca text. Deschiderea hărții sau copierea coordonatelor le transmite aplicației externe sau clipboardului.

<p>
<img src="test/goldens/meshtastic-history-dark.png" width="270" alt="Istoric radio local cu mesaje simulate">
<img src="test/goldens/meshtastic-gps-dark.png" width="270" alt="Previzualizarea coordonatelor și destinatarului">
<img src="test/goldens/meshtastic-compass-dark.png" width="270" alt="Busola către un punct de test">
</p>

## Verificări și limite

Testele acoperă recuperarea după reconectare, integritatea arhivei, separarea stațiilor, protecția împotriva duplicatelor, confirmările întârziate, validarea coordonatelor, trimiterea numai la confirmare și folosirea busolei fără publicarea poziției proprii. Pentru verificarea formatului rulează `python tool/check_meshtastic_vectors.py` cu biblioteca Python meshtastic 2.7.11. Cele 19 exemple includ trei pachete pentru poziție. Capturile folosesc date simulate.

Pentru o probă fără internet, folosește două stații de test pe același canal. Trimite un text direct, închide conexiunea, apoi verifică istoricul offline. Reconectează-te și verifică absența retransmisiei automate. Trimite un punct de test lipit manual, fără date personale, și verifică afișarea pe al doilea dispozitiv. După reconectare, textul ar trebui să rămână, iar poziția temporară să dispară dacă nu a fost primită din nou.

Versiunea 0.65.2 are codul Android 6502. Este semnată cu o cheie de test. Codul Kotlin, Java și Flutter este recompilat, iar unele resurse și biblioteci precompilate provin din Ripplo 0.64.0. [Detalii despre metoda de compilare](VERSIUNE-0.64.5.md). Nu s-a efectuat o compilare integrală cu Gradle. Instalarea și funcționarea pe telefoane și stații fizice rămân de verificat.
