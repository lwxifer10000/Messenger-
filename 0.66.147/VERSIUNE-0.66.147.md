# Messenger 0.66.147 · Test

Android 12+ · ARM64 · 6747 · cheie de test

- Când Messenger reia o ștergere întreruptă, conversația rămâne în listă dacă a primit între timp mesaje noi.
- Mesajele în curs de ștergere sunt excluse și din rezultatele căutării, inclusiv în conversația deja deschisă.
- Recepția prin SimpleX verifică și celelalte copii locale când citirea unei înregistrări eșuează. Confirmările se trimit după salvare.
- La revenirea conexiunii în apelurile locale de grup, Messenger acordă timp suplimentar pentru reconfirmarea autentificată a participanților.
- În timpul unei erori de stocare, Messenger comprimă local mesajele mari din memoria temporară când este util. Rezerva suplimentară ajută semnalizarea apelurilor. Recepția se poate opri temporar la saturarea memoriei.
- La schimbarea stării Bluetooth sau Wi-Fi Direct, Messenger evită încercările imediate de pornire dacă lipsesc permisiunile.
- Dacă treci de la 0.66.133 sau mai vechi, salvează separat conținutul dorit din Secure Vault înainte de actualizare. Începând cu 0.66.134, conținutul vechi rămâne criptat pe dispozitiv, fără acces din aplicație.
