# Messenger 0.66.29 · Schimbarea conexiunii în timpul trimiterii

[APK Android de test](https://raw.githubusercontent.com/lwxifer10000/Messenger-/downloads/0.66.29/Messenger-v0.66.29.apk) · [Sume SHA-256](https://raw.githubusercontent.com/lwxifer10000/Messenger-/downloads/0.66.29/SHA256SUMS-0.66.29.txt) · [Cod sursă](https://github.com/lwxifer10000/Messenger-/tree/v0.66.29)

## Ce se întâmplă cu un text în curs de trimitere

| Situație | Comportament |
| --- | --- |
| Wi-Fi dispare | Messenger poate continua pe Bluetooth dacă există deja o legătură funcțională cu același telefon. Dacă Wi-Fi rămâne conectat fără să răspundă, aplicația verifică și traficul primit. |
| Wi-Fi revine | Dacă Bluetooth funcționează încă, aplicația așteaptă cel puțin 5 secunde și date noi pe legătura mai rapidă. O diferență de viteză de cel mult 25% nu declanșează singură schimbarea. |
| Telefonul destinatarului reapare în apropiere în timp ce aștepți confirmarea prin Meshtastic | Messenger poate reîncerca prin Wi-Fi sau Bluetooth cu un identificator nou pentru transmisie. Păstrează identificatorul mesajului din conversație. Un alt telefon apărut în apropiere nu întrerupe încercarea radio. |
| Dispare ultima legătură directă în timpul unei reîncercări | Dacă lipsește și o rută online, Messenger poate încerca prin stația conectată un singur text eligibil din coadă, după o perioadă de așteptare. Contactul trebuie să fie acceptat, cu profil confirmat și activitate LoRa în ultimele 30 de minute. |
| Un releu configurat se reconectează | Dacă destinatarul este online, releul poate prelua un text. O miniatură mesh aflată în curs de trimitere rămâne pe stație. |
| Ai activat „Doar LoRa” | Revenirea Wi-Fi sau Bluetooth nu redirecționează textul în afara stației. |
| Nu există nicio rută disponibilă | Mesajul rămâne în „Mesaje în așteptare”. Messenger respectă pauza manuală și nu trimite automat SMS. |

Android verifică periodic legăturile. Un interval fără date de peste 12 secunde pe Wi-Fi sau peste 22 de secunde pe Bluetooth LE poate face ca aplicația să prefere o altă conexiune. Bluetooth LE este verificat la 15 secunde. Duratele sunt praguri interne, iar timpul efectiv depinde și de Android și de dispozitive.

## Confirmări și limite

- Dacă un nod refuză un pachet înainte să îl pună în coadă, Messenger poate încerca alte căi locale permise. Un pachet trimis explicit către un anumit nod rămâne restricționat la acel nod.
- Aplicația urmărește separat răspunsurile nodurilor folosite. Două erori de la același nod nu anulează o altă cale. O confirmare târzie pentru încercarea veche nu confirmă noua transmisie.
- Trecerea pe o legătură directă nu poate retrage un pachet deja transmis de stație. Destinatarul poate primi date pe ambele căi. Messenger folosește identificatorul mesajului pentru a evita afișarea unei copii.
- Limita LoRa rămâne de 3.600 de octeți pentru întregul pachet criptat, inclusiv antetul. Retrimiterea automată prin stație exclude atașamentele și miniaturile mesh. Fișierele folosesc [reluarea locală a transferurilor](VERSIUNE-0.66.27.md).
- Versiunea nu mută apeluri active pe Meshtastic și nu activează relee de internet. [Releele configurate de utilizator](VERSIUNE-0.66.1.md) rămân opționale.

## Verificări automate

Au trecut 820 de teste Flutter și 177 de teste JVM. Analiza Dart nu a găsit probleme. Am verificat semnătura și pachetul pentru armeabi-v7a, arm64-v8a și x86_64.

În simularea de rutare între trei noduri, fiecare dintre cele 1.000 de pachete a fost acceptat o singură dată la destinație și a produs o singură confirmare finală. Am alternat ruta directă, refuzul unui pachet înainte de trimitere, trecerea printr-un intermediar și pierderea rutei învățate. Pachetele locale au rămas în afara stației radio.

Testele separate pentru Messenger acoperă trecerea de la radio la Bluetooth, Wi-Fi Direct sau un releu configurat, mesajele în pauză, confirmările întârziate și păstrarea unei miniaturi pe radio când revine internetul. Comportamentul pe telefoane și stații Meshtastic fizice rămâne de verificat.

## Cum poți verifica pe două telefoane

1. Deschide o conversație între două contacte acceptate. Verifică dacă sunt disponibile simultan Wi-Fi și Bluetooth. Trimite un text și oprește Wi-Fi înainte de confirmare. Verifică mesajul la destinație și eticheta rutei în chat.
2. Restabilește Wi-Fi și lasă ambele telefoane conectate. Trimite un alt mesaj. Verifică dacă o scurtă întrerupere a Wi-Fi provoacă schimbări repetate.
3. Cu două stații Meshtastic configurate, trimite un text scurt prin radio. Restabilește legătura directă înainte să sosească răspunsul. Verifică dacă textul apare o singură dată în conversația destinatarului. Repetă cu „Doar LoRa” activat.
4. Pune un text în pauză, apoi deconectează și reconectează stația. Verifică dacă pauza se păstrează.

## Instalare

APK-ul Android are codul 6629 și aceeași cheie de test ca 0.66.28. Fă o copie de siguranță înainte de actualizare. Dezinstalarea șterge datele locale.

Actualizarea nu adaugă permisiuni sau servicii Google. Codul Kotlin, Java și Flutter este recompilat. Pachetul păstrează resurse și biblioteci precompilate din Ripplo 0.64.0. Compilarea integrală prin Gradle rămâne de verificat. Vezi [metoda de compilare](https://github.com/lwxifer10000/Messenger-/blob/v0.66.29/VERSIUNE-0.64.5.md).
