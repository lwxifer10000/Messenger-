# Messenger 0.66.114 · Test

[Versiunea GitHub](https://github.com/lwxifer10000/Messenger-/releases/tag/v0.66.114) · [APK semnat](https://github.com/lwxifer10000/Messenger-/releases/download/v0.66.114/Messenger-v0.66.114-arm64-v8a.apk) · [SHA-256](https://github.com/lwxifer10000/Messenger-/releases/download/v0.66.114/SHA256SUMS-0.66.114.txt)

Android 12 sau mai nou · ARM64 · cod 6714 · cheie de test.

Din **0.66.113** deschide **Setări → Sistem → Actualizări și informații → Verifică acum**. Confirmă instalarea în Android fără a dezinstala Messenger. Păstrează o copie criptată și codul de recuperare separat. Verificarea manuală a actualizărilor accesează GitHub direct, inclusiv în Maximum Privacy.

- Secure Vault permite importul și previzualizarea de fotografii, videoclipuri și documente de până la 20 MiB. Conversațiile existente se pot ascunde și reafișa. Burner Rooms acceptă și grupuri.
- Decoy PIN oferă un profil SimpleX separat cu grupuri, notificări opționale și apeluri audio și video individuale sau în grupuri de 2–4 membri. Apelurile au reconectare și Imagine în imagine. Pentru a transmite video cu ecranul blocat activează explicit opțiunea în apel.
- Maximum Privacy adaugă rute Onion pentru text și suport experimental pentru punți obfs4, WebTunnel și Snowflake. Consultă [ghidul Tor](https://github.com/lwxifer10000/Messenger-/blob/v0.66.114/docs/ULTRA_TOR.md) înainte de activare.

**Versiune de test.** Profilul alternativ folosește criptarea SimpleX. Apelurile directe pot dezvălui adresa IP inclusiv membrilor grupului care nu răspund. Android poate suspenda activitatea în fundal. Apelurile pe dispozitive fizice și conectivitatea Tor reală necesită validare. Nu folosi această versiune pentru conversații sensibile.

[Configurarea și limitele profilului alternativ](https://github.com/lwxifer10000/Messenger-/blob/v0.66.114/docs/ULTRA_VAULT.md)

## Verificări

- [Compilare ARM64 și teste JVM](https://github.com/lwxifer10000/Messenger-/actions/runs/51140432618) și [regresii Flutter](https://github.com/lwxifer10000/Messenger-/actions/runs/51140433033).
- Identificatorul org.meshchat.messenger și certificatul APK corespund versiunii 0.66.113. Cele două permisiuni de serviciu adăugate sunt pentru alertele opționale de fundal și pentru menținerea camerei la cerere. Nu acordă singure acces la cameră sau microfon.
- Instalarea pe telefon și apelurile pe dispozitive fizice rămân de verificat. Păstrează aplicația instalată și nu șterge datele.

## SHA-256 al APK-ului

```text
aae3d385be8f685ad013ed00c1328bf86ae17ac84447d5a9113ed5fc998c24bc  Messenger-v0.66.114-arm64-v8a.apk
```
