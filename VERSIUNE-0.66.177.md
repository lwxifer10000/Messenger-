# Messenger 0.66.177

Android ARM64 · 6777 · Test

- Apelurile directe verifică dacă semnalele de prezență și comenzile de oprire aparțin conexiunii WebRTC active. Protecția necesită două telefoane compatibile. Cu versiunile anterioare se păstrează formatul vechi.
- După o citire eșuată în fundal, Nostr poate reîncerca imediat o singură dată la schimbarea rețelei sau revenirea în aplicație.
- O citire Briar reușită nu mai anulează pauza după erori repetate pe Nostr.
- La trecerea între radar și harta Live Location, ultimul punct local se păstrează până la expirarea lui inițială.
- Dacă fluxul GPS continuu nu pornește, harta și radarul reîncearcă după 2, 4, 8, 16 și apoi 30 de secunde.

## Limite

Precizia localizării depinde de telefon și semnal. Continuitatea apelurilor și consumul bateriei necesită verificări pe telefoane reale. Conectarea prin toate tipurile de punți Tor și interoperabilitatea completă cu Briar nu sunt confirmate. Versiunea păstrează statutul de test.
