# Messenger 0.66.65 pentru Android 12+ ARM64

[Descarcă APK-ul de test](https://raw.githubusercontent.com/lwxifer10000/Messenger-/downloads/0.66.65/Messenger-v0.66.65-arm64-v8a.apk) · [SHA-256](https://raw.githubusercontent.com/lwxifer10000/Messenger-/downloads/0.66.65/SHA256SUMS-0.66.65.txt) · [Verificări tehnice](AUDIT-0.66.65.md)

Actualizează ambele telefoane peste 0.66.64 după ce ai salvat o copie criptată a conversațiilor. Cheia de test rămâne aceeași. Asocierile SimpleX și configurațiile TURN sunt păstrate.

## Camera pe Wi-Fi local

La apăsarea camerei, Messenger păstrează și adresele pe care WebRTC le furnizează separat, inclusiv cele primite după primul semnal de terminare a descoperirii. Dacă prima descriere este goală, aplicația așteaptă în limita intervalului de conectare. Rutele locale acceptă doar adrese locale și nu folosesc STUN sau TURN.

Începe cu un apel local între telefoane conectate la același router și verifică dacă aparatul indică Wi-Fi LAN. Atinge camera pe un telefon și acordă permisiunea. Activarea imaginii în sens invers necesită atingerea camerei pe celălalt telefon. Dacă serviciul video eșuează, butonul permite o nouă încercare în același apel audio.

## Testarea rețelei pe care se află telefonul

1. Deschide profilul contactului și alege **Apeluri WebRTC**.
2. Când folosești conexiuni directe cu **STUN public · Cloudflare** activat, apasă **Testează STUN**. Testul folosește conexiunea curentă și contactează Cloudflare, care vede adresa publică. Nu apelează contactul și nu pornește camera sau microfonul.
3. Repetă pe celălalt telefon. Pentru a compara Wi-Fi cu datele mobile, rulează testul după schimbarea rețelei.

| Rezultat | Interpretare |
|---|---|
| STUN a furnizat o adresă externă | Descoperirea unei adrese a reușit. Operatorul poate încă bloca legătura directă. |
| Doar adrese ale telefonului | WebRTC nu a confirmat o adresă externă separată. Rezultatul este neconcludent, de exemplu pe o legătură cu adresă publică proprie. |
| WebRTC nu a găsit o adresă utilizabilă | Nu a rămas nicio adresă compatibilă cu ruta aleasă. Nu este dovada unei defecțiuni Cloudflare. |
| STUN a raportat o eroare | Motorul a semnalat o eroare pentru serviciul STUN și nu a obținut o adresă utilizabilă. |
| Negocierea sesiunii WebRTC a eșuat | Verifică dacă ambii participanți folosesc aceeași versiune. |

Pe rețele restrictive poate fi necesar un releu TURN. Dacă folosești deja modul exclusiv TURN, poți păstra această alegere și testa releul cu **Testează releul TURN**. [Ghidul pentru TURN](VERSIUNE-0.66.64.md) explică formatele acceptate și datele de acces. Pachetul nu include un cont TURN.

În cazul unei erori, mesajele de pe ambele ecrane și tipul de conexiune ajută la identificarea etapei care a eșuat. Nu publica parole, descrieri SDP sau adrese IP.
