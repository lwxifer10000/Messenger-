# Messenger 0.66.43 pentru Android · Fișiere prin internet

[APK Android de test](https://raw.githubusercontent.com/lwxifer10000/Messenger-/downloads/0.66.43/Messenger-v0.66.43.apk) · [SHA-256](https://raw.githubusercontent.com/lwxifer10000/Messenger-/downloads/0.66.43/SHA256SUMS-0.66.43.txt) · [Surse Messenger](https://github.com/lwxifer10000/Messenger-/tree/v0.66.43) · [Surse SimpleX Chat 7.1.7](https://github.com/simplex-chat/simplex-chat/tree/v7.1.7)

**Versiune de test.** Fă o copie de siguranță și actualizează ambele telefoane. Transferul prin internet necesită Android ARM64, o asociere SimpleX activă și ambele aplicații deschise.

## Trimite un fișier prin date mobile

1. Pe fiecare telefon activează **Setări → Rețea → Date mobile de rezervă**. La prima asociere ține dispozitivele conectate local, cu acces la internet. Dacă ruta este deja pregătită, păstrează asocierea.
2. În profilul contactului, activează **Apeluri prin SimpleX** pe fiecare dispozitiv. Fișierele folosesc aceeași configurație de rețea, fără a porni un apel. Modul direct poate dezvălui interlocutorului adresa IP și folosește STUN Cloudflare. Pentru o conexiune exclusiv prin releu folosește un server TURN prin TLS. Unele rețele mobile necesită TURN.
3. Într-un chat direct, alege **+ → Fișier**. Poți alege și o fotografie sau un videoclip ca fișier. Când legătura locală nu este disponibilă, cardul de confirmare va afișa **Internet**, dimensiunea și avertismentul privind costurile. Apasă săgeata de trimitere.
4. Destinatarul are aproximativ trei minute să deschidă conversația, să accepte și să aleagă unde salvează. La refuz sau anulare nu se stabilește o conexiune pentru transfer.
5. Urmărește progresul. Așteaptă confirmarea înainte de a închide aplicația. În caz de întrerupere, verifică ce a rămas la destinație și reia selecția manual.

## Limite

| Rută | Dimensiune |
|---|---|
| Wi-Fi local, Wi-Fi Direct, Wi-Fi Aware | Poți depăși 2 GB dacă furnizorul Android raportează dimensiunea și există spațiu suficient. |
| Date mobile sau internet între rețele diferite | De la 1 până la 2.000.000.000 de octeți prin selectorul de fișiere. |
| Bluetooth direct | Până la 2.000.000.000 de octeți. |
| Galerie și grupuri | Rămâne limita de 20 MiB pe atașament. Folosește **+ → Fișier** într-o conversație directă pentru transfer prin internet. |
| Meshtastic, SMS și MQTT | Nu transportă aceste documente. Meshtastic păstrează miniaturile compatibile. |
| MMS | Text și fotografii, maximum 1 MiB în funcție de operator. Suport experimental. |

O rețea Wi-Fi la fiecare capăt nu înseamnă automat o legătură locală între telefoane. Când apare **Internet**, limita este 2 GB. Aplicația nu schimbă automat o alegere locală în transfer prin internet. Un singur transfer în flux poate fi activ. Destinația externă aleasă în Android este separată de istoricul și copiile de siguranță ale aplicației.

## Cum circulă datele

SimpleX transmite invitația criptată și mesajele de stabilire a conexiunii. Conținutul trece printr-un canal WebRTC separat de audio și video, cu date ordonate și retransmitere. Blocurile sunt criptate suplimentar cu AES-GCM. Nu se încarcă fișierul pe serverele de mesaje SMP și nu se poate ridica ulterior de acolo. Nu ai nevoie de aplicația SimpleX Chat.

[Auditul versiunii și limitele probelor](AUDIT-0.66.43.md) · [Modificările din 0.66.42](VERSIUNE-0.66.42.md)
