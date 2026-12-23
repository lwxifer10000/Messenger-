# Messenger 0.66.129 · Test

Android 12+ · ARM64 · 6729 · cheie de test

- La apelurile de grup, refuzul unui invitat nu mai închide invitația celorlalți. Anularea inițiatorului rămâne valabilă.
- Android citește coada în loturi de maximum 1 MiB de conținut și compactează fișierul în flux. Dacă fișierul temporar este blocat, poate folosi o cale temporară alternativă în același director privat.
- SimpleX limitează așteptarea semnalărilor de rețea la 1,5 secunde. Redeschiderea necesită în continuare oprirea efectivă a motorului.
- Schimbările rapide de validare sunt grupate în fundal. Motorul oprit nu pornește automat pe o rută nevalidată. O rută necunoscută nu mai anulează un rezultat explicit negativ.

O comandă nativă blocată definitiv sau lipsa spațiului de stocare pot întârzia livrarea. Testele simulate nu măsoară autonomia pe telefon.
