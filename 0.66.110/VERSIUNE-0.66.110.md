# Messenger 0.66.110 · Test

[Versiunea GitHub](https://github.com/lwxifer10000/Messenger-/releases/tag/v0.66.110) · [APK semnat](https://github.com/lwxifer10000/Messenger-/releases/download/v0.66.110/Messenger-v0.66.110-arm64-v8a.apk) · [SHA-256](https://github.com/lwxifer10000/Messenger-/releases/download/v0.66.110/SHA256SUMS-0.66.110.txt)

Android 12 sau mai nou · ARM64 · cod 6710 · aceeași cheie de test ca la 0.66.109.

Din **0.66.109**, intră la **Setări → Sistem → Actualizări și informații → Verifică acum** și confirmă instalarea în Android. Păstrează aplicația instalată și codul de recuperare separat de copia criptată. Dacă vii de la o versiune anterioară 0.66.77, salvează separat ciornele și copiile SMS/MMS private din Messenger, deoarece migrarea le elimină.

## Ce s-a schimbat

- **Apeluri de grup experimentale.** În antetul grupului, alege audio sau video, apoi Wi-Fi local sau Internet. Pot participa 3–4 persoane. Pentru internet, fiecare pereche are nevoie de contacte acceptate, asociere SimpleX și WebRTC permis. Conexiunile directe pot dezvălui adresa IP participanților.
- **Participanți și reconectare.** Într-un apel cu trei persoane, inițiatorul poate propune a patra persoană. Ceilalți aprobă înainte de invitație. Messenger încearcă să refacă legăturile WebRTC întrerupte, păstrând starea microfonului și a camerei. Picture-in-Picture se activează manual pe telefoanele compatibile.
- **Înregistrări de grup.** Inițiatorul poate salva local o înregistrare criptată numai după acordul tuturor. Oricine poate retrage acordul. În fila Apeluri, lacătul deschide arhiva după autentificare. Păstrarea implicită este de 7 zile, cu alternative de 1, 14 sau 30 de zile.
- **Apeluri recente.** Fila Apeluri oferă filtre și reapelare pentru apelurile individuale noi. Radarul rămâne în Contacte.
- **Mesagerie și restaurare.** Messenger reia procesarea mesajelor SimpleX după erori temporare, verifică salvarea înainte de recuperarea confirmărilor și retrage asocierile vechi la restaurarea unei copii.

Actualizați toate telefoanele participante. Apelurile de grup folosesc video cu frecvență redusă. Nu sunt acceptate grupurile mari, înlocuirea participanților plecați sau trecerea automată între un apel local și unul prin internet. Verificarea pe dispozitive fizice și auditul independent rămân necesare. Nu folosiți această versiune de test pentru convorbiri sensibile.

## Verificări

- [Compilare ARM64](https://github.com/lwxifer10000/Messenger-/actions/runs/51041807205) și [teste de regresie](https://github.com/lwxifer10000/Messenger-/actions/runs/51041807359).
- În laborator am folosit patru instanțe cu semnale sintetice și am verificat redarea celor trei piste audio din arhiva criptată. [Detalii despre apelurile prin internet](docs/ULTRA_GROUP_INTERNET.md).
- Am comparat identitatea pachetului Android `org.meshchat.messenger`, codul de versiune și certificatul APK cu 0.66.109. Instalarea peste versiunea anterioară și comportamentul pe rețele mobile reale rămân de verificat pe telefoane.

## SHA-256 al APK-ului

```text
4acb993b222ae8ccef0b6acd3b1d0950c26c040b1c9bc6ee88a23ebc134261cc  Messenger-v0.66.110-arm64-v8a.apk
```
