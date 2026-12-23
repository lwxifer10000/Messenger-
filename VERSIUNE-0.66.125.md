# Messenger 0.66.125 · Test

Android 12+ · ARM64 · 6725 · cheie de test

- Istoricul apelurilor exclude conversațiile ascunse, inclusiv la reapelare. Alertele de apel maschează numele și când notificările obișnuite afișează contactele.
- Apelurile individuale verifică termenul și la acceptare, chiar dacă temporizatorul întârzie.
- Mesajele locale primite direct folosesc coada criptată Android. După o eroare prelungită, rezervarea se eliberează pentru următoarea atașare. Dacă istoricul s-a salvat, reîncercarea confirmării interne nu repetă procesarea în aceeași serie.
- O activare SimpleX întârziată respectă dezactivarea ulterioară. Schimbările rapide de rețea nu mai forțează retrimiterea confirmărilor la fiecare eveniment.
- La recrearea serviciului, Android reverifică recepția în fundal și când motorul radio este deja pornit.

Actualizare din Setări → Avansate → Actualizări și informații. Deschide aplicația după actualizare. Android poate întârzia sau refuza pornirea serviciului. Prima deblocare este necesară după repornire. Oprirea forțată necesită redeschiderea aplicației.

O comandă nativă blocată definitiv necesită recuperarea motorului. Timeout-ul nu întrerupe forțat biblioteca. Testele automate nu înlocuiesc măsurătorile de consum și verificarea cu două telefoane reale.
