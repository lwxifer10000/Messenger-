# Messenger 0.66.144 · Test

Android 12+ · ARM64 · 6744 · cheie de test

- Mesajele deja primite și șterse local nu reapar la recuperarea unei confirmări pierdute. Se păstrează un marcaj local fără conținut.
- Dacă jurnalele SimpleX sunt indisponibile, Messenger încearcă imediat salvarea în istoricul criptat și verifică rezultatul înaintea confirmării.
- O intrare locală cu date nevalide este izolată la recuperare și nu mai blochează ștergerea altui chat.
- Apelurile de grup între versiuni compatibile filtrează loturile media întârziate folosind timpul relativ autentificat.
- La pornirea la rece, Messenger poate revalida identitatea pentru recepția în fundal după o eroare temporară de acces la cheie.
- Bluetooth și Wi-Fi Direct verifică mai rar disponibilitatea când lipsesc permisiunile sau adaptorul este oprit. Verificarea se reia la schimbarea stării radio sau a permisiunilor.
- Dacă treci de la 0.66.133 sau mai vechi, salvează separat conținutul dorit din Secure Vault înainte de actualizare. Începând cu 0.66.134, conținutul vechi rămâne criptat pe dispozitiv, fără acces din aplicație.
