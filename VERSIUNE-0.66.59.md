# Messenger 0.66.59 pentru telefoane și tablete Android 12+

Versiune de test, cod 6659. Instalează aceeași versiune pe ambele dispozitive pentru apelurile video. Aplicația păstrează numele de pachet `org.meshchat.messenger` și cheia de test din 0.66.58. Fă o copie criptată a conversațiilor și păstrează codul de recuperare. Instalează peste versiunea anterioară, fără să dezinstalezi aplicația.

| Dispozitiv cu Android 12 sau mai nou | Pachet |
| --- | --- |
| Telefon sau tabletă cu Android ARM64, varianta uzuală | [Descarcă ARM64](https://raw.githubusercontent.com/lwxifer10000/Messenger-/downloads/0.66.59/Messenger-v0.66.59-arm64-v8a.apk) |
| Telefon sau tabletă cu Android ARM pe 32 de biți | [Descarcă ARMv7](https://raw.githubusercontent.com/lwxifer10000/Messenger-/downloads/0.66.59/Messenger-v0.66.59-armeabi-v7a.apk) |

În 0.66.58 poți verifica actualizările din aplicație. Pentru versiuni mai vechi, instalează manual APK-ul potrivit peste aplicația existentă. Varianta ARM64 include motorul SimpleX. Ambele variante acceptă MQTT.

## Apeluri RingRTC cu un singur profil HD

1. Deschide conversația și pornește apelul. Când apare **RingRTC**, motorul a preluat sunetul.
2. Apasă butonul camerei și permite accesul. Messenger solicită exclusiv **1280 × 720 la maximum 30 FPS**. Aplicația preferă o cameră care poate susține 30 FPS. Dacă pe partea aleasă nu există o cameră cu formatul HD, conversația continuă cu sunet.
3. Verifică indicatorul din dreapta sus. El arată conexiunea, profilul HD și cadrele redate pe dispozitiv. Săgeata în jos reprezintă imaginea interlocutorului, iar cea în sus reprezintă previzualizarea ta. Indicatorul nu mai este buton. Modurile Automat și Economic au fost eliminate.
4. Apasă pe miniatură pentru a o aduce în prim-plan. Butonul cu săgeți schimbă camera, păstrând sesiunea video și suprafața de redare. Android poate întrerupe scurt captura la schimbarea senzorului.

HD este profilul camerei și dimensiunea suprafeței de redare. În timpul unui apel, RingRTC poate reduce temporar rezoluția codificată, debitul sau numărul de cadre în funcție de rețea și dispozitiv. Indicatorul local nu confirmă rezoluția primită la celălalt capăt. Folosirea exclusivă a profilului HD poate crește consumul de date și baterie.

RingRTC este singurul motor video. Vocea Messenger rămâne disponibilă pentru negociere, Bluetooth și recuperare, în limita conexiunii. La o întrerupere a rețelei, poate fi necesar un apel nou pentru a relua imaginea.

## Conectare

Pe același Wi-Fi, apelul local poate funcționa fără acces la internet. Rețeaua trebuie să permită comunicarea între dispozitive. Pentru test, conectează ambele dispozitive la aceeași rețea locală IPv4 și oprește datele mobile.

Pe rețele diferite, activează **Apeluri prin SimpleX** pentru contact pe ambele dispozitive. Pentru rezerva MQTT este necesar un releu comun și acordul ambelor persoane. Permisiunea pentru MQTT singură nu autorizează schimbul adreselor IP necesar unui apel direct. SimpleX sau MQTT pot transmite invitația și mesajele de control. RingRTC transportă sunetul și imaginea direct sau printr-un releu TURN configurat de utilizator.

În modul direct, interlocutorul poate vedea adresa IP. Aplicația folosește STUN Cloudflare. Unele rețele mobile blochează legătura directă. Pentru o rută prin releu, folosește un server TURN cu TLS și date de acces valide. Opțiunea **Folosește doar releul meu TURN** nu permite trecerea la o conexiune directă dacă releul cade.

Pe o tabletă fără SIM poți folosi Wi-Fi. Numai dispozitivele și abonamentele compatibile permit SMS, MMS și apeluri prin operator. Dacă depinzi de MMS sau RCS, păstrează aplicația SMS implicită până ai verificat compatibilitatea.

## Cum arată

Capturile provin din interfața Flutter a aplicației, cu avataruri și valori simulate. Verificarea unui apel între dispozitive fizice rămâne necesară.

<p>
<img src="docs/ringrtc-0.66.59-wifi.png" width="260" alt="Telefon, Wi-Fi local și interlocutor în prim-plan">
<img src="docs/ringrtc-0.66.59-mobile.png" width="260" alt="Telefon, date mobile și previzualizare în prim-plan">
</p>
<img src="docs/ringrtc-0.66.59-tablet.png" width="530" alt="Tabletă orizontală cu un flux vertical">

[Verificări tehnice și limite](AUDIT-0.66.59.md) · [Sume de control](https://raw.githubusercontent.com/lwxifer10000/Messenger-/downloads/0.66.59/SHA256SUMS-0.66.59.txt)
