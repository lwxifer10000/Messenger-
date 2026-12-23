# Messenger 0.66.130 · Test

Android 12+ · ARM64 · 6730 · cheie de test

- SimpleX acordă mai mult timp răspunsului pentru rețeaua curentă și eliberează verificarea când ruta se schimbă.
- În apelurile de grup, un refuz primit înaintea invitației se aplică numai participantului și invitației corespunzătoare.
- Dacă salvarea unui lot eșuează repetat, aplicația poate procesa următoarele mesaje fără să confirme lotul amânat.
- Recuperarea cozii mixte ia în calcul primul mesaj disponibil, inclusiv când un mesaj anterior este încă în procesare.
- După confirmarea unui lot, pauza programată până la următorul scade de la 1.500 la 40 ms. Erorile de rescriere păstrează o pauză mai lungă.

Duratele sunt intervale de programare, nu garanții de livrare. O operație nativă blocată, stocarea indisponibilă sau restricțiile Android pot întârzia recepția.
