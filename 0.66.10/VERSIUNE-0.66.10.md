# Messenger 0.66.10 · Meshtastic

[APK Android de test](https://raw.githubusercontent.com/lwxifer10000/Messenger-/downloads/0.66.10/Messenger-v0.66.10.apk) · [Sume SHA-256](https://raw.githubusercontent.com/lwxifer10000/Messenger-/downloads/0.66.10/SHA256SUMS-0.66.10.txt) · [Cod sursă](https://github.com/lwxifer10000/Messenger-/tree/v0.66.10)

## Alegerea stației

În **Setări → LoRa → Configurează stația**, fiecare rând afișează numele și tipul de conexiune. Dacă tocmai ai pornit stația, apasă **Reîmprospătează**. Poți relua căutarea din același panou chiar dacă prima listă a fost goală. Pentru a te conecta, apasă pe rândul stației pe care o recunoști. Selectează doar dispozitive USB cu firmware Meshtastic.

<p>
<img src="https://raw.githubusercontent.com/lwxifer10000/Messenger-/v0.66.10/test/goldens/meshtastic-setup-dark.png" width="270" alt="Lista stațiilor în tema întunecată">
<img src="https://raw.githubusercontent.com/lwxifer10000/Messenger-/v0.66.10/test/goldens/meshtastic-setup-light.png" width="270" alt="Lista stațiilor în tema luminoasă">
</p>

## Chat și canale

În **Chat Meshtastic**, bifa indică selecția curentă. Canalele scurte încap pe același rând. Apasă pe destinatar pentru a alege un nod sau selectează o conversație recentă. Verifică destinatarul înainte de trimitere. Mesajele către întregul canal sunt vizibile membrilor acestuia.

În **Canale Meshtastic**, săgeata indică un canal editabil. Avertismentul portocaliu apare când stația poate transmite mesajele prin MQTT pe internet. Verifică modificările înainte de a apăsa **Salvează**.

<p>
<img src="https://raw.githubusercontent.com/lwxifer10000/Messenger-/v0.66.10/test/goldens/meshtastic-chat-dark.png" width="270" alt="Alegerea canalului și a destinatarului">
<img src="https://raw.githubusercontent.com/lwxifer10000/Messenger-/v0.66.10/test/goldens/meshtastic-channel-list-dark.png" width="270" alt="Canal principal și canal secundar editabil">
</p>

## Alerte, conexiune și istoric

- **Alerte Meshtastic** grupează comutatoarele pentru mesaje, canale, fotografii și ore de liniște. Poți deschide separat setările de notificări Android.
- **Conexiunea cu stația** afișează ultima problemă separat de statistici.
- **Noduri Meshtastic** afișează datele stației deasupra listei filtrabile. Apasă pe un nod pentru a-i copia identificatorul.
- În **Istoric radio**, comanda de ștergere apare în roșu și cere confirmare. Poți consulta istoricul local și cu stația oprită.

<p>
<img src="https://raw.githubusercontent.com/lwxifer10000/Messenger-/v0.66.10/test/goldens/meshtastic-alerts-dark.png" width="270" alt="Alerte și ore de liniște">
<img src="https://raw.githubusercontent.com/lwxifer10000/Messenger-/v0.66.10/test/goldens/meshtastic-power-dark.png" width="270" alt="Reconectare după o întrerupere">
<img src="https://raw.githubusercontent.com/lwxifer10000/Messenger-/v0.66.10/test/goldens/meshtastic-history-dark.png" width="270" alt="Istoricul unei stații">
</p>

## Instalare și limite

Capturile provin din testele Flutter cu date simulate. Testele acoperă alegerea stației, reîmprospătarea listei și chatul în română și engleză la 320 dp, cu text mărit la 140%. Instalarea pe telefon și comunicarea cu o stație fizică rămân de verificat.

APK-ul Android are codul 6610 și aceeași cheie de test ca 0.66.9. Fă o copie de siguranță și instalează actualizarea peste versiunea anterioară. Dezinstalarea șterge datele locale, inclusiv istoricul MMS. MMS rămâne experimental și poate fi taxat de operator. RCS nu este disponibil.

Actualizarea nu adaugă permisiuni sau servicii Google. Codul Kotlin, Java și Flutter este recompilat. Pachetul păstrează resurse și biblioteci precompilate din Ripplo 0.64.0. Compilarea integrală prin Gradle rămâne de verificat. Vezi [metoda de compilare](https://github.com/lwxifer10000/Messenger-/blob/v0.66.10/VERSIUNE-0.64.5.md).
