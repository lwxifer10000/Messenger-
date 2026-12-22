# Messenger Ultra — verificări locale după 0.66.114

Ramură `ultra/native-routes`, bază de lucru `f15b126`. Pachetul Android rămâne `org.meshchat.messenger`, versiunea de lucru 0.66.114+6714. Această etapă nu are tag sau versiune publicată.

## Probleme și remedieri

| ID | Simptom și cauză | Modificare | Probă și limită |
|---|---|---|---|
| XF-1 | Salvarea fișierului XFTP preceda scrierea în coada de confirmări. La eșecul cozii, starea xfSaved oprea orice reluare. | Înregistrarea salvată include xfReceiptPending. La redeschiderea istoricului, mesajul rămâne în fereastra activă și revine în coada SMP pentru contactul și canalul cunoscute. Încercările eșuate sunt distanțate. | test/xftp_receipt_test.dart acoperă trei puncte de eșec. tool/simplex/xftp_receipt_recovery_test.dart trece de la stare salvată la confirmare în două nuclee cu SMP simulat. Nu acoperă moartea procesului Android sau repararea retroactivă a rândurilor vechi fără marcaj. |
| XF-2 | Un bloc deteriorat după descărcare putea fi descoperit abia după ce date anterioare ajungeau la furnizor. | XftpFile.export verifică integral fișierul, derulează descriptorul și decriptează din nou pe blocuri. | XftpFileTest verifică exportul și refuzul ultimului bloc corupt fără a deschide fluxul destinație. SAF real rămâne de testat. |
| BR-1 | Confirmările puteau fi amânate de o eroare de scriere pe alt transfer. Progresul indica trimitere și după confirmarea tuturor fragmentelor. | BriarWindow înregistrează confirmările înaintea noilor scrieri. Pauza se memorează pentru fiecare transfer. Datele deja în tranzit pot ajunge în pauză. | test/native_nostr_test.dart acoperă reluarea cu sau fără pauză, confirmare târzie, renegocierea extensiei și indecșii lipsă. Extensie Messenger de 1 MiB între două instanțe compatibile. |
| SV-1 | Întreruperea ștergerii după pierderea indexului putea lăsa conținut criptat fără referință. | Metadatele devin marcaj autentificat înainte de ștergerea conținutului. Următoarea listare autorizată termină operația. | test/private_vault_test.dart simulează întreruperea la fiecare ștergere și verifică fișierul vecin. Datele fără marcaj din versiuni anterioare nu sunt șterse automat. |
| TG-1 | Documentele se puteau exporta fără verificare locală. | Verificare înainte de salvare, blocarea unor nume mascate și arhive periculoase, confirmare la avertismente. Se reverifică accesul la seif după dialog. | test/file_guard_test.dart include 2 000 de mutații deterministe și trunchieri. test/document_view_test.dart verifică anulare, blocarea seifului și continuare. Pentru XFTP și fluxurile directe mari se verifică doar numele la acțiunea din UI. |
| UP-1 | Verificarea APK-ului separat nu detecta un URL temporar publicat sau un marcaj ABI lipsă. | tool/check_update_assets.py compară metadatele, canalul, asset-urile, URL-urile, dimensiunile, SHA-256 și notele. | Verificat offline pe ciorna și răspunsul public 0.66.114. URL-urile untagged sunt permise doar cu --draft. |

## Validare înainte de distribuire

1. Rulează analiza și testele Flutter pe o copie fixă. Verifică separat testele din tool și testele JVM. Folosește date sintetice pe Android standard și GrapheneOS, inclusiv blocare, repornire, fundal și întreruperea rețelei.
2. Verifică pe telefoane reale două transferuri Briar concurente, ACK pierdut, pauză, reconectare și finalizarea numai după verificarea hash-ului. Clientul Briar oficial nu implementează extensia de fragmentare. Verifică separat interoperabilitatea nativă a grupurilor și Tor.
3. Verifică restabilirea accesului la backup și mesajele SimpleX pe dispozitivul afectat. Repetă cu spațiu insuficient la salvarea cozii XFTP. Verifică retrimiterea confirmării după încărcarea conversației. Nu interpreta acceptarea la releu drept confirmare de la destinatar.
4. După îndeplinirea criteriilor din MASTER_PLAN, verifică publicarea cu `python3 tool/check_update_assets.py --draft draft.json APK SHA256SUMS`, apoi cu fișierele descărcate și JSON public fără --draft. Folosește --beta doar pentru prerelease. Verifică separat semnătura și progresia versiunii cu `tool/verify_signed_update.py`. Nu publica artefactul local de verificare.

## Limite de produs

Rămân deschise cerințele nemarcate ca finalizate din IMPLEMENTATION_MATRIX.md, inclusiv validarea Session cu infrastructură reală, interoperabilitatea completă Briar, distribuția Nostr, profilurile și rutarea completă, AI, integrarea modelelor locale, carantina dedicată, reputația opțională, transferurile de 5 GB, vizualizatoarele, media și testele pe dispozitive. Această etapă nu reprezintă un audit independent de securitate.

## Dovezi din mediul de lucru

- Flutter 3.50.1, Dart 3.14.0, JDK 21, Gradle 9.5.0. flutter analyze --no-pub fără constatări pe aplicație. Dependențe locale preexistente. Spațiu disponibil pe volumul surselor sub 3 MiB. Compilarea s-a făcut într-o copie temporară din memorie, cu compararea surselor Dart și Kotlin modificate.
- La prima rulare extinsă, două teste de întrerupere adăugate în timp ce compilatorul folosea încă versiunea anterioară a seifului au eșuat. Cele două puncte de întrerupere au trecut în rularea separată și în suita completă recompilată. Testele au folosit stocare în memorie.
- flutter test --no-pub -j 1 -r expanded a încărcat 144 fișiere. 1 358 teste trecute, o eroare în inventarul de traduceri. Cele patru chei adăugate în ambele limbi lipseau din lista explicită newKeys. După actualizarea inventarului, toate cele șase teste din test/i18n_test.dart au trecut, inclusiv comparația cheilor și a textelor distincte. Nu se însumează reluările.
- Cele 23 de teste din tool/network_handover_test.dart, tool/transfer_stress_test.dart, tool/call_video_stress_test.dart, tool/history_stress_test.dart și tool/reliability_soak_test.dart au trecut. La 17 tranziții × 3 configurații de capete × 20 de repetări, toate cele 1 020 de mesaje au fost salvate, confirmate și citite, fără duplicare în istoricul final. Timpul simulat până la confirmare a avut mediana 32 ms și intervalul 10–153 ms. Transporturi în memorie. Nu sunt latențe de rețea fizică. În testul scurt de reziliență, 83 de cicluri în 12 secunde și coada finală goală. Istoric sintetic de 20 000 mesaje, 120 deplasări în fereastră.
- Testul distinct tool/simplex/xftp_receipt_recovery_test.dart a trecut. Metoda de test pornește după verificarea fișierului. Nu a trecut un fișier printr-un releu public.
- 291 teste JVM în 52 de suite Gradle, zero omise, zero erori. Patru teste XftpFileTest rulate și independent. Cele 14 teste Python de descoperire în tool au trecut. Verificarea Java a politicii URL Android prin CheckReleaseSource a trecut.
- apksigner a verificat semnătura APK-ului arhivat 0.66.114, iar SHA-256 a coincis cu VERSIUNE-0.66.114.md. Verificarea URL, marcaj ABI, dimensiune și hash pentru cele două fișiere s-a făcut pe metadate istorice de ciornă și versiune publică. Nu este dovada disponibilității rețelei sau a unei noi versiuni. Fluxul CI produce un APK nesemnat. Variabila de semnare Gradle nu este configurată în acest mediu.
- ADB nu a enumerat dispozitive și /dev/kvm nu este disponibil. Instalarea și actualizarea reală, SAF, Android Keystore, Doze, Tor public, Session și verificările pe perechea afectată sunt blocate sau netestate.

## APK local de verificare

Gradle :app:testFullReleaseUnitTest și :app:assembleFullRelease au trecut. Candidatul local nesemnat ARM64 are SHA-256 `059ee388f29d217f1c3b9e5c6888075db59e730d762171b0f03e97112747f05d`. Verificări trecute pentru CRC, zipalign 16 KiB, segmentele ELF, bibliotecile necesare, hash-urile selectate Session, Nostr și JNA, prezența claselor native în DEX și absența integrării cu agenda și telefonia în manifest și APK. [Inventarul CycloneDX](ULTRA_UNPUBLISHED.cdx.json) include 327 componente din intrările APK, dependențele Dart și Gradle, inclusiv graful rezolvat fullReleaseRuntimeClasspath. Inventarul este exclusiv pentru acest APK nesemnat. Nu reprezintă un raport de vulnerabilități.

Nu există o nouă versiune instalabilă peste 0.66.114. Nu s-au efectuat push, tag, publicare, semnare sau modificări ale identificatorului ori versiunii.
