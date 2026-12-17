# Messenger 0.66.46 pentru Android · Reconectarea apelurilor

[APK Android de test](https://raw.githubusercontent.com/lwxifer10000/Messenger-/downloads/0.66.46/Messenger-v0.66.46.apk) · [SHA-256](https://raw.githubusercontent.com/lwxifer10000/Messenger-/downloads/0.66.46/SHA256SUMS-0.66.46.txt) · [Surse Messenger](https://github.com/lwxifer10000/Messenger-/tree/v0.66.46) · [Surse SimpleX Chat 7.1.7](https://github.com/simplex-chat/simplex-chat/tree/v7.1.7)

**Versiune Android de test.** Fă o copie de siguranță și actualizează ambele telefoane Android ARM64. Reconectarea se activează automat pentru apelurile noi prin SimpleX dacă ambele dispozitive acceptă funcția.

## Dacă se întrerupe apelul

Messenger încearcă să restabilească legătura WebRTC în același apel. Poți vedea mesajul **„Se restabilește apelul WebRTC…”** sau simbolul de reconectare în fereastra Picture-in-Picture. Telefonul celuilalt participant nu sună din nou. Dacă auzi în continuare interlocutorul după schimbarea rețelei, aplicația poate păstra conexiunea existentă.

În timpul reconectării se păstrează starea microfonului și durata apelului. Dacă ai camera activată, Messenger suspendă trimiterea imaginii și păstrează camera deschisă. Poți opri camera în orice moment. Transmisia video poate reveni după primirea sunetului, numai dacă ai lăsat camera pornită. Inițial, imaginea folosește o calitate redusă pentru a lăsa loc vocii.

<p>
<img src="docs/call-0.66.46-dark.png" width="270" alt="Mesaj de reconectare în tema întunecată">
<img src="docs/call-0.66.46-light.png" width="270" alt="Mesaj de reconectare în tema luminoasă">
</p>

Dacă legătura rămâne întreruptă aproximativ 30 de secunde de la ultimul pachet audio valid, apelul se încheie. Poți alege **Reîncearcă prin MQTT** când ambele telefoane au activat apelurile pe un releu comun. Reîncercarea inițiază un apel nou. SIM rămâne la alegerea ta.

## Cum verifici pe două telefoane

1. Păstrează asocierea SimpleX existentă. Dacă este prima configurare, urmează [ghidul pentru ambele telefoane](VERSIUNE-0.66.45.md).
2. Conectează un telefon la Wi-Fi cu acces la internet și celălalt la date mobile. Pentru această probă, telefoanele trebuie să fie pe rețele diferite. Pornește un apel și verifică dacă pe ecran apare **SimpleX · WebRTC**.
3. Verifică dacă vă auziți în ambele sensuri și activează camera. Pe telefonul conectat la Wi-Fi, lasă datele mobile active și oprește Wi-Fi. Așteaptă restabilirea conexiunii. Cronometrul apelului trebuie să continue și interlocutorul nu trebuie să primească o nouă invitație.
4. Pentru o a doua probă, oprește camera în timpul reconectării. Verifică dacă rămâne oprită după ce revine sunetul.

## Limite și confidențialitate

Noua funcție se aplică apelurilor WebRTC deja acceptate. Apelurile începute direct pe rețeaua locală păstrează mecanismul separat de trecere la MQTT dacă este disponibil și autorizat. Actualizarea nu transferă un apel local direct în SimpleX.

Reconectarea necesită revenirea accesului la internet și a semnalizării prin SimpleX. Modul direct poate dezvălui interlocutorului noua adresă IP și folosește STUN Cloudflare. Unele rețele necesită TURN. Dacă ai ales exclusiv TURN, setarea se aplică și la reconectare. Datele mobile pot genera costuri. Nu există garanția unei treceri fără pauze între rețele.

[Raport tehnic și rezultate](AUDIT-0.66.46.md)
