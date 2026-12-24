# Messenger 0.66.132 · Test

Android 12+ · ARM64 · 6732 · cheie de test

- Tabul Apeluri are căutare, filtre în meniu și un buton pentru apel nou. Înregistrările private se accesează din setările de confidențialitate, cu autentificare.
- Conversațiile individuale au buton pentru apel video. Camera destinatarului rămâne oprită până când o activează.
- Monitorul de securitate afișează mai compact verificările și rutele relevante. Am eliminat textul despre activarea apelurilor WebRTC din antetul conversației.
- Activarea copiilor de siguranță afișează progresul și erorile. Configurarea întreruptă poate fi reluată cu același cod de recuperare.
- Apelurile de grup țin cont de refuzul unui invitat chiar dacă pierderea conexiunii este procesată prima.
- Anularea inițiatorului rămâne valabilă când o invitație întârziată sosește după reconectare.
- La o eroare de deschidere a mesajelor salvate, Messenger poate continua cu următorul lot și programează o reîncercare după 15 secunde pentru fiecare mesaj afectat, cât timp serviciul este autorizat și disponibil.
- În fundal, înregistrările de apel rămân pentru prim-plan fără să blocheze recuperarea mesajelor persistente din spatele lor.
- Când Tor nu este disponibil, temporizatorul SimpleX respectă pauza dintre reîncercări. Schimbarea rețelei poate declanșa în continuare o verificare.

Intervalele sunt orientative. Restricțiile Android pot întârzia recepția. Impactul asupra autonomiei și funcționarea pe dispozitive fizice rămân de măsurat.
