# Messenger 0.66.122 · Test

Android 12+ · ARM64 · 6722 · cheie de test

- La repornirea serviciului Android, Messenger poate relua procesarea mesajelor cu identitatea locală salvată și permisiunile existente. Descoperirea locală oprită rămâne oprită.
- Verificările SimpleX au limite de timp la schimbarea rețelei. Revenirea în aplicație ține cont de rotația verificărilor pentru liste mari de contacte.
- O invitație locală întârziată sau anulată nu mai pornește o nouă sonerie. După închiderea unui apel pe ecranul blocat se anulează verificările periodice.
- Verificări mai rare ale inboxului inactiv în fundal. Evenimentele noi continuă să declanșeze sincronizarea.

Actualizare din Setări → Avansate → Actualizări și informații. Deschide aplicația după actualizare pentru a salva preferințele de reluare.

Android poate întârzia sau refuza pornirea serviciului. Prima deblocare este necesară după repornire. Oprirea forțată necesită redeschiderea aplicației. O bibliotecă nativă complet blocată nu poate fi deblocată de un timeout Dart. Funcționarea pe dispozitive fizice și consumul real rămân de măsurat.
