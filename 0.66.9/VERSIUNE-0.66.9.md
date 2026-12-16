# Messenger 0.66.9 · Setări LoRa și Meshtastic

[APK Android de test](https://raw.githubusercontent.com/lwxifer10000/Messenger-/downloads/0.66.9/Messenger-v0.66.9.apk) · [Sume SHA-256](https://raw.githubusercontent.com/lwxifer10000/Messenger-/downloads/0.66.9/SHA256SUMS-0.66.9.txt) · [Cod sursă](https://github.com/lwxifer10000/Messenger-/tree/v0.66.9)

## Ce s-a schimbat

În **Setări → LoRa**, apasă oriunde pe un rând pentru a deschide harta și telemetria, conexiunea cu stația, alertele Meshtastic sau istoricul radio. Fiecare rând are pictograma în stânga și o săgeată în dreapta. Un singur chenar rotunjit încadrează lista.

Când stația este conectată, găsești aici și chatul, canalele și nodurile Meshtastic. În timpul reconectării, „Deconectează” apare o singură dată.

Am mutat **Diagnosticare conexiuni** la finalul secțiunii Rețea. Lista din Setări se derulează între bara de stare și meniul de jos, astfel încât ora și butoanele de navigare să nu acopere textul.

## Capturi din testele de interfață

<p>
<img src="https://raw.githubusercontent.com/lwxifer10000/Messenger-/v0.66.9/test/goldens/settings-radio-dark.png" width="270" alt="LoRa în română, tema întunecată">
<img src="https://raw.githubusercontent.com/lwxifer10000/Messenger-/v0.66.9/test/goldens/settings-radio-connected-light.png" width="270" alt="Meshtastic conectat în română, tema luminoasă">
<img src="https://raw.githubusercontent.com/lwxifer10000/Messenger-/v0.66.9/test/goldens/settings-radio-english-dark.png" width="270" alt="LoRa în engleză, tema întunecată">
</p>

Testele Flutter folosesc stări simulate ale stației. Au fost verificate alinierea rândurilor și deschiderea celor patru ecrane LoRa. Verificarea pe un telefon cu o stație Meshtastic reală rămâne de făcut.

## Instalare și limite

APK-ul Android are codul 6609 și folosește aceeași cheie de test ca 0.66.8. Instalează actualizarea peste versiunea anterioară. Dezinstalarea șterge datele locale ale aplicației, inclusiv istoricul MMS.

Această actualizare nu adaugă permisiuni. MMS rămâne experimental și poate fi taxat de operator. RCS nu este disponibil.

Codul Kotlin, Java și Flutter este recompilat. Pachetul păstrează resurse și biblioteci precompilate din Ripplo 0.64.0. Compilarea integrală prin Gradle rămâne de verificat. Vezi [metoda de compilare](https://github.com/lwxifer10000/Messenger-/blob/v0.66.9/VERSIUNE-0.64.5.md).
