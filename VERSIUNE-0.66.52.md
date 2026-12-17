# Messenger 0.66.52 · Cameră și apeluri Wi-Fi

[Descarcă APK-ul de test](https://raw.githubusercontent.com/lwxifer10000/Messenger-/downloads/0.66.52/Messenger-v0.66.52.apk) · [SHA-256](https://raw.githubusercontent.com/lwxifer10000/Messenger-/downloads/0.66.52/SHA256SUMS-0.66.52.txt) · [Surse](https://github.com/lwxifer10000/Messenger-/tree/v0.66.52) · [Audit](AUDIT-0.66.52.md)

Fă o copie de siguranță înainte de instalare. **Actualizați ambele telefoane.** Fiecare telefon stabilește orientarea imaginii pe care o transmite.

## Camera și calitatea imaginii

În 0.66.51, Messenger rotea fiecare imagine cu încă 180°. Pe telefoanele care raportau orientarea corect, imaginea apărea cu susul în jos. Acum aplicația folosește orientarea senzorului, poziția ecranului și camera selectată. Butonul de rotație rămâne ascuns. Oglindirea se aplică opțional doar previzualizării tale cu camera frontală.

Lasă modul **Automat** activ. Valoarea de lângă „Automat” indică rezoluția cadrului camerei tale. Cifra de lângă „Audio” indică debitul vocii. Apasă pe durata apelului pentru detalii despre rută și cadrele pe secundă.

Pe Wi-Fi local, Messenger reevaluează conexiunea în timpul transmisiei video. Dacă ambele telefoane acceptă HD, camera și conexiunea permit până la 1280 × 720, cu un maxim de aproximativ 24 cadre pe secundă. Dacă se aglomerează rețeaua, aplicația reduce rezoluția sau ritmul transmisiei pentru a proteja vocea. Modul **Economic** păstrează rezoluția redusă.

Un semnal foarte slab al microfonului putea declanșa o alertă chiar când înregistrarea funcționa. Messenger verifică acum dacă semnalul rămâne la zero după încercarea de recuperare. Dacă avertismentul persistă, verifică accesul la microfon în Android și dacă o altă aplicație îl folosește.

## Continuarea unui apel local prin internet

În profilul contactului, deschide **Apeluri prin SimpleX**. Opțiunea **Continuă apelurile Wi-Fi prin internet** este activată implicit. Apelurile SimpleX trebuie configurate pe ambele telefoane Android ARM64. Contactele fără această configurare rămân neschimbate.

Versiunile vechi înregistrau doar activarea opțiunii. Dacă ai dezactivat-o înainte de actualizare, verifică setarea după instalare și dezactiveaz-o din nou dacă dorești. Messenger memorează acum și dezactivarea pentru fiecare contact.

Dacă legătura locală se întrerupe, ambele telefoane permit continuarea și se poate stabili conexiunea WebRTC, conversația continuă fără un nou apel. SimpleX transmite invitația criptată. O conexiune directă poate dezvălui adresa IP interlocutorului. Unele rețele necesită un releu TURN. Traficul video HD poate depăși 100 MB pe minut și poate implica taxe de date mobile.

<p>
<img src="docs/call-0.66.52-dark.png" width="300" alt="Opțiunea activată implicit în tema întunecată">
<img src="docs/call-0.66.52-light.png" width="300" alt="Opțiunea activată implicit în tema luminoasă">
</p>
