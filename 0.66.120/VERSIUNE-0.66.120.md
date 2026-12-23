# Messenger 0.66.120 · Test

[Versiunea GitHub](https://github.com/lwxifer10000/Messenger-/releases/tag/v0.66.120) · [APK semnat](https://github.com/lwxifer10000/Messenger-/releases/download/v0.66.120/Messenger-v0.66.120-arm64-v8a.apk) · [SHA-256](https://github.com/lwxifer10000/Messenger-/releases/download/v0.66.120/SHA256SUMS-0.66.120.txt)

Android 12 sau mai nou · ARM64 · cod 6720 · cheie de test.

- Dacă toate abonamentele SimpleX ale contactului sunt suspendate, telefonul poate solicita prin legătura locală autorizată mesajul lipsă, inclusiv cu internet activ.
- Recepția prin evenimente se reia automat după o eroare, cu încercări distanțate. Verificarea abonamentelor acordă prioritate mesajelor în așteptare și păstrează rotația pentru restul contactelor.
- Mesajele în pauză, cele cu retrimitere manuală și atașamentele lipsă nu mai accelerează singure verificările periodice.
- În apelurile de grup, pierderea prelungită a unui participant nu mai închide automat apelul pentru ceilalți participanți conectați.
- Actualizare din Setări → Avansate → Actualizări și informații → Verifică acum. Identificatorul Android, baza de date și protocoalele rămân neschimbate.
- Rămâne o versiune de test. Scenariile de avarie au fost testate cu transporturi simulate. Consumul efectiv al bateriei și apelurile pe rețele mobile necesită telefoane reale. Testarea pe dispozitive fizice, cu TalkBack și la 60–120 Hz rămâne necesară.

Pentru trecerea de la 0.66.115 sau mai vechi, consultă și [avertismentul despre Decoy PIN din 0.66.116](https://github.com/lwxifer10000/Messenger-/releases/tag/v0.66.116) înainte de actualizare.
