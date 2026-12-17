# Messenger 0.66.58 pentru telefoane și tablete Android 12+

Versiune de test, cod 6658. Instalează aceeași versiune pe ambele dispozitive pentru apelurile video. Aplicația păstrează numele de pachet `org.meshchat.messenger` și cheia de test din 0.66.57. Fă o copie criptată a conversațiilor și păstrează codul de recuperare. Instalează peste versiunea anterioară, fără să dezinstalezi aplicația.

| Dispozitiv cu Android 12 sau mai nou | Pachet |
| --- | --- |
| Telefon sau tabletă cu Android ARM64, varianta uzuală | [Descarcă ARM64](https://raw.githubusercontent.com/lwxifer10000/Messenger-/downloads/0.66.58/Messenger-v0.66.58-arm64-v8a.apk) |
| Telefon sau tabletă cu Android ARM pe 32 de biți | [Descarcă ARMv7](https://raw.githubusercontent.com/lwxifer10000/Messenger-/downloads/0.66.58/Messenger-v0.66.58-armeabi-v7a.apk) |

Prima trecere de la 0.66.57 se face manual. Versiunile anterioare caută un singur fișier universal. Începând cu 0.66.58, aplicația poate alege pachetul și verifica suma SHA-256 pentru fiecare dintre cele două arhitecturi. Motorul SimpleX inclus este disponibil numai pe ARM64. MQTT rămâne disponibil pe ambele arhitecturi.

## Apeluri cu RingRTC

1. Deschide conversația și pornește apelul. Așteaptă să răspundă cealaltă persoană. Când apare **RingRTC**, motorul a preluat sunetul.
2. Apasă butonul camerei și permite accesul. Fiecare persoană decide când își activează propria cameră. Apasă pe miniatură pentru a schimba imaginea principală.
3. Verifică în dreapta sus tipul conexiunii, rezoluția locală și ritmul cadrelor. Săgeata în jos arată cadrele primite la redare. Cea în sus indică previzualizarea locală. Calitatea la destinație poate fi mai mică.
4. Folosește modul Automat pentru o rezoluție de până la HD 720p și 30 FPS sau modul Economic pentru consum redus.

RingRTC este singurul motor video Android. Apelul începe cu sunetul Messenger pentru negociere. Dacă RingRTC nu se conectează ori conexiunea se schimbă, conversația poate continua doar cu sunet, dacă ruta permite. După o întrerupere poate fi necesar un apel nou pentru a relua imaginea. Bluetooth este disponibil pentru voce. LoRa rămâne destinat mesajelor și datelor mici.

## Conectare

Pe același Wi-Fi, apelul local poate funcționa fără acces la internet. Rețeaua trebuie să permită comunicarea între dispozitive. Pentru test, conectează ambele dispozitive la aceeași rețea locală IPv4 și oprește datele mobile.

Pe rețele diferite, activează **Apeluri prin SimpleX** pentru contact pe ambele dispozitive. Pentru rezerva MQTT este necesar un releu comun și acordul ambelor persoane. Permisiunea pentru MQTT singură nu autorizează schimbul adreselor IP necesar unui apel direct. SimpleX sau MQTT pot transmite invitația și mesajele de control. RingRTC transportă sunetul și imaginea direct sau printr-un releu TURN configurat de utilizator.

În modul direct, interlocutorul poate vedea adresa IP. Aplicația folosește STUN Cloudflare. Unele rețele mobile blochează legătura directă. Pentru o rută prin releu, folosește un server TURN cu TLS și date de acces valide. Opțiunea **Folosește doar releul meu TURN** nu permite trecerea la o conexiune directă dacă releul cade.

Pe o tabletă fără SIM poți folosi Wi-Fi. Numai dispozitivele și abonamentele compatibile permit SMS, MMS și apeluri prin operator. Dacă depinzi de MMS sau RCS, păstrează aplicația SMS implicită până ai verificat compatibilitatea.

## Cum arată

Capturile provin din interfața Flutter a aplicației, cu avataruri și valori simulate. Verificarea unui apel între dispozitive fizice rămâne necesară.

<p>
<img src="docs/ringrtc-0.66.58-wifi.png" width="260" alt="Telefon, Wi-Fi local și interlocutor în prim-plan">
<img src="docs/ringrtc-0.66.58-mobile.png" width="260" alt="Telefon, date mobile și previzualizare în prim-plan">
</p>
<img src="docs/ringrtc-0.66.58-tablet.png" width="530" alt="Tabletă orizontală cu un flux vertical">

[Verificări tehnice și limite](AUDIT-0.66.58.md) · [Sume de control](https://raw.githubusercontent.com/lwxifer10000/Messenger-/downloads/0.66.58/SHA256SUMS-0.66.58.txt)
