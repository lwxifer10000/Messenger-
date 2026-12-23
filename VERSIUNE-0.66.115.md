# Messenger 0.66.115 · Test

[Versiunea GitHub](https://github.com/lwxifer10000/Messenger-/releases/tag/v0.66.115) · [APK semnat](https://github.com/lwxifer10000/Messenger-/releases/download/v0.66.115/Messenger-v0.66.115-arm64-v8a.apk) · [SHA-256](https://github.com/lwxifer10000/Messenger-/releases/download/v0.66.115/SHA256SUMS-0.66.115.txt)

Android 12 sau mai nou · ARM64 · cod 6715 · cheie de test.

Din **0.66.114** deschide **Setări → Sistem → Actualizări și informații → Verifică acum**. Confirmă instalarea în Android fără a dezinstala Messenger. Păstrează o copie criptată și codul de recuperare separat. Verificarea manuală a actualizărilor accesează GitHub direct, inclusiv în Maximum Privacy.

- SimpleX rămâne ruta principală prin internet. Nostr este o rezervă opțională pentru texte individuale între contacte verificate. Configurați același releu WSS și verificați reciproc cheile publice. Configurarea trebuie refăcută după repornire. Releul poate vedea IP-ul și metadatele. Maximum Privacy blochează ruta directă Nostr.
- Verificările Nostr se răresc în repaus. Serviciul de recepție poate relua activitatea după repornirea telefonului, în limitele Android. Confirmarea de livrare necesită salvarea mesajului de către destinatar.
- Am eliminat SDK-ul Session și am păstrat Bramble, Tor, Wi-Fi, Bluetooth și LoRa. Integrarea Briar rămâne experimentală.
- Am îmbunătățit recuperarea confirmărilor XFTP și verificările locale la exportul atașamentelor.

**Versiune de test.** Nu folosi această versiune pentru conversații sensibile. Validarea pe două telefoane, inclusiv în Doze și pe GrapheneOS, rămâne deschisă. Consumul bateriei nu a fost măsurat pe dispozitive fizice.

## Verificări

- [Compilare ARM64 și teste JVM](https://github.com/lwxifer10000/Messenger-/actions/runs/51204966371) și [regresii Flutter](https://github.com/lwxifer10000/Messenger-/actions/runs/51204966251) pentru 775d2f3.
- Identificatorul org.meshchat.messenger și certificatul APK corespund versiunii 0.66.114. Nu sunt permisiuni noi. Instalarea pe telefon rămâne de verificat.

## SHA-256 al APK-ului

```text
b9b44848546acc02e32cef8c8032ef27ecb1c496fe7344352b329ee3be89eb2a  Messenger-v0.66.115-arm64-v8a.apk
```
