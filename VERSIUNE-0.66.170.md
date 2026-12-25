# Messenger 0.66.170

Android ARM64 · 6770 · Test

- Messenger păstrează în coada locală termenul următoarei încercări pentru mesajele trimise prin Nostr care așteaptă confirmarea destinatarului.
- Repornirea aplicației și schimbarea rețelei nu mai declanșează o retrimitere prematură prin Nostr. După expirarea intervalului, aplicația poate relua automat livrarea la revenirea în prim-plan.
- Confirmarea livrării sau preluarea mesajului de către SimpleX ori Briar elimină termenul Nostr. Verificarea folosește ciclurile existente, fără un serviciu suplimentar.

## Limite

Repornirea și schimbarea rețelei au fost testate cu transporturi simulate. Rămân de verificat livrarea între două telefoane, releele reale și comportamentul în Doze. Versiunea păstrează cheia de test.
