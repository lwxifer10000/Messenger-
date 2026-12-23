# Messenger 0.66.123 · Test

Android 12+ · ARM64 · 6723 · cheie de test

- Confirmările locale de salvare și citire sunt păstrate pe disc până la procesare și pot fi preluate în fundal. Acceptarea la releu rămâne distinctă de livrare.
- Pornirea SimpleX are termen de așteptare și o singură inițializare în curs. Reluarea inboxului de către serviciul autorizat este separată de ecranul permisiunilor.
- Invitațiile locale expiră după timpul rămas. Apelurile de grup ignoră invitațiile anulate de inițiator și pot primi semnalizarea pe Wi-Fi compatibil în fundal.
- Mai puține verificări între cererile de confirmare și verificări țintite pentru contacte cu stare veche. Serviciul de retransmitere respectă dezactivarea opțiunii.
- Notificările locale de grup verifică rolurile, restricțiile temporare și generația membrilor înainte de afișare.

Actualizare din Setări → Avansate → Actualizări și informații. Deschide aplicația după actualizare. Android poate întârzia sau refuza pornirea serviciului. Prima deblocare este necesară după repornire. Oprirea forțată necesită redeschiderea aplicației.

O comandă nativă blocată definitiv necesită recuperarea motorului. Timeout-ul nu întrerupe forțat biblioteca. Testele automate nu înlocuiesc măsurătorile de consum și verificarea cu două telefoane reale.
