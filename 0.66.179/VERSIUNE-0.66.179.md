# Messenger 0.66.179

Android ARM64 · 6779 · Test

- În conversație, deschide monitorul de securitate și derulează la Transporturi. Diagnosticul local distinge între un protocol oprit, o rețea neconfirmată, lipsa unei rute eligibile, așteptarea Tor și o verificare recentă. Raportul se copiază numai la cerere și exclude numele, mesajele, adresele și cheile.
- Rutare adaptivă pentru SimpleX, Nostr și Briar, cu preferințe independente pe profil. Disponibilitatea depinde de asociere, suportul destinatarului și tipul mesajului. Verificarea unei rute nu confirmă livrarea.
- Recuperare Nostr după întreruperi, verificarea sesiunii Tor și îmbunătățiri Bramble pentru reluarea sesiunilor, grupuri și atașamente.

## Limite

Versiune de test. Conexiunile publice Tor, livrarea Nostr în condiții reale, interoperabilitatea completă cu Briar oficial, autonomia și actualizarea pe telefoane fizice rămân de validat. Unele transferuri de grup necesită Messenger pe ambele dispozitive. Consultă [detaliile testelor](RUTARE-ADAPTIVA.md).
