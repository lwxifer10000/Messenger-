# Messenger 0.66.126 · Test

Android 12+ · ARM64 · 6726 · cheie de test

- Confirmările de livrare și citire sunt salvate înainte de actualizarea cozii. Aplicația reîncearcă salvarea contorului de necitite după erori temporare.
- La dezactivarea SimpleX, motorul primește comanda de oprire chiar dacă scrierea preferinței eșuează.
- Coada locală păstrează separat porțiunea deteriorată și poate livra înregistrările valide precedente. Compactarea amânată nu blochează mesajele cu confirmare internă.
- Apelurile individuale verifică data invitației și folosesc timpul rămas pentru sonerie. Ofertele vechi fără dată sunt respinse.
- În fundal, schimbările rapide de rețea sunt verificate în loturi. Secure Vault explică diferențele dintre istoricul individual și apelurile de grup.

Actualizare din Setări → Avansate → Actualizări și informații. Deschide aplicația după actualizare. Android poate întârzia sau refuza pornirea serviciului. Prima deblocare este necesară după repornire. Oprirea forțată necesită redeschiderea aplicației.

O comandă nativă blocată definitiv necesită recuperarea motorului. Timeout-ul nu întrerupe forțat biblioteca. Testele automate nu înlocuiesc măsurătorile de consum și verificarea cu două telefoane reale.
