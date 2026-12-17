# Messenger 0.66.66 pentru Android 12+ ARM64

[Descarcă APK-ul de test](https://raw.githubusercontent.com/lwxifer10000/Messenger-/downloads/0.66.66/Messenger-v0.66.66-arm64-v8a.apk) · [Sume SHA-256](https://raw.githubusercontent.com/lwxifer10000/Messenger-/downloads/0.66.66/SHA256SUMS-0.66.66.txt) · [Verificări tehnice](AUDIT-0.66.66.md)

Salvează o copie criptată a conversațiilor. Instalează actualizarea pe ambele dispozitive peste 0.66.65. Semnătura de test rămâne aceeași.

## Cum pornești un apel

Dacă ai deja o rută SimpleX asociată cu persoana respectivă, deschide chatul și apasă butonul de apel. Messenger activează implicit WebRTC, STUN public Cloudflare și continuarea apelului prin internet la pierderea legăturii Wi-Fi. Ambele telefoane trebuie să permită transferul apelului. Operatorul poate taxa datele mobile.

Pentru un contact nou, activează SimpleX pe ambele telefoane când sunt aproape și au internet. Așteaptă asocierea. SimpleX livrează invitația. După acceptare, WebRTC transportă sunetul și imaginea criptate. Pornești camera separat din ecranul de apel.

Poți schimba preferințele în **Profilul contactului → Apeluri WebRTC**. Conexiunile directe prin internet pot dezvălui adresa ta IP contactului. Serviciul STUN Cloudflare vede IP-ul public când este folosit. Apelurile locale funcționează fără STUN. TURN rămâne opțional și necesită datele unui furnizor pe rețelele restrictive.

Preferințele salvate anterior, inclusiv modul exclusiv TURN, se păstrează. Versiunea 0.66.65 ștergea înregistrarea când dezactivai apelurile. Dacă le-ai dezactivat atunci, verifică această setare după actualizare. Începând cu 0.66.66, **Dezactivează și uită setările de apel** memorează dezactivarea pentru contact și elimină datele TURN.

## Calitatea audio și video

Camera rămâne la HD 1280 × 720. Messenger solicită până la 60 FPS pe camere compatibile și ajustează ritmul fără schimbarea rezoluției. Camera frontală și cea principală pot avea limite diferite. FPS-ul măsurat poate scădea sub 30 când conexiunea, lumina sau procesorul limitează apelul. WebRTC prioritizează vocea Opus când sunetul și imaginea împart conexiunea.

## Poze și videoclipuri

Alege **+ → Galerie** într-un chat individual. Limita este de 2 GB (2 000 000 000 de octeți) pentru fiecare poză sau videoclip, inclusiv pe Wi-Fi.

- Pe o legătură locală, fișierele de până la 20 MiB păstrează previzualizarea obișnuită. Poți selecta mai multe.
- Pentru fișiere mai mari sau pentru transfer prin internet, confirmă trimiterea originalului. Destinatarul alege unde îl salvează. Transferul criptat se face pe rând, cu ambele dispozitive conectate. Deschide fișierul salvat în vizualizatorul telefonului.
- În grupuri, limita atașamentelor rămâne 20 MiB. LoRa păstrează funcția separată pentru imagini miniaturale. Opțiunea **+ → Fișier** permite în continuare fișiere peste 2 GB pe o conexiune Wi-Fi directă.

## Emoji

Trimite un singur emoji din selector pentru animația compactă. Atinge-l pentru a o reda din nou. Animațiile se opresc după câteva secunde și respectă preferința Android pentru reducerea mișcării.
