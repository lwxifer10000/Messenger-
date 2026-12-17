# Messenger 0.66.61 · Apeluri HD prin RingRTC

Versiune de test pentru telefoane și tablete Android 12+, cod Android 6661.

| Dispozitiv | Pachet |
| --- | --- |
| Android ARM64, varianta uzuală | [Descarcă APK-ul cu SimpleX și MQTT](https://raw.githubusercontent.com/lwxifer10000/Messenger-/downloads/0.66.61/Messenger-v0.66.61-arm64-v8a.apk) |
| Android ARM pe 32 de biți | [Descarcă APK-ul cu MQTT](https://raw.githubusercontent.com/lwxifer10000/Messenger-/downloads/0.66.61/Messenger-v0.66.61-armeabi-v7a.apk) |

Fă o copie de siguranță a conversațiilor și păstrează codul de recuperare. În 0.66.60 poți verifica actualizările din setări sau poți instala manual APK-ul peste aplicația existentă. Pachetele folosesc aceeași cheie de test și același identificator de aplicație. Pentru a beneficia de îmbunătățiri în ambele direcții, actualizează ambele dispozitive.

## Ce s-a schimbat

- Când sosesc mai multe cadre în timp ce telefonul încă afișează imaginea anterioară, Messenger păstrează ultima imagine pregătită pentru afișare. Scopul este să scadă întârzierea acumulată la redare.
- La stabilirea apelului, Messenger reîncearcă mai repede pe Wi-Fi local dacă lipsește confirmarea. Pe internet adaptează intervalul la întârzierile măsurate ca să evite trimiterile repetate inutile.
- În dreapta sus apare conexiunea locală raportată de RingRTC, când este disponibilă. La reconectare, contorul de cadre primite pornește din nou de la zero.
- Dacă RingRTC semnalează că telefonul tău trimite greu imaginea, apare **Trimitere lentă**. Avertismentul dispare la semnalul de revenire. Nu trebuie să schimbi rezoluția sau să oprești camera.

Rămâne un singur profil de cameră, **HD 720p la maximum 30 FPS**, fără mod Economic. Săgeata în jos arată ritmul de redare a imaginii primite, iar cea în sus, ritmul previzualizării tale. RingRTC adaptează fluxul transmis la rețea și la capacitatea telefoanelor. Pictograma HD nu garantează detaliile primite de interlocutor.

## Cum arată

Capturile folosesc interfața aplicației cu portrete și valori simulate.

<p>
<img src="docs/ringrtc-0.66.61-wifi.png" width="250" alt="Wi-Fi local pe telefon">
<img src="docs/ringrtc-0.66.61-mobile.png" width="250" alt="Indicatorul Trimitere lentă pe date mobile">
</p>

<img src="docs/ringrtc-0.66.61-tablet.png" width="510" alt="Tabletă după revenirea conexiunii">

## Verificare în apel

1. Conectează ambele dispozitive la aceeași rețea Wi-Fi. Pornește un apel și activează camera. Mișcă telefonul încet și schimbă camera. Verifică orientarea și dacă imaginea rămâne în urmă.
2. Încheie apelul. Lasă un dispozitiv pe Wi-Fi și folosește datele mobile pe celălalt. Cu apelurile prin internet activate pentru contact, pornește un apel nou și urmărește indicatorul de conexiune de pe fiecare dispozitiv.
3. Dacă imaginea se blochează, observă direcția afectată, cele două valori FPS, durata și dacă sunetul continuă. Un apel local întrerupt poate necesita reapelare pentru video.

[Conectarea prin internet și opțiunile TURN](VERSIUNE-0.66.59.md#conectare) · [Verificări tehnice](AUDIT-0.66.61.md) · [Sume SHA-256](https://raw.githubusercontent.com/lwxifer10000/Messenger-/downloads/0.66.61/SHA256SUMS-0.66.61.txt)
