# Messenger 0.66.124 · Test

Android 12+ · ARM64 · 6724 · cheie de test

- Mesajele locale blocate de o eroare temporară de salvare sunt reîncercate automat, cu intervale progresive și fără confirmare înainte de salvare.
- Dezactivarea SimpleX are un termen de așteptare. Repornirea așteaptă eliberarea instanței precedente.
- Apelurile de grup țin cont de anulările primite în timpul altui apel și verifică expirarea la acceptare. O invitație eligibilă poate primi alertă la minimizare pentru timpul rămas.
- Invitațiile individuale cu ceasul înainte cu mai mult de 45 de secunde sunt ignorate.
- Cu retransmiterea oprită, radiourile locale se suspendă după o perioadă de grație în fundal, protejând apelurile și transferurile active. SimpleX ține cont și de termenul confirmărilor destinatarului.

Actualizare din Setări → Avansate → Actualizări și informații. Deschide aplicația după actualizare. Android poate întârzia sau refuza pornirea serviciului. Prima deblocare este necesară după repornire. Oprirea forțată necesită redeschiderea aplicației.

O comandă nativă blocată definitiv necesită recuperarea motorului. Timeout-ul nu întrerupe forțat biblioteca. Testele automate nu înlocuiesc măsurătorile de consum și verificarea cu două telefoane reale.
