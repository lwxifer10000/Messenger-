# Messenger 0.66.174

Android ARM64 · 6774 · Test

- Apelurile directe confirmă semnalizarea WebRTC numai după acceptarea de către Android, inclusiv la retransmitere.
- Rezerva Nostr citește până la cinci loturi consecutive de câte opt mesaje. Citirea se oprește dacă nu mai face progres.
- Radarul elimină distanța și direcția când poziția proprie expiră.
- Harta live poate continua să primească poziții aproximative prin furnizorii disponibili în Android.
- În timpul partajării live, radarul și harta vizibile solicită local poziția la o secundă, fără să mărească frecvența trimiterilor către contact.
- Atlasul evită redesenarea la aceeași poziție și același zoom când conținutul rămâne identic.
- Gestionarea zonei stradale este în Setări → Sistem → Hartă stradală offline. Descărcarea verifică din nou permisiunea înainte de a trimite cererea către OpenFreeMap.

## Limite

Precizia și viteza localizării depind de telefon și semnal. Atlasul păstrează o singură zonă detaliată criptată. Detaliile disponibile variază în funcție de acoperirea OpenStreetMap. Conectarea prin toate tipurile de punți Tor și interoperabilitatea completă cu Briar nu sunt confirmate. Versiunea păstrează statutul de test.
