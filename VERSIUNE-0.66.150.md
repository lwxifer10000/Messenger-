# Messenger 0.66.150 · Test

Android 12+ · ARM64 · 6750 · cheie de test

- La revenirea online, ofertele de apel așteaptă verificarea anulărilor din paginile următoare ale aceleiași cozi. O schimbare de rețea poate relua verificarea.
- Dacă istoricul și jurnalul nu pot fi scrise, Messenger caută semnalizarea recentă într-o fereastră limitată fără să confirme mesajele nesalvate. Cozile extreme pot întârzia în continuare apelurile.
- Recuperarea SimpleX folosește paginarea înainte după primul cursor valid. Prima căutare lentă își poate continua parcurgerea la următorul ciclu.
- Dacă pornirea Flutter eșuează repetat, serviciul Android încă activ reîncearcă la cinci minute cât timp recepția în fundal este autorizată. Android poate amâna execuția.
