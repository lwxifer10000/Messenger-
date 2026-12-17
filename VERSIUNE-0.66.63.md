# Messenger 0.66.63 pentru Android 12+ ARM64

[Descarcă APK-ul de test](https://raw.githubusercontent.com/lwxifer10000/Messenger-/downloads/0.66.63/Messenger-v0.66.63-arm64-v8a.apk) · [SHA-256](https://raw.githubusercontent.com/lwxifer10000/Messenger-/downloads/0.66.63/SHA256SUMS-0.66.63.txt) · [Verificări tehnice](AUDIT-0.66.63.md)

## Cum începi un apel pe date mobile

1. Salvează o copie criptată a conversațiilor. Instalează actualizarea pe ambele dispozitive, peste versiunea anterioară. Cheia de test este aceeași ca în 0.66.62.
2. Deschide conversația și atinge numele contactului. Dacă **Relee SimpleX** este deja activ și contactul este asociat pentru internet, păstrează asocierea. Pentru o asociere nouă, conectează telefoanele local, cu acces la internet, și activează opțiunea pe ambele.
3. Pe ambele telefoane deschide **Apeluri WebRTC**. Activează apelurile și lasă **STUN public · Cloudflare** pornit pentru a încerca o conexiune directă între rețele diferite. Pentru această opțiune nu ai nevoie de cont sau de server propriu.
4. Încearcă un apel cu un telefon pe date mobile și celălalt pe Wi-Fi. Acceptă accesul la microfon. Pentru imagine, atinge butonul camerei și permite accesul. Profilul camerei este HD 720p la cel mult 30 FPS. Calitatea efectivă depinde de conexiune și de dispozitive.

## Dacă primești invitația, dar apelul nu se conectează

Este posibil ca operatorul să împiedice legătura directă. STUN ajută la descoperirea adresei publice. Pentru rețele restrictive, Messenger acceptă un releu TURN extern.

În **Apeluri WebRTC** activează **Releu TURN opțional**. Completează domeniul și portul TLS în formatul `turn.example.org:5349`, utilizatorul și parola primite de la un furnizor autorizat. Adresa din exemplu este fictivă. Păstrează **Folosește doar TURN** dezactivat dacă vrei ca WebRTC să poată alege între legătura directă și releu. Fiecare telefon folosește propriile setări. Când WebRTC raportează o rută media prin releu apare indicatorul TURN.

Nu este inclus un abonament TURN. Furnizorul poate taxa traficul și poate emite date de acces cu termen de expirare. Folosește date de acces pentru client, fără chei administrative. Modul **Folosește doar TURN** împiedică trecerea la o conexiune directă prin internet dacă releul tău este indisponibil. Alegerea din versiunea anterioară se păstrează.

## Ce se întâmplă cu datele tale

- SimpleX primește mesajele criptate și semnalizarea inițială a apelului. Pentru contactele asociate, Messenger preferă SMP pentru text pe Wi-Fi și date mobile. Un mesaj acceptat de releu așteaptă confirmarea destinatarului.
- Conexiunea directă poate dezvălui adresa IP interlocutorului. Cu STUN activat, Cloudflare vede IP-ul public. Poți opri STUN din setările contactului.
- Un furnizor TURN poate observa adresele și traficul criptat. Datele de acces se salvează în baza de date criptată a aplicației. Setările de conectare se aplică și transferurilor WebRTC prin internet.
- Legăturile locale, Bluetooth și Meshtastic sunt păstrate. Un apel prin Wi-Fi local poate continua prin internet dacă ambele persoane au activat opțiunea și există o rută disponibilă. Pot apărea întreruperi în timpul schimbării rețelei.

## Compatibilitate

Versiunea înlocuiește RingRTC cu WebRTC pentru apelurile individuale. Pentru noul mod video actualizează ambii participanți. Pe Wi-Fi Aware motorul video pornește la cerere. În cazul unei erori video, Messenger încearcă să continue cu sunet. Verificarea pe două telefoane reale, inclusiv Pixel 10a, rămâne necesară.
