# Messenger 0.66.146 · Test

Android 12+ · ARM64 · 6746 · cheie de test

- La reluarea ștergerii unei conversații, Messenger păstrează mesajele noi sosite în jurnal după începerea operației.
- Dacă ștergerea eșuează repetat la pornire, aplicația ascunde rândurile vizate și reîncearcă operația la intervale crescătoare.
- Recuperarea mesajelor SimpleX verifică și copia de rezervă când înregistrarea principală este invalidă și nu poate fi rescrisă.
- Rezerva temporară pentru mesajele nesalvate folosește mai puțină memorie și lasă loc semnalizării apelurilor după o rafală de mesaje mari. În cazul unei avarii prelungite de stocare, recepția se poate opri la atingerea limitei.
- La întârzieri mari în apelurile locale de grup, participanții au timp suplimentar pentru reconfirmarea autentificată a prezenței.
- Evenimentele repetate de activare Bluetooth și Wi-Fi Direct nu mai declanșează verificări imediate pentru fiecare anunț identic.
- Dacă treci de la 0.66.133 sau mai vechi, salvează separat conținutul dorit din Secure Vault înainte de actualizare. Începând cu 0.66.134, conținutul vechi rămâne criptat pe dispozitiv, fără acces din aplicație.
