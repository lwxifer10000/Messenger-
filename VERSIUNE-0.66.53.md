# Messenger 0.66.53 · Video adaptiv până la 4K UHD

[Descarcă APK-ul de test](https://raw.githubusercontent.com/lwxifer10000/Messenger-/downloads/0.66.53/Messenger-v0.66.53.apk) · [SHA-256](https://raw.githubusercontent.com/lwxifer10000/Messenger-/downloads/0.66.53/SHA256SUMS-0.66.53.txt) · [Surse](https://github.com/lwxifer10000/Messenger-/tree/v0.66.53) · [Audit](AUDIT-0.66.53.md)

Fă o copie de siguranță înainte de instalare. **Actualizați ambele telefoane** pentru rezoluțiile de peste 720p. Acestea necesită Android 10 sau mai recent, cameră compatibilă și accelerare hardware H.264. Pentru SimpleX, versiunea Android necesită ARM64.

## Cum citești indicatorul

În dreapta sus apar tipul conexiunii, modul video și rezoluția pe care o transmiți. Pe internet, indicatorul include ruta WebRTC sau MQTT când este identificată. Pe o legătură locală poți vedea Wi-Fi LAN, Wi-Fi Direct sau Wi-Fi Aware.

**↓** arată câte cadre primești pe secundă. **↑** arată câte cadre trimiți pe secundă. Valorile se actualizează aproximativ o dată pe secundă. Pot fi diferite chiar când ambele telefoane sunt pe aceeași rețea. Dacă ai camera oprită și interlocutorul transmite video, vezi în continuare conexiunea și FPS.

<p>
<img src="docs/call-0.66.53-dark.png" width="300" alt="Indicator în tema întunecată, date mobile și WebRTC">
<img src="docs/call-0.66.53-light.png" width="300" alt="Indicator în tema luminoasă, date mobile și MQTT">
</p>

Capturile folosesc valori simulate pentru a ilustra interfața.

## Ce face modul Automat

| Treaptă | Rezoluție |
|---|---|
| SD | 640 × 360 sau 640 × 480 |
| HD | 1280 × 720 |
| Full HD | 1920 × 1080 |
| 2K QHD | 2560 × 1440 |
| 4K UHD | 3840 × 2160 |

Messenger verifică separat fiecare direcție a apelului. Pentru a urca peste HD, telefonul tău trebuie să poată captura și comprima imaginea la acea rezoluție, iar celălalt telefon trebuie să o poată reda. Aplicația verifică și stabilitatea legăturii, întârzierea, ritmul de trimitere și răspunsurile primite de la celălalt telefon. Poate sări peste o treaptă pe care camera nu o oferă. La schimbarea rezoluției, Android poate întrerupe scurt imaginea în timpul reconfigurării camerei.

Dacă legătura slăbește, Messenger reduce calitatea și poate coborî sub SD pentru a proteja sunetul. Pe telefoanele mai vechi și în apelurile cu versiunile precedente se păstrează transmisia de până la 720p. Rezoluția și ritmul de până la aproximativ 24 FPS depind de dispozitive și de rețea.

**Apasă pe indicator** pentru a comuta între Automat și Economic. Modul Economic reduce calitatea transmisiei tale. La 4K, o țintă de 8,5 Mbps înseamnă aproximativ 64 MB pe minut într-o singură direcție, înaintea costului suplimentar al protocolului. Folosește o rețea fără limită de trafic sau activează Economic pe ambele telefoane dacă ai puține date mobile.
