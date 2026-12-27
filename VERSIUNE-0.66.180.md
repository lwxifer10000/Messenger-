# Messenger 0.66.180

Android 12+ · ARM64 · 6780 · Test

## Înainte de actualizare

Pentru mesageria P2P directă, actualizați ambele telefoane și schimbați invitații din profilul contactului. SimpleX, Nostr, Briar și Tor Onion nu mai transportă mesaje. Selectorul celor trei profiluri de securitate a fost eliminat. Interlocutorul poate vedea adresa ta IP.

## Livrarea mesajelor

Aplicația încearcă, în ordine, Wi-Fi, date mobile, Bluetooth și LoRa prin Meshtastic pentru mesajele compatibile. Fără o rută disponibilă, mesajele așteaptă în coada locală criptată.

Conexiunea directă prin internet necesită o adresă accesibilă. CGNAT și unele rețele mobile pot bloca legătura. După schimbarea adresei poate fi necesară o invitație nouă. Nu există un server care să păstreze mesajele pentru contacte offline.

## Verificări

Testele locale nu confirmă funcționarea pe dispozitive fizice. Rămân de verificat tranzițiile între rețele, livrarea radio, consumul bateriei și instalarea pe telefon.

[Instrucțiuni și limite](P2P-DIRECT.md) · [Plan de testare pe telefoane](docs/VERIFICARI_P2P_180.md)
