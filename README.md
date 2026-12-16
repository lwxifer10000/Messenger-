# Messenger 0.64.0

Messenger este o variantă independentă a [Ripplo v0.64.0](https://github.com/Nahida4479/Ripplo/releases/tag/v0.64.0), commit `6bec185b90b9ccffbbca88b218f37b265bbd92eb`, distribuită sub [GNU AGPLv3](LICENSE). Modificările din 16 decembrie 2026 includ numele, traducerea română, identificatorul Android, eliminarea variantei Google Play și separarea pachetelor de actualizare. Autorii și istoricul proiectului original sunt indicați în [documentația originală](README.upstream.md).

## Utilizare pe Android

Aplicația folosește româna când telefonul este în română. Pentru celelalte limbi pornește în engleză. Poți alege manual **Settings → Language → Română**. Notificările Android folosesc limba sistemului.

Identificatorul este `org.meshchat.messenger`. Poți păstra Ripplo instalat. Cele două aplicații au date separate. Pentru a muta istoricul, creează în Ripplo o copie criptată, păstrează codul de recuperare și restaurează copia în Messenger. Restaurarea înlocuiește datele existente în Messenger. Păstrează originalul până când verifici rezultatul.

Varianta Android `full` folosește Bluetooth, Wi-Fi și LoRa fără Google Play Services. Nu include transportul proprietar Nearby Connections sau actualizările Play. Fluxurile de actualizare și verificare a integrității folosesc GitHub. Linkurile web de invitație trimit în continuare la pagina Ripplo. Pentru schimbul direct de contacte poți utiliza codul QR.

## Compilare din surse

Proiectul folosește Flutter 3.50.1, JDK 21, Android SDK 36 și NDK compatibil cu Flutter. Aceste instrumente sunt necesare pentru compilarea obișnuită. Aplicația instalată nu cere cont Google. Numele intern al pachetului Dart, formatul copiilor de siguranță și identificatorii de protocol rămân compatibili cu Ripplo.

```sh
flutter pub get
TZ=Europe/Warsaw flutter test
flutter build apk --release --flavor full
```

Pentru o distribuție proprie configurează semnarea prin variabilele din `android/app/build.gradle`. Folosește aceeași cheie privată pentru actualizările viitoare. Nu include cheia în arhiva surselor. Configurează depozitul de versiuni în `lib/services/app_updater.dart` și în `UpdateEngine.kt` înainte de publicare. Pachetele așteptate au nume precum `Messenger-v0.64.0.apk`. Depozitul original nu publică aceste pachete, iar verificarea față de Ripplo poate indica o versiune modificată.

## APK de test

Pentru a evita acceptarea licenței SDK Android în mediul de lucru, APK-ul de test combină codul Flutter compilat local pentru ARMv7, ARM64 și x86-64 cu bibliotecile native și resursele din [APK-ul full original](https://github.com/Nahida4479/Ripplo/releases/download/v0.64.0/Ripplo-v0.64.0.apk). SHA-256 al fișierului de bază este `d54cfbe6e3478b70d287699abc9588c1a5ebe4051c75c3d33a0702d108f3d52f`.

Am folosit Flutter pentru compilarea kernelului și gen_snapshot pentru bibliotecile libapp.so. Cu Apktool 2.12.1 am adaptat manifestul, resursele și textele native conform modificărilor din surse, am eliminat referința opțională a selectorului foto la GMS și clasele Flutter neutilizate pentru livrarea prin Play. Am eliminat profilurile dexopt ale versiunii originale, am aliniat bibliotecile native la 16 KiB și am semnat cu o cheie locală de test. Compilarea obișnuită din surse generează un fișier diferit. APK-ul de test nu este semnat de autorul Ripplo și nu a fost verificat pe un telefon fizic.
