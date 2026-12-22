# Messenger 0.66.112 · Test

[Versiunea GitHub](https://github.com/lwxifer10000/Messenger-/releases/tag/v0.66.112) · [APK semnat](https://github.com/lwxifer10000/Messenger-/releases/download/v0.66.112/Messenger-v0.66.112-arm64-v8a.apk) · [SHA-256](https://github.com/lwxifer10000/Messenger-/releases/download/v0.66.112/SHA256SUMS-0.66.112.txt)

Android 12 sau mai nou · ARM64 · cod 6712 · aceeași cheie de test ca la 0.66.111.

Din **0.66.111**, intră la **Setări → Sistem → Actualizări și informații → Verifică acum** și confirmă instalarea în Android. Păstrează aplicația instalată și codul de recuperare separat de copia criptată. Dacă vii de la o versiune anterioară 0.66.77, salvează separat ciornele și copiile SMS/MMS private din Messenger, deoarece migrarea le elimină.

## Ce s-a schimbat

- **Security Status Monitor Premium.** Atinge scutul din antetul conversației pentru a vedea verificarea identității, sesiunea Signal, starea Triple Ratchet și dovada folosirii unei prechei postcuantice de unică folosință. În grup sunt evaluate doar sesiunile acestui telefon cu fiecare membru.
- **Transport și confidențialitate.** Panoul separă disponibilitatea rutelor de confirmările de livrare. Atinge un rând pentru explicații în română sau engleză.
- **Trei profiluri pentru toate conversațiile de pe telefon.** Balanced rămâne implicit. Performance încearcă întâi conexiunea locală directă pentru mesajele text eligibile. Maximum Privacy permite doar mesagerie locală directă. Poți previzualiza efectele înainte de aplicare, inclusiv din Setări → Confidențialitate.

**Important pentru Maximum Privacy.** Tor nu este integrat. Acest profil suspendă SimpleX, XFTP, apelurile și actualizările automate. Mesajele fără o rută permisă așteaptă. Trecerea la alt profil poate relua trimiterea lor. Alertele rămân private, iar vizibilitatea, confirmările de citire și previzualizările automate rămân oprite. Poți verifica manual actualizările.

Versiune de test. Profilurile nu garantează anonimatul. Nu folosi această versiune pentru conversații sensibile.

## Verificări

- [Compilare ARM64 și teste JVM](https://github.com/lwxifer10000/Messenger-/actions/runs/51100155966) și [regresii Flutter](https://github.com/lwxifer10000/Messenger-/actions/runs/51100156042).
- [Dovezi și limite](MASTER_PLAN.md). În laboratorul SMP local, mesajul a rămas în coadă în Maximum Privacy și a fost primit o singură dată după revenirea la Balanced. Schimbarea rețelei a fost simulată.
- Pachetul Android `org.meshchat.messenger` și certificatul APK corespund versiunii 0.66.111. Instalarea peste versiunea anterioară și comportamentul în fundal pe Android și GrapheneOS necesită verificări pe dispozitive fizice.

## SHA-256 al APK-ului

```text
aed00c80059efe33912a2f28af1174c7523742794fd2c2464e02009035f54178  Messenger-v0.66.112-arm64-v8a.apk
```
