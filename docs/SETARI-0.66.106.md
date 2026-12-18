# Inventarul setărilor Messenger

Am inventariat ecranul din v0.66.105 (fe20cba) înainte de mutarea comenzilor. Punctele de intrare sunt SettingsView și BackupCard. ContactInternet, RtcSettings, meniurile conversației și ecranul de radar sunt contextuale.

| ID | Loc anterior | Funcții și dependențe |
|---|---|---|
| P1 | Profil | Nume, ID, editare cu salvare sau anulare, schimbare ori ștergere fotografie, explicația confidențialității fotografiei, alegerea personajului |
| P2 | Profil | Vizibilitate temporară în Caută persoane, cu blocare când conexiunile locale sunt oprite |
| P3 | Profil | Codul meu și acțiunile din adăugarea unui contact |
| A1 | Aspect | Sistem, întunecat, luminos, AMOLED, paletă și accent personalizat, fundal și eliminarea sa, română și engleză |
| N1 | Rețea | SimpleX și consimțământul pentru mesagerie prin internet, starea asocierii, acces Wi-Fi și mobil, releu în fundal, diagnosticarea conexiunilor |
| L1 | LoRa | Stare, eroare, sondaj, descoperire automată Wi-Fi, despre LoRa, configurare, scanare, reîmprospătare și alegere radio prin Bluetooth, Wi-Fi sau USB, deconectare |
| L2 | LoRa conectat | Conversație radio, canale, noduri, setările și comenzile stației |
| L3 | Instrumente radio | Hartă offline, telemetrie, GPS, GeoJSON, diagnostic radio, alerte Meshtastic și program, istoric |
| E1 | Energie | Permanent, echilibrat, economic, cu salvare nativă |
| S1 | Securitate | Avertisment de dezvoltare, integritate APK, criptarea datelor locale, explicație Signal, blocarea aplicației și blocare imediată |
| S2 | Securitate | Ascunderea conținutului notificărilor |
| S3 | Securitate | Ascundere IP în apeluri și transferuri prin TURN/TLS |
| S4 | Securitate | Oprirea conexiunilor locale și livrarea directă fără intermediari |
| S5 | Securitate | Confirmări de citire, confidențialitate media, galerie, consimțământ video, previzualizare automată condiționată |
| B1 | Copie de siguranță | Activare, afișare, salvare și confirmare cod, alegere dosar, stare și copie automată, export, progres și erori, dezactivare, restaurare |
| U1 | Actualizări | Versiuni instalată și disponibilă, căutare, actualizare automată, instalare, progres, deschidere GitHub, diagnostic prin apăsare lungă cu alegerea destinatarului |
| U2 | Despre | Versiune, GitHub, licență, cinci atingeri pentru activarea sau dezactivarea modului dezvoltator |
| D1 | Dezvoltator | Transporturi, BLE, evenimente, jurnale, copiere, USB, ștergere, control și contoare LoRa, conexiuni manuale și închidere, reîmprospătare și golire |
| C1 | Detaliile contactului și conversației | Verificare identitate, stare criptografică, WebRTC, STUN, TURN, continuitatea apelului, notificări ale conversației sau grupului |
| R1 | Caută persoane | Căutare locală, radar și busolă cu permisiuni de localizare |

## Unde găsești funcțiile în 0.66.106

| Loc nou | ID din inventarul inițial | Cum îl folosești |
|---|---|---|
| Cardul de profil | P1, P2, P3 | Atinge numele ca să editezi profilul sau vizibilitatea. Pictograma QR deschide direct codul. |
| Personal → Confidențialitate și securitate | S1, S2, S3 | Protecția dispozitivului, conținutul notificărilor, IP-ul în apeluri și detaliile de securitate au secțiuni separate. |
| Personal → Conversații și media | S5 | Aici alegi confirmările de citire și ce se întâmplă cu fotografiile și materialele video. |
| Personal → Aspect | A1 | Mod de afișare, accent, fundal și limbă. |
| Conexiuni → Rețea | N1, S4 | SimpleX, releul în fundal, diagnosticarea și legăturile locale. Se păstrează regulile existente de consimțământ și rutare. |
| Conexiuni → Meshtastic și LoRa | L1, L2, L3 | Starea stației, configurarea, harta și instrumentele radio. Comenzile stației depind de conexiunea curentă. |
| Conexiuni → Consum de energie | E1 | Modurile serviciului Android apar pe platforma care le aplică. |
| Sistem → Copii de siguranță și restaurare | B1 | Aceleași operații și același format de backup. |
| Sistem → Actualizări și informații | U1, U2 | Controlul actualizărilor, instalarea, versiunea și licența. |
| Sistem → Dezvoltator | D1 | Apare numai când modul este activ. |
| Detalii contact, conversație sau grup | C1 | Opțiunile specifice destinatarului rămân lângă acesta. |
| Caută persoane | R1 | Radarul și busola rămân în ecranul de căutare. |

Am regăsit cele 20 de grupe inițiale în cele 12 destinații de mai sus. Comparația acoperă comenzile și legăturile lor din cod. Disponibilitatea funcțiilor native depinde în continuare de dispozitiv, stare, permisiuni și canalul de instalare.

## Verificări reproductibile

- `flutter test test/views/settings_navigation_test.dart` verifică navigarea în cele nouă panouri obișnuite pe un ecran de 320 de pixeli logici, cu text la 140%, inclusiv întoarcerea dintr-un panou acoperit de un dialog. Verifică și reîncărcarea limbii, temei și accentului. Testul simulează platforma Android pentru radio și energie.
- `flutter test test/privacy_settings_test.dart` închide și redeschide motorul cu date criptate în memorie și o cheie de test stabilă. Compară 12 preferințe înainte și după redeschidere.
- `flutter test test/session_key_badge_test.dart test/handover_view_test.dart` verifică ordinea, starea, alinierea, descrierile și afișarea rutei. Steagurile sesiunilor sunt simulate în aceste teste de interfață.
- `flutter test test/views/settings_radio_test.dart test/views/settings_view_golden_test.dart test/views/settings_update_row_test.dart` acoperă aspectul, acțiunile radio și stările de actualizare.

![Setări în română](../test/goldens/settings-android-ro-dark.png)
