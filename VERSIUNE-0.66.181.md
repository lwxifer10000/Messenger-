# Messenger 0.66.181 · Android ARM64 · 6781 · Test

**Actualizați ambele telefoane și verificați reciproc identitățile.** Pentru mesajele prin internet nu mai trebuie introduse manual servere, adrese sau chei. Invitația P2P directă rămâne opțională.

## Ce se schimbă

- Messenger încearcă livrarea locală prin Wi-Fi sau prin conexiunea P2P deja stabilită. Dacă aceasta nu reușește, poate folosi automat releele EMQX și HiveMQ prin Wi-Fi sau date mobile. Bluetooth și LoRa Meshtastic rămân disponibile pentru mesajele compatibile.
- Pe Wi-Fi, aplicația folosește rețeaua pe care a descoperit contactul și poate încerca adrese alternative IPv4 și IPv6.
- În detaliile mesajului text, „Livrare confirmată prin” indică releul prin care s-a primit confirmarea autentificată a salvării pe telefonul destinatarului. Citirea se confirmă separat.
- APK-ul include bibliotecile native fără compresie pentru a evita o copie suplimentară la instalare. Descărcarea este mai mare. Aplicația curăță și fișiere temporare rămase după operațiuni întrerupte.

## Limitele testului

Mesajele rămân criptate integral prin Signal. Releele publice pot vedea adresa IP, momentele conexiunilor, volumul traficului și identificatorii pseudonimi stabili ai canalelor. Folosiți date de test. Modul exclusiv radio oprește conexiunile la relee.

Livrarea prin releu necesită conectarea simultană a ambelor aplicații. Mesajele în așteptare rămân în coada locală criptată. Android poate întârzia activitatea în fundal. Testele locale cu un broker MQTT și schimbări simulate de rețea nu confirmă livrarea prin releele publice între telefoane reale pe Wi-Fi și 4G/5G.

Android 12 sau mai recent, ARM64. Versiune semnată cu cheia de test. Pentru actualizare, deschide Setări → Actualizări și informații → Verifică acum.
