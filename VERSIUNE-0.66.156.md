# Messenger 0.66.156 · Test

Android 12+ · ARM64 · org.meshchat.messenger · 6756

- Apelurile de grup compatibile pot trece între Wi-Fi Direct, Bluetooth și internet pentru fiecare pereche de participanți. Comutarea cere acordul ambelor aplicații prin setările de apel, asociere SimpleX și WebRTC permis. Pe Bluetooth, imaginea este mai mică și se actualizează mai rar.
- Apelurile individuale verifică progresul cadrelor video și al pachetelor audio când WebRTC furnizează statisticile necesare. Recuperarea păstrează sesiunea și limitează încercările repetate.
- Partajarea locației live pornită din chat poate continua în fundal cu ecranul stins. O poți opri din chat, din hartă sau din notificarea Android. Harta din Contacte permite zoom. Radarul actualizează direcția automat cât timp este vizibil.
- Recepția în fundal poate procesa mesajele salvate din spatele fragmentelor de atașamente. Notificările de mesaj așteaptă salvarea locală. Pornirea are o reîncercare suplimentară la erori temporare. Buzz respectă opțiunile de vibrație.

## Limite și confidențialitate

Conexiunea WebRTC de rezervă poate consuma date și baterie, iar conectarea directă poate dezvălui adresa IP participanților. Schimbarea rețelei poate produce pauze. Testele locale au folosit WebRTC și Opus reale, cu Wi-Fi Direct și Bluetooth simulate. Continuitatea pe telefoane fizice și consumul în Doze rămân de măsurat.

Serviciul de locație necesită poziția precisă și afișează o notificare. Restricțiile Android pot întârzia actualizările. Oprirea forțată sau repornirea telefonului încheie partajarea.
