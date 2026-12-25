# Messenger 0.66.158

Android ARM64 · 6758 · Test

- Jurnalul Android păstrează pachetele de mesaje și control al transferurilor până la confirmarea procesării sau predarea către o înregistrare persistentă. După repornire, pachetele neconfirmate pot fi reluate cu expeditorul original.
- La erori repetate de salvare, aplicația poate relua încă o dată operația fără redeschiderea conversației. Numărul încercărilor automate este limitat.
- În apelurile de grup, recepția audio pe legătura locală se confirmă separat de video. Dacă lipsesc confirmările, aplicația poate folosi și conexiunea WebRTC de rezervă autorizată pentru acel participant.
- Apelurile individuale iau în calcul rapoartele audio rare și pot asocia raportul prin identificatorul fluxului local. Lipsa completă a rapoartelor nu declanșează singură reconectarea.
- Când GPS-ul nu oferă o poziție, intervalul dintre citiri crește treptat până la 10 secunde. După revenirea poziției, ritmul obișnuit se restabilește.

## Limite

Actualizați ambele telefoane pentru confirmări audio. Dispozitivele mai vechi pot determina trafic suplimentar pe ruta de rezervă. Legăturile directe pot dezvălui adresa IP. Testele au folosit WebRTC local și degradarea simulată a conexiunii. Pot apărea pauze la schimbarea rețelei. Instalarea, comportamentul în Doze și consumul bateriei necesită verificări pe telefoane fizice.
