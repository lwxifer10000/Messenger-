# Messenger Signature 0.66.118 · audit funcțional local

Baza verificată este commitul `20bae3ee4ceac96b13ceb509a20b8ccf81a6f6e1`, versiunea `0.66.118+6718`. Remedierile sunt locale. Au rămas intacte versiunea, identificatorul aplicației, cheile, stocarea, transporturile și politica de securitate.

## Domeniu și metodă

Am inventariat recursiv cele 72 de fișiere Dart din `lib/ui`, plus `lib/app_shell.dart` și `lib/navigation_stack.dart`. Inventarul de componente din [SIGNATURE_UI.md](SIGNATURE_UI.md) este completat de un CSV cu 524 de apariții ale parametrilor de interacțiune, inclusiv 411 `onTap`, 49 `onChanged` și 31 `onDismiss`. Acestea sunt referințe în sursă. Un singur parametru poate genera acțiuni pentru fiecare membru sau mesaj, iar alte acțiuni se transmit pozițional. Numărul nu măsoară câte butoane au fost apăsate.

Testele de widget folosesc componentele aplicației cu date sintetice și servicii de test. Am verificat apelarea acțiunilor, schimbarea stării, închiderea și revenirea, dimensiunile, arborele semantic Flutter și comparațiile cu imaginile de referință. Nu am înlocuit imaginile de referință. Testele de integrare a serviciilor folosesc și simulări locale.

## Probleme și remedieri

| ID | Reproducere și efect | Remediere locală | Test de regresie |
|---|---|---|---|
| SIG-01 | În chat direct sau grup, comanda de accesibilitate pentru monitor nu avea acțiunea tap. Atingerea obișnuită funcționa. | În `security_monitor.dart`, capsula are un nod semantic propriu și folosește aceeași funcție de deschidere. | `session_key_badge_test.dart` activează monitorul prin API-ul semantic, verifică panoul și absența navigării la profil. |
| SIG-02 | În modul peisaj 780 × 360, cu font la 145% și tastatură simulată, citatul depășea spațiul cu 6,8 px, iar două atașamente cu 17 px. | În `conversation_view.dart`, previzualizările pot derula în spațiul disponibil. Bara de scriere rămâne separată. | `views/signature_layout_test.dart` verifică cinci scene la patru dimensiuni. `views/chat_view_golden_test.dart` verifică aspectul normal. |
| SIG-03 | Pe hartă la 740 × 340, după mărire, controlul de recentrare dispărea sub pragul de 150 dp. | În `radio_atlas.dart`, harta rezervă înălțimea celor trei comenzi și marginile lor. | `radio_atlas_test.dart` mărește și readuce zoomul la valoarea inițială fără cerere GPS. |
| SIG-04 | Eliminarea unui atașament avea o țintă tactilă de numai 20 × 20 dp. | `conversation_view.dart` păstrează simbolul compact într-o zonă activă de 48 × 48 dp. | `composer_panel_test.dart` deschide și închide panoul, verifică dimensiunea, apasă și verifică eliminarea din ciornă. |
| SIG-05 | Eticheta era repetată în meniul contextual, pe tabul activ și în selectoarele segmentate. | `shared_widgets.dart` păstrează o singură sursă de text pentru fiecare etichetă. | `views/signature_menus_test.dart` și `ui/signature_controls_test.dart` verifică etichetele și comanda transmisă. |
| SIG-06 | Panoul comun declara o acțiune goală în interior, iar zona exterioară de închidere nu avea etichetă. | Zona interioară oprește atingerea fără un buton fals. Zona exterioară are denumire în română și engleză. | `ui/signature_controls_test.dart` numără acțiunile, apasă în spațiul gol și activează confirmarea și închiderea. `i18n_test.dart` verifică ambele traduceri. |

## Acoperire funcțională

| Zonă | Dovezi și limite |
|---|---|
| Navigație și blocare | `app_smoke_test.dart` verifică apăsare, glisare, revenire, intrare în conversație și blocarea accesului la conținut. Testul nou verifică cele patru destinații din fiecare stare de selecție. |
| Setări | `views/settings_navigation_test.dart` deschide și închide cele 13 panouri în română și engleză la 320 × 680 și font 140%. Include profil, securitate, conversații, notificări, apeluri, avansate, aspect, rețea, radio, alimentare, backup, despre și dezvoltator. Ultimul este activat numai în datele testului. Sunt verificate și reîncărcarea preferințelor de aspect, comanda radio și modul de consum. |
| Conversații și grupuri | `message_actions_test.dart`, `membership_ui_test.dart`, `composer_panel_test.dart` și `chat_location_test.dart` acoperă selecția, fixarea, reacțiile, răspunsul, arhivarea, notificările, atașamentele, locația și confirmări de administrare. |
| Apeluri | `components/call_controls_test.dart`, `views/group_call_test.dart` și testele de istoric verifică acțiuni de apel, ținte tactile și stări ale comenzilor. Nu demonstrează fluxuri media între două telefoane. |
| Contacte și radio | Testele pentru invitații, adăugare, radar, cele patru intrări radio, selectorul de stații, hartă și alerte folosesc date locale. Captarea QR, senzorii și conectarea la hardware rămân de verificat fizic. |
| Date private și backup | `views/signature_vault_test.dart` deschide gestiunea, revine, selectează durata de 15 minute și verifică invalidarea sesiunii la închidere. `components/backup_card_test.dart` și `views/onboarding_recovery_test.dart` exercită comenzile de configurare, confirmarea și anularea cu interfețe native simulate. |
| Afișare și accesibilitate | Comparații vizuale în Light și Dark, controale și contrast inclusiv AMOLED, preferința System, limbi RO și EN. Dimensiuni suplimentare 320 × 640, 412 × 896, 780 × 360 și 840 × 1024. |

## Limite

ADB nu a raportat dispozitive. Mediul nu oferă KVM și proiectul nu are directorul `integration_test`. Nu a fost posibilă o verificare manuală a fiecărei combinații de setări, permisiuni, roluri, conturi și dispozitive. Pentru acceptarea pe Android trebuie repetate activarea prin TalkBack, tastatura reală și rotirea, biometria, alegerea folderului prin Android, apelurile, transferurile, permisiunile și reconectările cu hardware. Nu s-au efectuat operațiuni pe conversații sau conturi reale.

## Verificări manuale rămase pentru Android

Folosește conturi și fișiere de test. Compară fiecare acțiune cu efectul de mai jos, inclusiv după revenirea din fundal. Înregistrează dispozitivul, versiunea Android, limba și dimensiunea fontului la fiecare abatere.

1. Cu TalkBack activ, treci prin fiecare tab și deschide un meniu contextual. Verifică o singură citire a etichetei. Activează separat numele contactului și monitorul. Fiecare trebuie să deschidă destinația proprie.
2. Într-un chat direct și într-un grup, răspunde unui mesaj, adaugă două fotografii, deschide tastatura și rotește telefonul. Elimină o fotografie, apoi citatul. Verifică păstrarea celeilalte fotografii și a textului. Repetă cu avertisment de securitate și mesaj fixat.
3. Verifică închiderea panourilor prin marginea exterioară și gestul Înapoi. O atingere pe spațiul interior liber nu trebuie să confirme sau să închidă nimic.
4. Cu ecranul în modul peisaj, mărește și recentrează harta cu și fără stație radio. Repetă cu permisiunea GPS refuzată. Verifică revenirea la încadrarea inițială.
5. În seif, testează biometrică, ascundere, previzualizare și blocare la trecerea în fundal. În backup, verifică selectarea și revocarea accesului la folder, anularea și restaurarea pe un profil de test.
6. Cu două dispozitive, verifică scanarea QR, acceptarea, atașamentele, apelurile individuale și de grup, comutarea audio și schimbarea rețelei. Compară confirmările cu recepția efectivă.
7. Repetă pentru ecran compact și pliabil, font mărit, contrast ridicat și animații reduse. Verifică marginile sistemului, orientarea și accesul la ultima opțiune din meniurile lungi.

## Reproducere locală

Cu Flutter 3.50.1, dependențele fixate în proiect și fusul orar al referințelor vizuale, rulează din rădăcina proiectului următoarele comenzi.

```sh
export TZ=Europe/Warsaw
flutter analyze --no-pub
flutter test --no-pub -j 3 -r expanded
flutter test --no-pub -j 2 -r expanded tool/*test.dart
bash tool/verify_android.sh --preflight
```

Fișierele din `lib` și `test`, fișierele de test Dart din `tool`, precum și `pubspec.lock` au fost comparate cu sursa din spațiul de lucru. Comparația exclude directorul temporar de diferențe vizuale. Testele au rulat în copia Flutter temporară. Preflight a rulat direct în repository.

## Rezultatele rulărilor

- `flutter analyze --no-pub` a trecut. Formatarea fișierelor Dart modificate și `git diff --check` au fost verificate.
- Suita principală a trecut integral, 1.410 teste în 3 minute și 46 de secunde. Au fost adăugate 16 scenarii față de baza cu 1.394 de teste și au fost extinse verificări existente. Niciun fișier golden modificat.
- Etapele anterioare au detectat inclusiv o diferență de cinci pixeli în imaginea citatului pe tema întunecată și o cheie nouă lipsă din lista de traduceri testate. Am păstrat aranjamentul inițial când există suficient spațiu și am adăugat cheia în verificările de paritate RO/EN.
- Verificarea Android preliminară a trecut, inclusiv 19 teste Python, integritatea wrapperului Gradle și verificarea manifestului pentru integrările retrase.
- 30 de teste JVM au trecut și prin rulare directă cu JUnit 4.13.2 pentru NavigationReadings, RadioAtlas, RadioPhotos, RadioGatt și VaultViewer. Această rulare a folosit sursele relevante recompilate, dependențe locale deja compilate, biblioteca Android de test, org.json și kXML2. SDK-ul android.jar singur oferă metode goale pentru JVM, deci nu poate valida vizualizatorul. Aceste teste nu acoperă redarea video pe dispozitiv.
- Testele suplimentare de tranziție între rețele au confirmat salvarea, livrarea și citirea a 20 de mesaje în fiecare dintre cele 51 de combinații simulate, în total 1.020. Aceste cifre descriu scenarii simulate, fără schimbări de operator real.
- În suita suplimentară, previzualizarea veche `relayWaiting` presupunea că textul de stare este afișat permanent. Am corectat scenariul din `tool/preview_rtc_settings_test.dart`. Verifică mesajul exact înainte de apăsare, starea, eticheta și explicația deschisă prin apăsarea bifei, separat pentru trimitere și livrare. Cele 39 de previzualizări din acel fișier au trecut. Am inspectat și imaginile celor două stări cu mesaje sintetice.
- **BLOCKED** pentru `:app:testFullReleaseUnitTest` în Gradle. După recuperarea dependențelor din cache, `:app:processFullReleaseNavigationResources` nu a avut spațiu pentru extragerea `libsignal-android-0.108.5.aar`. Nu s-au omis teste din Gradle și nu se atribuie succes întregii suite native. Nu a fost generat sau distribuit un APK.
- Rularea finală a tuturor testelor suplimentare din `tool/*test.dart` a trecut integral, 74 din 74 în 1 minut și 56 de secunde. Analiza statică repetată nu a semnalat probleme.
- Commitul local `8088d38` include remedierile și testele. Am aplicat patch-ul într-un index Git temporar pornit din `20bae3e` și am verificat că arborele obținut este identic cu cel al commitului local. Nu am făcut push, tag sau release.
