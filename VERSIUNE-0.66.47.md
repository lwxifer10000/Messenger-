# Messenger 0.66.47 pentru Android · De la Wi-Fi local la internet

[APK Android de test](https://raw.githubusercontent.com/lwxifer10000/Messenger-/downloads/0.66.47/Messenger-v0.66.47.apk) · [SHA-256](https://raw.githubusercontent.com/lwxifer10000/Messenger-/downloads/0.66.47/SHA256SUMS-0.66.47.txt) · [Surse Messenger](https://github.com/lwxifer10000/Messenger-/tree/v0.66.47) · [Surse SimpleX Chat 7.1.7](https://github.com/simplex-chat/simplex-chat/tree/v7.1.7)

**Versiune de test pentru Android.** Fă o copie de siguranță înainte de actualizare. Pentru apelurile prin SimpleX, ambele telefoane trebuie să fie ARM64 și să ruleze Messenger 0.66.47.

## Cum activezi continuarea apelului

1. Pe ambele telefoane, verifică în **Setări → Rețea → Date mobile de rezervă** că serviciul este activ și în profilul contactului că ruta de rezervă este pregătită.
2. Deschide profilul contactului și intră în **Apeluri prin SimpleX**. Activează **Continuă apelurile Wi-Fi prin internet**. Apasă **Salvează** sau **Activează** la prima configurare. Repetă pe celălalt telefon înainte de a începe apelul.
3. Pornește un apel când sunteți în aceeași rețea Wi-Fi. Verifică sunetul în ambele sensuri și pornește camera. Lasă un telefon pe Wi-Fi și oprește Wi-Fi pe celălalt, cu datele mobile active.
4. Urmărește dacă revine sunetul fără o nouă sonerie, dacă imaginea se reia și dacă durata apelului continuă. Poți închide în orice moment.

<p>
<img src="docs/call-0.66.47-dark.png" width="300" alt="Activarea în tema întunecată">
<img src="docs/call-0.66.47-light.png" width="300" alt="Activarea în tema luminoasă">
</p>

## Ce se întâmplă la schimbarea rețelei

Opțiunea este oprită implicit pentru fiecare contact. Dacă amândoi o activați, Messenger poate afișa **„Se trece la internet…”**. SimpleX transmite mesajele criptate necesare conectării. WebRTC transportă vocea și imaginea. Camera deja pornită poate rămâne deschisă în pauză. Microfonul trecut pe silențios rămâne pe silențios. Aplicația nu inițiază automat un apel prin SIM.

Dacă MQTT este deja pregătit pentru apeluri pe ambele telefoane, poate prelua apelul ca în versiunile precedente. Pentru a testa separat trecerea prin SimpleX, dezactivați apelurile MQTT și Bluetooth pe ambele telefoane înainte de apel.

Poate exista o pauză de câteva secunde. Ambele telefoane au nevoie de internet pentru WebRTC. Datele mobile pot fi taxate. În modul direct, contactul poate afla adresa ta IP și se folosește STUN Cloudflare. Unele rețele cer un server TURN. Dacă alegi **Folosește doar releul meu TURN**, ai nevoie de un server funcțional și de datele sale de acces. Messenger păstrează această alegere la reconectare.

După aproximativ 30 de secunde fără date audio valide, încercarea de reconectare se încheie. Timpii depind de rețele și de telefon. [Vezi testele și limitele verificării](AUDIT-0.66.47.md).
