# Messenger 0.66.24 · Bluetooth și reconectare Meshtastic

[APK Android de test](https://raw.githubusercontent.com/lwxifer10000/Messenger-/downloads/0.66.24/Messenger-v0.66.24.apk) · [Sume SHA-256](https://raw.githubusercontent.com/lwxifer10000/Messenger-/downloads/0.66.24/SHA256SUMS-0.66.24.txt) · [Cod sursă](https://github.com/lwxifer10000/Messenger-/tree/v0.66.24)

## Reconectarea la stație

În 0.66.23, dacă Bluetooth rămânea oprit suficient de mult, Messenger putea ajunge la o așteptare de cinci minute chiar și după reactivarea lui, dacă prima încercare nu găsea stația.

Acum Messenger separă perioadele în care Bluetooth este oprit sau permisiunea lipsește de încercările de conectare la stație. Când telefonul permite din nou accesul, Messenger poate porni o căutare la următoarea verificare. Dacă stația lipsește, timpul minim până la următoarea încercare revine la 15, 45 sau 90 de secunde, în funcție de [profilul de consum](VERSIUNE-0.65.8.md). O pauză de 30 de minute aleasă manual rămâne activă.

În timpul inițializării, citirii și scrierii, Messenger verifică tipul fiecărui răspuns Bluetooth. De exemplu, o notificare despre dimensiunea pachetului nu mai poate confirma o scriere către stație. Deconectarea eliberează operația care așteaptă un răspuns. După expirarea timpului de așteptare, sesiunea Bluetooth veche nu mai acceptă confirmări.

## Căutarea telefoanelor prin Bluetooth

Scanarea rămâne activă între reporniri. Înainte, după ce un telefon dispărea din apropiere, ultima detectare putea provoca reporniri repetate la fiecare 25 de secunde. Acum fiecare repornire începe un nou interval de observare. Schimbarea orei telefonului nu modifică acest interval.

Am simulat cinci minute cu o singură detectare la secunda 1 și o verificare la fiecare 5 secunde. Am numărat doar repornirile cauzate de inactivitate. Căutările manuale, reconectările și probele periodice suplimentare ale serviciului pot schimba numărul total.

| Scenariu | Reporniri din cauza inactivității |
| --- | ---: |
| 0.66.23 | 11 |
| 0.66.24, normal | 6 |
| 0.66.24, mod echilibrat pe baterie cu ecranul stins | 3 |
| 0.66.24, mod economic | 1 |

La erori repetate de scanare, intervalul crește de la 8 la 16, 32 și apoi 60 de secunde. Dacă Android semnalează că scanările sunt prea frecvente, aplicația așteaptă cel puțin 30 de secunde. Când oprești transportul Bluetooth, Messenger anulează repornirile programate și ignoră rezultatele scanărilor vechi.

## Verificări

Au trecut 789 de teste Flutter și 147 de teste JVM, inclusiv 13 teste noi pentru scanare, reconectare și răspunsurile Bluetooth. Două dintre ele au reprodus întârzierea după revenirea Bluetooth pe versiunea 0.66.23.

### Ce rămâne de verificat pe dispozitive

- Oprește Bluetooth în timp ce stația este conectată, apoi reactivează-l. Verifică numele stației, canalul și contorul de reconectări din **Setări → LoRa → Conexiunea cu stația**.
- Pune căutarea pe pauză și schimbă profilul de consum. Verifică dacă pauza se păstrează până când alegi **Reia acum** sau expiră timpul.
- Pe două telefoane, fără internet, verifică redescoperirea contactului și livrarea după ieșirea din raza Bluetooth și revenire. Compară consumul în aceleași condiții, cu ecranul stins.

Simulările nu măsoară autonomia bateriei. Timpii reali depind de telefon, de restricțiile Android și de stație. Versiunea păstrează canalele și regulile de trimitere prin Meshtastic.

## Instalare

APK-ul Android are codul 6624 și aceeași cheie de test ca 0.66.23. Fă o copie de siguranță înainte de actualizare. Dezinstalarea șterge datele locale.

Actualizarea nu adaugă permisiuni sau servicii Google. Codul Kotlin, Java și Flutter este recompilat. Pachetul păstrează resurse și biblioteci precompilate din Ripplo 0.64.0. Compilarea integrală prin Gradle rămâne de verificat. Vezi [metoda de compilare](https://github.com/lwxifer10000/Messenger-/blob/v0.66.24/VERSIUNE-0.64.5.md).
