# Messenger 0.66.51 · Apeluri HD între date mobile și Wi-Fi

[Descarcă APK-ul de test](https://raw.githubusercontent.com/lwxifer10000/Messenger-/downloads/0.66.51/Messenger-v0.66.51.apk) · [SHA-256](https://raw.githubusercontent.com/lwxifer10000/Messenger-/downloads/0.66.51/SHA256SUMS-0.66.51.txt) · [Surse](https://github.com/lwxifer10000/Messenger-/tree/v0.66.51) · [Audit](AUDIT-0.66.51.md)

Fă o copie de siguranță înainte de instalare. Actualizați ambele telefoane. Integrarea SimpleX pentru Android necesită ARM64.

## Imagine mai fluidă pe date mobile

Într-un apel prin MQTT, timpul de răspuns include și drumul prin releu. Înainte, peste 120 ms dus-întors, Messenger bloca trecerea la HD chiar și pe o conexiune rapidă. Acum aplicația urmărește cum evoluează întârzierea în timpul transmisiei. Dacă rămâne stabilă, Messenger crește treptat rezoluția și ritmul imaginii. Când se acumulează întârzieri sau se pierd pachete, vocea are prioritate.

Păstrează modul **Automat**. Lasă câteva secunde pentru adaptare după pornirea camerei sau schimbarea rețelei. Apasă pe durata apelului pentru a vedea ruta, numărul de cadre pe secundă și timpul dus-întors.

| Rută | Calitate maximă în condiții bune |
|---|---|
| MQTT, cu un releu comun TLS | 720p și 20 fps |
| SimpleX pentru invitație, WebRTC pentru transmisie | 720p și aproximativ 24 fps |
| Voce pe ambele rute | Opus mono, 48 kHz, țintă de 48 kbps |

Pe o rețea aglomerată pot apărea sacadări. La calitate ridicată, cu ambele camere active, traficul video pe fiecare telefon poate depăși 100 MB pe minut. Pentru consum redus, activați amândoi modul **Economic**.

## Cameră și fereastra flotantă

Corecția de 180° este permanent activă pentru ambele camere și se aplică imaginii proprii și celei transmise. Am eliminat butonul de rotație. Oglindirea previzualizării frontale rămâne separată.

1. În timpul unui apel video, mergi la ecranul principal sau apasă butonul de minimizare din apel. Pe telefoanele compatibile, dacă ai permis modul Imagine în imagine, Android afișează fereastra flotantă și îi alege poziția. O poți muta prin glisare.
2. Închide fereastra cu **×** pentru a păstra apelul audio. Camera locală se oprește. Cu ambele telefoane actualizate, celălalt telefon primește o cerere de suspendare a transmisiei video. Microfonul își păstrează starea anterioară.
3. Revino în Messenger pentru a vedea din nou imaginea interlocutorului dacă acesta are camera activă. Camera ta rămâne oprită până când o pornești manual.
4. Pentru a încheia apelul, folosește **butonul roșu** sau acțiunea din notificarea de apel.

Poziția ferestrei, gestionarea aplicațiilor în fundal și disponibilitatea comenzilor diferă între telefoane. [Rezultatele testelor și limitele verificării](AUDIT-0.66.51.md)
