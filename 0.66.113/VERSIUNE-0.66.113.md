# Messenger 0.66.113 · Test

[Versiunea GitHub](https://github.com/lwxifer10000/Messenger-/releases/tag/v0.66.113) · [APK semnat](https://github.com/lwxifer10000/Messenger-/releases/download/v0.66.113/Messenger-v0.66.113-arm64-v8a.apk) · [SHA-256](https://github.com/lwxifer10000/Messenger-/releases/download/v0.66.113/SHA256SUMS-0.66.113.txt)

Android 12 sau mai nou · ARM64 · cod 6713 · aceeași cheie de test ca la 0.66.112.

Din **0.66.112**, intră la **Setări → Sistem → Actualizări și informații → Verifică acum** și confirmă instalarea în Android. Păstrează aplicația instalată și codul de recuperare separat de copia criptată. Dacă vii de la o versiune anterioară 0.66.77, salvează separat ciornele și copiile SMS/MMS private din Messenger, deoarece migrarea le elimină.

## Ce s-a schimbat

- **Tor nativ pe Android ARM64**, fără aplicație Tor separată. Din scutul conversației sau din Setări → Confidențialitate, selectează Maximum Privacy, activează SimpleX prin Tor și aplică profilul tuturor conversațiilor. SimpleX necesită activare separată și o rută asociată.
- **Rutare experimentală.** Messenger verifică circuitul și configurația proxy înainte de pornirea SimpleX. Când Tor nu este disponibil, mesajele fără rută permisă rămân în coadă. La reconectare, expedierea lor poate fi reluată automat.
- Maximum Privacy păstrează implicit mesageria locală. Rutele locale directe rămân permise. Apelurile, transferurile XFTP noi și actualizările automate rămân suspendate. Verificarea manuală a actualizărilor nu trece prin Tor.

Versiune de test. Tor nu garantează anonimatul. Circuitul Tor și schimbarea rețelei pe dispozitive fizice necesită validare. Nu folosi această versiune pentru conversații sensibile.

## Verificări

- [Compilare ARM64 și teste JVM](https://github.com/lwxifer10000/Messenger-/actions/runs/51109912297) și [regresii Flutter](https://github.com/lwxifer10000/Messenger-/actions/runs/51109912563).
- Pachetul Android org.meshchat.messenger și certificatul APK corespund versiunii 0.66.112. Instalarea și actualizarea pe telefon, traficul Tor real și funcționarea în fundal necesită verificări pe Android și GrapheneOS.
- [Activare și limite](docs/ULTRA_TOR.md). În laborator am folosit două instanțe SimpleX și un proxy SOCKS5 controlat. Mesajul a rămas în coadă la refuzul proxy-ului și a fost livrat o singură dată după reconectare.

## SHA-256 al APK-ului

```text
c8c3c5df4e84074ad41e71ccd43ef455148e6066bc20422a9faca582fa8ee3c8  Messenger-v0.66.113-arm64-v8a.apk
```
