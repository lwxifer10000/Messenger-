# Messenger 0.66.127 · Test

Android 12+ · ARM64 · 6727 · cheie de test

- Coada Android păstrează o copie privată a fragmentului incomplet înainte de trunchiere. Dacă rescrierea e blocată, permite adăugări limitate și livrează în ordine mesajele cu confirmare de la începutul cozii.
- După o eroare la salvarea conversației, Messenger poate recupera contorul de necitite din istoricul local la repornire, fără să anuleze o citire deja salvată.
- Dezactivarea SimpleX folosește un marcaj de rezervă dacă preferința principală nu poate fi modificată. Dacă stocarea refuză toate scrierile, verifică setarea după repornire.
- În apelurile individuale, durata și detectarea întreruperilor folosesc un ceas monoton. Apelantul respinge răspunsurile primite după termen.
- Motorul SimpleX evită semnalările offline repetate între rețele nevalidate. Descrierea modului Echilibrat explică situația în care telefonul se încarcă.

Actualizare din Setări → Avansate → Actualizări și informații. Deschide aplicația după actualizare. Android poate întârzia sau refuza pornirea serviciului. Prima deblocare este necesară după repornire. Oprirea forțată necesită redeschiderea aplicației.

O comandă nativă blocată definitiv necesită recuperarea motorului. Timeout-ul nu întrerupe forțat biblioteca. Testele automate nu înlocuiesc măsurătorile de consum și verificarea cu două telefoane reale.
