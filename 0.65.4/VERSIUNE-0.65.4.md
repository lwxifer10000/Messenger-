# Messenger 0.65.4 pentru Android

[Descarcă versiunea de test](https://raw.githubusercontent.com/lwxifer10000/Messenger-/downloads/0.65.4/Messenger-v0.65.4.apk) · [Conectarea stației](VERSIUNE-0.65.0.md) · [Diagnosticare](VERSIUNE-0.65.3.md) · [Istoric și trimiterea locației](VERSIUNE-0.65.2.md)

Înainte de actualizare, salvează conversațiile Messenger și codul de recuperare. Istoricul radio local rămâne separat de această copie. Dacă Android refuză actualizarea, păstrează instalarea existentă până când verifici datele.

## Hartă offline

Deschide **Setări → LoRa → Hartă și telemetrie**. Harta de bază este inclusă în aplicație și se poate deschide fără internet, fără stație și fără permisiune GPS. Când nu există puncte de afișat, harta pornește din România.

<p>
<img src="test/goldens/meshtastic-atlas-dark.png" width="285" alt="Hartă offline în zona Brașov, cu patru poziții simulate">
<img src="test/goldens/meshtastic-metrics-dark.png" width="285" alt="Grafice RSSI și SNR cu valori simulate">
</p>

1. Pentru pozițiile nodurilor, alege manual propria stație în **Configurează stația**. Conectarea automată sau printr-o asociere aproximativă de nume nu deblochează coordonatele. Nu este necesar ca telefonul tău să aibă GPS activ ca să vezi punctele raportate.
2. Atinge un punct sau caută nodul după nume ori ID în lista de sub hartă. Dacă două noduri se suprapun, folosește lista. Poți mări și deplasa harta. Pictograma de sub comenzile de zoom readuce punctele în cadru.
3. Albastrul indică nodul selectat. Celelalte noduri cu poziție recentă apar cu verde. Portocaliul indică o poziție mai veche de două ore sau fără dată. Verifică ora și avertismentul din fișa nodului selectat. Un nod fără poziție rămâne accesibil în listă și la telemetrie.
4. Apasă **GPS-ul meu** pentru o singură localizare. Distanța în linie dreaptă și azimutul geografic se calculează pe telefon. **Radar și busolă** deschide punctele din acel moment și poate reutiliza localizarea deja obținută. Dacă telefonul nu oferă orientarea, nordul rămâne sus. Pentru o poziție nouă, actualizează GPS-ul la cerere.
5. Pentru un traseu propriu, folosește **Încarcă un traseu GeoJSON** de sub listă. Alege un fișier local WGS84 cu perechi longitudine, latitudine. Sunt acceptate LineString, MultiLineString și contururi Polygon, individual sau în Feature și FeatureCollection. Limitele sunt 2 MiB, 2.000 de linii și 50.000 de puncte. Traseul este suprapus temporar. Îl poți elimina din panou și dispare la închiderea hărții. Aplicația ignoră proprietățile și linkurile din fișier.

**Harta este orientativă.** Conține repere geografice mondiale, localități și drumuri principale în zona României. Nu calculează rute. Mărirea nu adaugă străzi, poteci sau precizie. Scara este aproximativă la latitudinea centrului hărții. Proiecția Web Mercator limitează reprezentarea în zonele polare. Datele sunt generalizate din [Natural Earth și GeoNames](assets/maps/README.md), cu 25.535 de localități în total. Localitățile din România sunt adaptate din © GeoNames, [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/).

## Confidențialitate și precizie

Panoul citește datele disponibile la stație și pachetele primite. Nu cere poziții altor noduri, nu modifică stația și nu transmite automat localizarea telefonului. Trimiterea se face separat din chat, cu confirmare. Harta nu folosește Google Maps sau servicii de hărți online. Deschiderea unei aplicații externe din busolă îi poate transmite coordonatele punctului.

Harta reunește cele mai recente poziții cunoscute din lista stației și din pachetele de poziție primite pe canalele active, inclusiv cele adresate direct stației. Nu este limitată la conversația deschisă. Sunt ignorate înregistrările marcate ca sosite prin MQTT și pachetele de poziție adresate altor noduri. Nu afișa ecranul altor persoane dacă punctele sunt private.

Ora raportată poate fi incorectă. Dacă lipsește ora dintr-un pachet primit, se folosește ora recepției. Pentru o poziție fără oră în lista stației apare un avertisment. Coordonatele pot fi rotunjite, vechi sau introduse manual. Punctele nu dovedesc identitatea ori prezența actuală a persoanelor.

## Telemetrie

Alege un nod și deschide **Telemetrie**. Graficele afișează până la 32 de măsurători pe nod pentru sesiunea curentă, în ordinea recepției. Distanța dintre puncte nu reprezintă un interval de timp fix. Pachetele repetate cu același ID nenul din această fereastră nu adaugă puncte. Lipsa unei valori întrerupe linia acelui indicator.

- **RSSI** arată puterea semnalului recepționat în dBm. De exemplu, −85 dBm reprezintă un semnal mai puternic decât −100 dBm.
- **SNR** arată raportul semnal-zgomot în dB. La pachetele retransmise, măsurătorile pot descrie doar ultimul salt până la stația ta.
- **Dispozitiv** include bateria sau alimentarea externă, tensiunea, utilizarea canalului, timpul de emisie și durata de funcționare, în funcție de ce raportează stația.
- **Mediu** afișează temperatura, umiditatea și presiunea dacă nodul transmite date compatibile de la senzori.

Pozițiile și seriile de semnal ale hărții se păstrează în memorie, în limita a 512 noduri. La deconectare, panoul elimină nodurile. Stația poate furniza din nou poziții memorate la următoarea conectare. Mesajele radio au propriile reguli de [stocare locală](VERSIUNE-0.65.2.md).

## Verificări și limite

Testele folosesc noduri simulate, inclusiv pentru capturi. Au fost verificate decodarea pozițiilor, protecția împotriva afișării datelor prin conectare automată, măsurătorile lipsă, deduplicarea, traseele locale, trecerea la busolă și eliminarea punctelor la deconectare. Pentru o probă pe teren, oprește datele mobile și Wi-Fi, conectează stația prin Bluetooth sau USB și compară un punct cunoscut și semnalul cu datele stației. Verifică și încărcarea unui traseu din memoria telefonului.

Codul Android este 6504. APK-ul folosește o cheie de test. Codul Kotlin, Java și Flutter este recompilat, iar unele resurse și biblioteci precompilate provin din Ripplo 0.64.0. [Detalii despre compilare](VERSIUNE-0.64.5.md). Compilarea integrală prin Gradle și verificările pe telefoane și stații fizice rămân de făcut.
