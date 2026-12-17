# Messenger 0.66.44 pentru Android · Transferuri și apeluri

[APK Android de test](https://raw.githubusercontent.com/lwxifer10000/Messenger-/downloads/0.66.44/Messenger-v0.66.44.apk) · [SHA-256](https://raw.githubusercontent.com/lwxifer10000/Messenger-/downloads/0.66.44/SHA256SUMS-0.66.44.txt) · [Surse Messenger](https://github.com/lwxifer10000/Messenger-/tree/v0.66.44) · [Surse SimpleX Chat 7.1.7](https://github.com/simplex-chat/simplex-chat/tree/v7.1.7)

**Versiune de test.** Fă o copie de siguranță și actualizează ambele telefoane. Pentru funcțiile SimpleX ai nevoie de Android ARM64. Păstrează aplicațiile deschise în timpul probei.

## Un telefon pe date mobile, celălalt pe Wi-Fi

În 0.66.43, dacă apăsai pe telefon în timp ce releele se reconectau sau dacă aveai activate doar mesajele, Messenger putea oferi direct apelul prin SIM. Acum vezi starea apelurilor prin internet și poți alege explicit SIM. Când nu există rețea și nici legătură directă, alternativa prin SIM rămâne disponibilă. Messenger cere confirmare înainte să deschidă aplicația Telefon.

1. Dacă mesajele prin SimpleX funcționează deja, păstrează asocierea. Pentru o asociere nouă activează **Setări → Rețea → Date mobile de rezervă** pe ambele telefoane când sunt conectate local și au acces la internet.
2. **Pe fiecare telefon**, deschide conversația, apasă pe numele contactului și alege **Apeluri prin SimpleX → Activează**. Dacă apare panoul de mai jos, poți intra direct din el în configurare. Citește opțiunile de confidențialitate înainte de activare.
3. Lasă primul telefon pe date mobile și al doilea pe Wi-Fi. Apasă pictograma telefonului din chat. Dacă Android încă verifică rețeaua, așteaptă să apară **Sună**. Aplicația nu apelează automat când revine conexiunea.
4. După răspuns, activează camera pentru video. Acordă permisiunile de microfon și cameră când sunt solicitate.

<p>
<img src="docs/call-0.66.44-dark.png" width="300" alt="Configurarea apelurilor în tema întunecată">
<img src="docs/call-0.66.44-light.png" width="300" alt="Configurarea apelurilor în tema luminoasă">
</p>

**SimpleX** transmite invitația criptată. WebRTC transportă vocea și imaginea. Modul direct folosește STUN Cloudflare și poate dezvălui interlocutorului adresa IP. Dacă telefonul sună, dar după acceptare conexiunea eșuează, unele rețele necesită un server TURN prin TLS. Poți configura propriul server în **Apeluri prin SimpleX**. În modul exclusiv TURN, Messenger oprește încercarea dacă serverul nu funcționează. Starea „Apeluri prin SimpleX activate” descrie setarea locală. Nu garantează că celălalt telefon are funcția activată.

**MQTT** poate transporta și conținutul criptat al apelului. Opțiunea **MQTT după SimpleX** pregătește mesajele. Pentru apeluri, verifică în profilul contactului că ambele telefoane au un releu TLS comun și că ai activat **Apeluri prin MQTT** sau **Apeluri prin internet** pe fiecare. Așteaptă confirmarea ambelor telefoane. Preferă un releu privat. Serverele publice de test au disponibilitate variabilă, iar operatorii văd adresele IP, orele și volumul traficului. Când ambele rute de internet sunt disponibile, invitația preferă SimpleX. Un apel SimpleX eșuat nu este reapelat automat prin MQTT sau SIM.

## Recuperarea transferurilor

Pentru documente mari folosește **+ → Fișier** în conversația directă. Destinatarul alege unde salvează. Acum poți urmări viteza, timpul rămas și reconectarea. Exemplele de mai jos folosesc date simulate.

<p>
<img src="docs/transfer-0.66.44-dark.png" width="340" alt="Progresul și recuperarea transferului în tema întunecată">
<img src="docs/transfer-0.66.44-light.png" width="340" alt="Progresul și recuperarea transferului în tema luminoasă">
</p>

- Dacă ambele telefoane acceptă recuperarea, aplicația poate retransmite blocuri pierdute în aceeași sesiune. După aproximativ 65 de secunde fără progres transferul se oprește. Închiderea aplicației sau pierderea definitivă a canalului poate necesita o trimitere nouă.
- Un document salvat integral rămâne la destinatar chiar dacă expeditorul pierde confirmarea. Dacă apare „Livrare neconfirmată”, întreabă destinatarul înainte să retrimiți.
- Poți depăși 2 GB pe Wi-Fi local, Wi-Fi Direct sau Wi-Fi Aware dacă dimensiunea este cunoscută și există spațiu. Limita pe internet sau Bluetooth este de 2.000.000.000 de octeți. Fișierele mari nu sunt transmise prin MQTT, Meshtastic ori SMS. Galeria și grupurile păstrează limita de 20 MiB pe atașament.

[Verificări tehnice și limite](AUDIT-0.66.44.md)
