# Messenger 0.66.99 · Triple Ratchet

Versiune de test pentru Android 12 sau mai nou, ARM64. Cod de versiune 6699. Instalează pachetul semnat peste 0.66.98, cu datele aplicației păstrate. Este recomandată o copie criptată, cu codul de recuperare păstrat separat.

## Cum citești scutul

Ține apăsat pe scutul de lângă nume pentru explicația din aplicație. Apare în lista conversațiilor, în chat și în meniul grupului. Actualizarea păstrează asocierile existente.

| Simbol | Semnificație |
|---|---|
| Scut verde cu bifă | Messenger a observat date SPQR la ultima criptare locală și la ultima decriptare autentificată pentru contact. În grup, această condiție trebuie îndeplinită cu fiecare dintre ceilalți membri. |
| Scut gri cu semnul întrebării | Lipsesc încă observații în unul sau în ambele sensuri, de exemplu după repornirea procesului ori schimbarea sesiunii. |
| Scut portocaliu | Un mesaj recent a fost procesat fără date SPQR în câmpul observat. Acest lucru singur nu demonstrează o pierdere a criptării. |
| Fără scut | Nu există o confirmare locală utilizabilă, de exemplu în lipsa unei sesiuni valide sau dacă există un conflict de identitate. |
| Cheie verde | Confirmă separat utilizarea unei prechei postcuantice de unică folosință la inițierea sesiunii. |

## Cum verifici

Deschide o conversație existentă. Trimite un mesaj și așteaptă un răspuns. Pot contribui și mesajele de control criptate. Scutul se actualizează automat la schimbarea observațiilor. În grup se verifică sesiunile telefonului tău cu membrii, inclusiv cele folosite în chatul individual. Interacțiunile dintre alte persoane rămân private.

## Limite

Libsignal continuă să gestioneze PQXDH și Triple Ratchet. Monitorul citește câmpul pqRatchet după criptare sau decriptare reușită. Indică prezența datelor de protocol în ultimele operații locale. Nu atestă finalizarea unei rotații de chei, primirea mesajului pe celălalt telefon, identitatea persoanei sau protecția apelurilor WebRTC. Datele de stare se păstrează doar în memoria procesului. Verificarea nu trimite cereri prin rețea și nu păstrează texte de mesaje.

Pachetul folosește Dart și modulul propriu Android recompilate și bibliotecile pachetului de test 0.66.98. Testele au folosit identități fictive. Verificarea pe telefoane fizice și reproducerea independentă a întregului APK rămân de făcut.

## SHA-256 APK

    9872d9847b67cb81191f605410bd1059d775c884d06464f66d889a71cdcf33ea  Messenger-v0.66.99-arm64-v8a.apk

## Verificări

Au trecut 1.139 de teste Flutter și 47 de teste JVM. 128 de mesaje între două identități simulate au conținut date SPQR. Am verificat și refuzul unui mesaj modificat, resetarea observațiilor la repornire și starea grupurilor când lipsește o confirmare.

[Chat](https://github.com/lwxifer10000/Messenger-/blob/v0.66.99/docs/TripleRatchet-direct-dark.png) · [Grup](https://github.com/lwxifer10000/Messenger-/blob/v0.66.99/docs/TripleRatchet-group-dark.png) · [Inventar de componente](https://github.com/lwxifer10000/Messenger-/blob/v0.66.99/docs/Messenger-0.66.99.cdx.json)
