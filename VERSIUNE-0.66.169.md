# Messenger 0.66.169

Android ARM64 · 6769 · Test

- La revenirea în aplicație și în timpul verificărilor periodice, Messenger reia mesajele text blocate pe legături locale. Pauzele cresc până la 30 de minute dacă legătura rămâne indisponibilă.
- O eroare de reconectare SimpleX nu mai oprește verificarea restului cozii. După o respingere explicită, Messenger încearcă o rută SimpleX alternativă sau, pentru conversații individuale eligibile, rezerva Nostr autorizată.
- Deschiderea unei conexiuni Nostr are o limită de 20 de secunde. Aplicația închide conexiunile care sosesc prea târziu.
- Mesajul rămâne în coadă până la confirmarea destinatarului. Mesajele suspendate sau marcate pentru retrimitere manuală își păstrează starea.

## Limite

Testele de recuperare folosesc transporturi simulate. Rămân de verificat livrarea cu două telefoane, releele reale și comportamentul în Doze. Versiunea păstrează cheia de test.
