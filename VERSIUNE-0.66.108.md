# Messenger 0.66.108

Android 12+ · ARM64 · 6708 · versiune publică de test

[GitHub Release](https://github.com/lwxifer10000/Messenger-/releases/tag/v0.66.108) · [APK ARM64](https://github.com/lwxifer10000/Messenger-/releases/download/v0.66.108/Messenger-v0.66.108-arm64-v8a.apk) · [SHA-256](https://github.com/lwxifer10000/Messenger-/releases/download/v0.66.108/SHA256SUMS-0.66.108.txt)

## Ce s-a schimbat

- Dacă prima confirmare Bluetooth se pierde, expeditorul cere o nouă confirmare pentru același mesaj. Destinatarul o trimite doar dacă mesajul este salvat. Bifele de citire rămân separate.
- Messenger verifică abonamentele de recepție SimpleX, limitează reconectările și continuă citirea celorlalte cozi dacă una nu răspunde.
- Mesajele text SimpleX păstrate temporar în baza criptată pot fi salvate din nou după repornire. Pentru o trimitere acceptată de releu, dar absentă la destinatar, o cerere autentificată poate recupera textul cu același identificator.
- Diagnosticare conexiuni arată abonamentele verificate și restricțiile Android detectate. Poți copia voluntar un raport cu contoare și stări, fără identificatori sau conținut.

## Actualizare

În **Setări → Sistem → Actualizări și informații → Verifică acum**, confirmă instalarea în Android fără a dezinstala Messenger. Actualizează ambele telefoane pentru noile cereri de confirmare. Păstrează o copie criptată și codul de recuperare separat.

În **Setări → Conexiuni → Rețea → Diagnosticare conexiuni**, secțiunea **Livrare** permite copierea voluntară a unui raport cu contoare și stări. Compară rapoartele de pe ambele telefoane dacă simptomele reapar. O notificare lipsă nu indică singură lipsa mesajului.

| Verificare | Rezultat |
|---|---|
| Pachet | `org.meshchat.messenger`, 6707 → 6708, fără modificarea permisiunilor |
| SHA-256 APK semnat | `d26cab4dfeaec244f1fe32ae9f3e60815a5a7c30ed95b7aeaebb370319c5701d` |
| SHA-256 certificat | `9fec8def5509917e6a1abb0a018e56691df9f3e034ae832ffd2204306fb532d6`, aceeași cheie de test |
| Automatizare | 1.231 teste Flutter, 268 teste JVM, 21 scenarii suplimentare de stres și rutare, analiză Flutter fără probleme |
| Livrare în laborator | 40 confirmări Bluetooth pierdute și recuperate în simulări, 40/40 mesaje pe SMP local la 20 schimbări simulate, 1.020/1.020 în matricea de rutare |
| Test suplimentar libsignal | Aceleași două identități temporare au folosit întâi Bluetooth simulat, apoi SMP nativ pe loopback. 40/40 mesaje stocate și confirmate. |

[Auditul complet al livrării](MESSAGE_DELIVERY_AUDIT.md) separă testele pe componente reale de simulări. Nu au fost disponibile telefoane pentru instalarea peste 0.66.107 și reproducerea incidentului pe hardware. Semnarea păstrează cheia de test existentă. Această continuitate nu oferă garanțiile unei chei de producție private.
