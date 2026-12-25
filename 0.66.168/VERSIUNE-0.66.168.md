# Messenger 0.66.168

Android ARM64 · 6768 · Test

- Serviciul Android așteaptă confirmarea inițializării Messenger și poate relua pornirea în fundal dacă profilul este autorizat.
- Citirea unei arhive criptate folosește un fir separat de procesarea Signal. Dacă închiderea profilului eșuează, importul este abandonat înaintea unei noi încercări de închidere și recuperare.
- La prima accesare a stocării după repornire, Messenger curăță baza temporară a unui import întrerupt.
- Apelurile audio și video de grup rezervă timp pentru retransmiterea sunetului pe ruta alternativă.
- Live Location reduce solicitările GPS după eșecuri repetate pe rute lente. Mesajele mesh nu mai țin procesorul activ pentru o trimitere refuzată de toate legăturile.
- Cu backupul activat și dosarul ales, Android poate verifica în fundal dacă este necesară o copie criptată. Verificarea la revenirea în aplicație rămâne activă. Copiile automate sunt limitate la una pe zi.

## Limite

Android decide ora de execuție în funcție de baterie, spațiu, permisiuni și restricții de fundal. Păstrează separat codul de 30 de cifre și verifică data ultimei copii. Migrarea pe două telefoane, Doze, autonomia și continuitatea apelurilor pe rețele mobile reale rămân de verificat fizic. Versiunea păstrează cheia de test.
