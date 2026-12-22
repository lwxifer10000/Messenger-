# Messenger 0.66.109

Android 12+ · ARM64 · 6709 · versiune publică de test

[GitHub Release](https://github.com/lwxifer10000/Messenger-/releases/tag/v0.66.109) · [APK ARM64](https://github.com/lwxifer10000/Messenger-/releases/download/v0.66.109/Messenger-v0.66.109-arm64-v8a.apk) · [SHA-256](https://github.com/lwxifer10000/Messenger-/releases/download/v0.66.109/SHA256SUMS-0.66.109.txt)

## Ce s-a schimbat

- **Bluetooth și Wi-Fi local.** Dacă se pierd atât confirmarea transmisiei directe, cât și confirmarea salvării, Messenger poate cere din nou dovada salvării textului pe dispozitivul destinatarului. Citirea rămâne o confirmare separată.
- **SimpleX.** Un mesaj nou care trebuie procesat din nou după o eroare locală își păstrează propriul termen de reîncercare. Dacă salvarea unei confirmări eșuează, coada criptată poate relua operațiunea.
- **Linkuri.** Înainte de deschidere, Messenger poate avertiza asupra conexiunilor HTTP, adreselor internaționalizate, domeniilor înșelătoare, caracterelor ascunse și unor extensii duble. Verificarea se face local și nu garantează siguranța destinației.

## Actualizare

În **Setări → Sistem → Actualizări și informații → Verifică acum**, confirmă instalarea în Android fără a dezinstala Messenger. Actualizează ambele telefoane pentru noile cereri de confirmare. Păstrează o copie criptată și codul de recuperare separat.

În **Setări → Conexiuni → Rețea → Diagnosticare conexiuni**, secțiunea **Livrare** permite copierea voluntară a unui raport cu contoare și stări. Compară rapoartele de pe ambele telefoane dacă simptomele reapar. O notificare lipsă nu indică singură lipsa mesajului.

## Verificări și limite

- [Regresii Flutter și teste de stres](https://github.com/lwxifer10000/Messenger-/actions/runs/50931391449) și [compilare ARM64 și teste JVM](https://github.com/lwxifer10000/Messenger-/actions/runs/50931391257). Singura diferență între codul pregătit pentru compilare și ramura CI este pasul de colectare a APK-ului nesemnat.
- Am verificat suma artefactului GitHub și a APK-ului din arhivă înainte de semnarea separată. Pachetul Android rămâne `org.meshchat.messenger`, cu același certificat de test ca la 0.66.108 și codul crescut de la 6708 la 6709.
- Pierderea ambelor confirmări a fost simulată pentru BLE și L2CAP. [Auditul livrării](MESSAGE_DELIVERY_AUDIT.md) descrie și verificările pe releu local. Instalarea peste versiunea anterioară și comportamentul Bluetooth pe telefoanele afectate necesită încă [teste pe dispozitive](docs/ULTRA_DEVICE_MATRIX.md).
- [Matricea Ultra](IMPLEMENTATION_MATRIX.md) separă funcțiile implementate de cele planificate. Avertismentele locale pentru linkuri nu includ scanarea generală a fișierelor.

## SHA-256

```text
1cb94de70c3601d7b2d52e60ed023ce6bffcfe3e2cd5f7c4fbc6a5445e56ef73  Messenger-v0.66.109-arm64-v8a.apk
```
