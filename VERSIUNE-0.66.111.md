# Messenger 0.66.111 · Test

[Versiunea GitHub](https://github.com/lwxifer10000/Messenger-/releases/tag/v0.66.111) · [APK semnat](https://github.com/lwxifer10000/Messenger-/releases/download/v0.66.111/Messenger-v0.66.111-arm64-v8a.apk) · [SHA-256](https://github.com/lwxifer10000/Messenger-/releases/download/v0.66.111/SHA256SUMS-0.66.111.txt)

Android 12 sau mai nou · ARM64 · cod 6711 · aceeași cheie de test ca la 0.66.110.

Din **0.66.110**, intră la **Setări → Sistem → Actualizări și informații → Verifică acum** și confirmă instalarea în Android. Păstrează aplicația instalată și codul de recuperare separat de copia criptată. Dacă vii de la o versiune anterioară 0.66.77, salvează separat ciornele și copiile SMS/MMS private din Messenger, deoarece migrarea le elimină.

## Ce s-a schimbat

- **Administrarea grupului.** Atinge numele grupului, apoi meniul unui membru. Administratorul poate atribui roluri, adăuga și elimina membri, interzice accesul și stabili cine poate scrie. Moderatorii pot propune acțiuni în limitele permisiunilor primite.
- **Restricții temporare.** Un membru restricționat poate citi, dar nu poate publica, reacționa sau participa la apeluri. Duratele pornesc de la 5 minute și ajung la 30 de zile. Administratorul poate ridica restricția mai devreme.
- **Moderarea mesajelor.** Ține apăsat un mesaj text pentru a-l edita sau ascunde, dacă ai permisiunea. Autorul inițial rămâne identificat, iar intervenția este atribuită separat. Ascunderea nu șterge copiile deja făcute.
- **Transferul administrării.** Alege „Transferă administrarea” din meniul unui membru eligibil. Acesta acceptă explicit în profilul grupului. După renunțarea administratorului anterior, activarea succesorului așteaptă confirmările celorlalte dispozitive.
- **Restaurarea permisiunilor.** După importul unei copii, grupul rămâne temporar în modul de citire. În profilul grupului poți relua verificarea drepturilor și a restricțiilor.

**Funcții experimentale. Actualizați toate telefoanele din grup.** Versiunile anterioare pot ignora restricțiile. Dacă un dispozitiv se pierde în timpul transferului, grupul poate rămâne fără administrator activ. Recuperarea administratorului sau confirmarea schimbării sale cere răspunsuri concordante de la toți ceilalți membri, minimum doi. În grupurile cu două persoane, cu liste diferite sau cu toate dispozitivele restaurate simultan, verificarea poate rămâne blocată. Nu folosiți această versiune de test pentru conversații sensibile.

## Verificări

- [Compilare ARM64 și teste JVM](https://github.com/lwxifer10000/Messenger-/actions/runs/51085700452) și [regresii Flutter](https://github.com/lwxifer10000/Messenger-/actions/runs/51085520607).
- [Ghidul rolurilor și limitele recuperării](docs/ULTRA_GROUP_ROLES.md). Transferul după readmiterea unui membru a fost verificat printr-un releu SMP local cu patru instanțe. Restaurarea a fost simulată cu date de test.
- Am comparat pachetul Android `org.meshchat.messenger`, codul de versiune și certificatul APK cu 0.66.110. Instalarea peste versiunea anterioară și importul unei copii pe un telefon nou rămân de verificat pe dispozitive fizice.

## SHA-256 al APK-ului

```text
1a8b55d0efb51eee0df91489c63a76b5d9bca1ed5d44681764f311647f7f8ad2  Messenger-v0.66.111-arm64-v8a.apk
```
