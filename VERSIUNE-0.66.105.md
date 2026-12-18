# Messenger 0.66.105 · build 6705

Versiune de test pentru Android 12 sau mai nou pe ARM64. Baza este versiunea publică 0.66.104, commit `0a16ba8`. Sunt incluse integral cele două serii de modificări până la `9422807` și `be3a8b7`. Rapoartele inițiale păstrează numerele de versiune ale probelor din timpul auditurilor.

[Descarcă APK-ul semnat](https://raw.githubusercontent.com/lwxifer10000/Messenger-/downloads/0.66.105/Messenger-v0.66.105-arm64-v8a.apk) · [Surse](https://raw.githubusercontent.com/lwxifer10000/Messenger-/downloads/0.66.105/Messenger-0.66.105-surse.zip) · [SHA-256](https://raw.githubusercontent.com/lwxifer10000/Messenger-/downloads/0.66.105/SHA256SUMS-0.66.105.txt)

În Messenger, deschide **Setări → Actualizări → Verifică acum** și confirmă instalarea în Android. Păstrează o copie de siguranță criptată și codul de recuperare separat. Dacă vii de la o versiune anterioară 0.66.77, salvează separat ciornele și copiile SMS/MMS private din Messenger, deoarece migrarea le elimină.

## Ce am inclus

- **Chat.** Confirmările automate de citire se limitează la rândurile vizibile. Mesajele din celelalte pagini își păstrează identificatorii de citire în fereastra existentă. O miniatură deteriorată nu mai blochează deschiderea istoricului. O previzualizare se reutilizează numai pentru același atașament.
- **Conexiuni locale.** O eroare la conectarea unui client nu mai oprește acceptarea celorlalți pe LAN, Wi-Fi Direct, Wi-Fi Aware sau BLE L2CAP. Conexiunile eșuate și cele acceptate după oprirea serviciului sunt închise.
- **SimpleX.** Schimbările rutei implicite, ale adreselor, DNS sau accesului la rețea declanșează reevaluarea conexiunilor. Pentru mesajele eligibile se reia automat expedierea cu același identificator. După decriptare, o schimbare de rețea nu mai întrerupe salvarea unui mesaj autorizat. Acceptarea la releu rămâne distinctă de livrarea pe telefon.
- **Apeluri.** Semnalizarea poate aștepta revenirea rutei la acceptare. Aplicația verifică sesiunea și revizia, elimină negocierile ICE depășite și păstrează politica TURN exclusiv. O conexiune care încă transportă media rămâne activă.
- **Copii de siguranță.** După alegerea dosarului, Messenger verifică imediat dacă trebuie creată o copie. Exportul pornește dintr-o imagine coerentă a bazei și verifică fișierul salvat înainte de confirmare. Copia automată precedentă se păstrează până la validarea celei noi. Scrierea întreruptă nu mai poate autentifica o arhivă parțială.
- **Restaurare.** Arhiva este pregătită și validată separat. Exportul și instalarea datelor restaurate sunt serializate. Sesiunile criptografice vechi și parolele TURN nu sunt importate. După restaurare alege din nou dosarul și reconfigurează apelurile. Unele contacte pot necesita refacerea autorizată a rutei SimpleX.

[Remedierile F01–F05](FUNCTIONAL_FIXES.md) · [Matricea funcțională](FUNCTIONAL_TEST_MATRIX.md) · [Cauze, mecanisme și limite](NETWORK_HANDOVER_BACKUP_AUDIT.md)

## Instalare pentru testare

Păstrează separat o copie criptată și codul de recuperare. Deschide APK-ul Release semnat peste instalarea 0.66.104 și confirmă actualizarea în Android. Dacă sistemul o refuză, păstrează instalarea existentă. Dezinstalarea poate șterge datele și cheile. Varianta Debug are alt certificat și este destinată unui mediu separat.

## APK Release

| Proprietate | Rezultat |
|---|---|
| Fișier | `Messenger-v0.66.105-arm64-v8a.apk` · 87.895.518 octeți |
| SHA-256 APK | `ce4b0a4473681b45445acbcd4b1d7f51df0652dc127c29f18b42942a8aed9ff5` |
| Pachet | `org.meshchat.messenger` · ARM64 · SDK minim 31 · țintă 36 |
| Semnatar | Messenger Local Test · APK Signature Scheme v3 |
| SHA-256 certificat | `9fec8def5509917e6a1abb0a018e56691df9f3e034ae832ffd2204306fb532d6` |
| Actualizare verificată la nivel de fișiere | 0.66.104+6704 → 0.66.105+6705 · același pachet, certificat și set de permisiuni |
| Control de conținut | Cele cinci fișiere DEX și cele 11 biblioteci .so au aceleași amprente SHA-256 ca în APK-ul local semnat la încheierea auditului de rețea și backup. Codul Dart compilat și classes4.dex diferă față de APK-ul public 0.66.104. |

## Validarea candidatului

| Stare | Probă | Rezultat și limită |
|---|---|---|
| PASS | Pregătire și analiză | Dependențe offline cu pubspec.lock impus, 20 de fișiere Dart verificate la formatare, analiză fără probleme, 9 teste Python |
| PASS | Flutter | 1.209 teste în 3 min 19 s. Alte 26 de execuții în 2 min 34 s, inclusiv stres, transfer și istoric cu 20.000 de mesaje. Unele cazuri se suprapun. |
| SIMULATED | Rutare | 17 scenarii × 3 configurații × 20 de tranziții. 1.020 de mesaje salvate, livrate și marcate ca citite, 0 pierdute, 0 duplicate observate. Transporturi în memorie și temporizări accelerate. |
| PASS | SimpleX nativ pe Linux, servere private locale | 20 de schimbări injectate, 40 de mesaje unice, 40 de confirmări de livrare și 40 de citire. Mediana pe rundă de două mesaje a fost de 302 ms, interval 257–629 ms. Au trecut și probele offline, invitație la distanță și XFTP. |
| SIMULATED | Reluarea aceluiași apel în Messenger | 20 de reconectări succesive, cu o singură sonerie, în 879–1.239 ms fiecare |
| PASS | WebRTC local cu surse sintetice | 20 de înlocuiri ale canalelor, media în ambele sensuri. Mediana intervalului dintre decodări a fost 422,5 ms audio și 598 ms video. Aceste măsurători privesc laboratorul local. |
| PASS | Arhivă și restaurare pe JVM | Cele 19 teste BackupArchive, BackupFormat, BackupRotation și RestorePolicy includ comparația datelor cu 3.000 de mesaje și un atașament, refuzul codului greșit, erori de integritate și întreruperi. Sunt incluse în totalul JVM. |
| PASS | Gradle Release și verificări APK | Compilare ARM64, 268 teste JVM executate din nou, integritate ZIP, semnătură, manifest, ELF, aliniere 16 KiB și amprenta SimpleX verificate. Android Lint a raportat 0 erori, 62 de avertismente și 3 sugestii. |
| PASS | Gradle Debug ARM64 | 268 teste JVM, semnătură Debug verificată, conținutul Dart corespunde fișierului app.dill de 125.218.936 octeți |
| BLOCKED | Android pe dispozitiv | ADB nu a găsit telefoane. Nu este disponibil un emulator Android. Instalarea peste versiunea publică, pornirea, păstrarea datelor, folderele SAF, Keystore și restaurarea pe alt telefon rămân de validat. |

## Ce trebuie verificat pe telefoane

1. Instalează Release peste 0.66.104 pe două telefoane de test. Verifică identitatea, istoricul și contactele, apoi o pereche cu rută SimpleX autorizată înainte de separare. Internetul singur nu poate crea o asociere autentificată între persoane care nu au schimbat încă rutele.
2. Încearcă Wi-Fi sau Bluetooth către date mobile cu unul și cu ambele telefoane, inclusiv în fundal și cu ecranul blocat. Verifică mesajele și confirmările la ambele capete.
3. Urmărește audio și video în ambele sensuri, inclusiv cu microfonul sau camera oprite, căști și releu TURN/TLS. Probele locale nu măsoară comportamentul unui operator mobil.
4. Verifică prima copie și exportul separat cu un furnizor real de documente Android. Testează anularea, lipsa spațiului, restaurarea și refacerea sesiunilor pe Android standard și GrapheneOS, folosind date de test.

## Reproducerea verificărilor

După pregătirea SDK-ului și a bibliotecilor native conform README, setează în android/local.properties aceleași valori pentru versiune și build ca în pubspec.yaml dacă folosești Gradle direct. Comenzile de mai jos presupun dependențe deja disponibile local și Gradle 9.5.0. Semnarea Release folosește cheia de test existentă, care nu este inclusă în pachetul sursă.

```sh
flutter pub get --offline --enforce-lockfile
flutter analyze --no-pub
flutter test --no-pub -j 3 -r expanded
flutter test --no-pub -j 1 -r expanded tool/network_handover_test.dart test/i18n_test.dart tool/transfer_stress_test.dart tool/reliability_soak_test.dart
python3 -B -m unittest discover -s tool -p 'test_*.py'
(cd android && gradle --offline -Ptarget-platform=android-arm64 :app:testFullReleaseUnitTest --rerun :app:lintFullRelease :app:assembleFullRelease)
(cd android && gradle --offline -Ptarget-platform=android-arm64 :app:testFullDebugUnitTest --rerun :app:assembleFullDebug)
python3 tool/verify_signed_update.py Messenger-v0.66.104-arm64-v8a.apk Messenger-v0.66.105-arm64-v8a.apk
```

Condițiile pentru testele SimpleX native și WebRTC sunt în [raportul de rețea](NETWORK_HANDOVER_BACKUP_AUDIT.md). Arhiva locală de verificări 0.66.105 conține rezultatele acestei rulări și inventarul CycloneDX. Testele reale cu două telefoane rămân deschise.
