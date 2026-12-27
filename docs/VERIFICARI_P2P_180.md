# Messenger 0.66.180 · Probe P2P pe dispozitive fizice

**Stare inițială — neexecutat.** Acest document descrie probele. Nu certifică livrarea.

## Pregătire

- Două telefoane Android 12 sau mai noi, cu același APK de test semnat și instalat. Notează amprenta SHA-256 a APK-ului folosit și versiunea Android. Numărul 0.66.180 singur nu identifică modificările locale.
- Verifică prin `adb devices -l` că ambele sunt autorizate. Pentru fiecare telefon rulează `python3 tool/android_observation.py --serial "$SERIAL"` pentru versiune, reporniri și starea de repaus. Aceste date singure nu identifică transportul.
- Folosește două identități de test și verifică reciproc contactele. Acordă permisiunile de proximitate, inclusiv accesul la rețeaua locală pe Android 17. Nu copia în raport adrese IP, invitații, chei sau numere de serie.
- Pentru TCP, în „P2P direct”, folosește „Alege adresa și copiază invitația” pe un telefon și „Conectează direct” pe celălalt în cel mult cinci minute. Stabilește separat sesiunile necesare. Verifică interfața ambelor capete. Dacă adresa nu este accesibilă direct, consemnează indisponibilitatea, inclusiv posibile restricții CGNAT.
- Pentru LoRa folosește două stații Meshtastic autorizate, pe un canal de test comun cu parametri radio compatibili și fără punte MQTT. Preferă USB pentru a izola legătura radio. Dacă stațiile folosesc BLE, păstrează Bluetooth activ și îndepărtează telefoanele până dispare legătura directă între ele. Nu activa modul exclusiv radio pentru proba de comutare automată.

## Probe

Trimite texte scurte cu identificatori unici în ambele direcții. Examinează detaliile fiecărui mesaj și verifică recepția efectivă pe celălalt telefon. Repetă cu ecranul receptorului stins. Nu considera acceptarea de către stație o confirmare de la destinatar.

| Probă | Condiții și acțiune | Criteriu de trecere |
|---|---|---|
| W | Wi-Fi accesibil, cu rute alternative disponibile | Detaliile indică Wi-Fi local sau P2P Wi-Fi. |
| M | Întrerupe Wi-Fi după stabilirea unei sesiuni celulare accesibile, cu Bluetooth disponibil | P2P prin date mobile preia mesajul. Repetă pe 4G și 5G când sunt disponibile. |
| B | Oprește rutele IP, păstrează Bluetooth între telefoane și stațiile disponibile | Mesajul ajunge prin Bluetooth direct. |
| L | Elimină și legătura Bluetooth între telefoane, fără a deconecta stațiile | Detaliile indică Meshtastic, traficul radio este observat la ambele stații și textul apare o singură dată. |
| Q | Fără rute, trimite un text, repornește expeditorul și deblochează-l | Mesajul rămâne în așteptare și ajunge o singură dată după restabilirea unei rute. |
| R | În timpul așteptării unei confirmări LoRa, restabilește mai întâi o legătură cu un alt contact, apoi cu destinatarul | Doar conexiunea cu destinatarul poate prelua mesajul. O confirmare radio întârziată nu produce dubluri. |
| G | Creează un grup de test și întrerupe Wi-Fi în timpul trimiterii listei inițiale | Membrii primesc lista și primul mesaj prin rutele disponibile, o singură dată. |

## Înregistrare

| Probă și sens | Rută observată | Timp până la recepție | Confirmare | Număr de copii după reconectare | Rezultat |
|---|---|---|---|---|---|
| — | — | — | — | — | Neexecutat |

Notează separat o rută indisponibilă, o probă blocată și un defect reprodus. Dacă lipsește dovada rutei, marchează transportul drept neconfirmat.
