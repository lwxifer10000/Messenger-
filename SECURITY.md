# Raportarea problemelor de securitate

Folosește raportarea privată GitHub Security Advisories dacă este activată în repository. Dacă lipsește, solicită responsabililor un canal confidențial înainte de a partaja detalii sensibile. Evită publicarea conversațiilor, cheilor, invitațiilor, adreselor de rețea, arhivelor de backup și jurnalelor brute.

Include versiunea exactă, versiunea Android, tipul instalării (actualizare sau instalare nouă), transportul, starea aplicației, pașii minimi pe date sintetice, rezultatele observate la ambele capete și diferența față de comportamentul așteptat. Separă primirea mesajului de afișarea notificării și întoarcerea confirmării.

## Verificări înainte de distribuire

- Compară sursa, dependențele fixate, permisiunile din manifestul final, arhitectura și bibliotecile native. Verifică licențele și alertele publicate pentru graful efectiv de dependențe.
- Rulează analiza, testele de livrare și restaurare, testele JVM și verificările pe dispozitive. Include modificări de rețea, proces terminat, destinatar blocat, spațiu insuficient și upgrade cu date sintetice.
- Verifică numele pachetului, certificatul și versiunea față de instalarea precedentă. Semnează separat de build-ul de verificare. Testează actualizatorul înainte de promovare. Un SHA-256 confirmă integritatea față de o referință de încredere, iar identitatea semnatarului necesită verificarea certificatului.
- Nu activa o suită experimentală fără verificare independentă. Documentează dependențele externe și efectul asupra confidențialității.

[Inventarul de bază](docs/Messenger-0.66.108.cdx.json) acoperă APK-ul semnat 0.66.108, 153 intrări din pubspec.lock, 9 declarații Gradle și 16 intrări binare din APK. Graful Gradle tranzitiv nu este inclus. Pentru o nouă lansare regenerează inventarul cu tool/release_inventory.py și opțiunea --runtime pe raportul fullReleaseRuntimeClasspath. Inventarul nu certifică absența vulnerabilităților.

## Revizuirea preliminară a componentelor Ultra

Referințe publice consultate la 21 decembrie 2026. Licențele de mai jos provin din metadatele repository-urilor sau fișierele lor de licență. Pentru integrare trebuie verificat și artefactul concret, inclusiv componentele tranzitive. Nu a fost copiat cod din aceste proiecte în această etapă.

| Proiect | Observație | Decizie în această etapă |
|---|---|---|
| [libsignal](https://github.com/signalapp/libsignal/compare/v0.108.5...v0.110.0) | AGPL-3.0. Gradle fixează 0.108.5. Compararea cu 0.110.0 arată inclusiv modificări ale validării cheilor KEM | Prioritate înainte de publicare. Verifică migrarea sesiunilor existente și AAR ARM64. Testele JVM sunt necesare dar insuficiente |
| [SimpleX Chat](https://github.com/simplex-chat/simplex-chat/compare/v7.1.7...v7.1.10) și [SimpleXMQ](https://github.com/simplex-chat/simplexmq) | AGPL-3.0. Scriptul actual fixează v7.1.7 și verifică două hashuri. v7.1.10 este o versiune upstream ulterioară | Nu substitui APK-ul sursă fără verificarea bibliotecii, a interfeței native, a migrării bazei agentului și a primirii după restart |
| [Kryfo](https://github.com/GnosiWorks/Kryfo/tree/3fa424a86c339ef03f7bf5bf76165a61f864e731), [Session](https://github.com/session-foundation/session-android), [Meshtastic](https://github.com/meshtastic/Meshtastic-Android) | GPL-3.0 în metadate | Verifică separat componentele, licențele exacte, autentificarea adreselor și infrastructura autorizată. Fără copierea aplicațiilor sau a releelor |
| [OpenMLS 0.9.0](https://github.com/openmls/openmls/releases/tag/openmls-v0.9.0) | MIT. Notele versiunii descriu restricții de serializare și migrarea stării | Necesită plan de migrare, interoperabilitate și politică de excludere a membrilor înainte de un prototip Android |
| [UnifiedPush](https://github.com/UnifiedPush/android-connector/releases/tag/2.4.0), [Media3](https://github.com/androidx/media), [jvm-libp2p](https://github.com/libp2p/jvm-libp2p) | Apache-2.0. Ultimul release GitHub observat la Media3 era 1.12.0-rc02 | Evaluează distribuția fără Play, pornirea la rece, datele trimise și consumul. Fără versiuni candidate introduse implicit |
| [SQLCipher](https://github.com/sqlcipher/sqlcipher) și [Threema](https://github.com/threema-ch/threema-android) | BSD-3-Clause pentru proiectul SQLCipher și AGPL-3.0 pentru aplicația Threema | O migrare necesită test cu spațiu insuficient și revenire după întrerupere. Nu înlocui seiful actual pe baza denumirii unei biblioteci |
| [Reticulum](https://github.com/markqvist/Reticulum), [LXMF](https://github.com/markqvist/LXMF), [Nym](https://github.com/nymtech/nym) | Primele două au text propriu Reticulum License. Nym necesită verificare pe componentă | Păstrează evaluarea separată de rutarea reală și verifică mediul de execuție, latența și costul metadatelor |

Interogarea GitHub Security Advisories pentru proiectele libsignal și SimpleX Chat nu a returnat înregistrări publice în această verificare. Rezultatul nu acoperă tot ecosistemul, rapoartele private sau dependențele tranzitive. Rămân de revizuit separat Tor/Arti și bridges, Briar/Bramble, WebRTC 150.7871.10 și componentele tranzitive ale fiecărei distribuții.

### Controale efectuate pe ramura Ultra

În cele 261 de fișiere selectate din lib, android/app/src/main, configurațiile Gradle, pubspec și workflows am căutat antete uzuale de chei private, prefixe OpenRouter, GitHub și Google, acceptarea certificatelor nevalidate și scrieri explicite în jurnal. Nu au apărut potriviri pentru tiparele de chei sau de ignorare TLS căutate. Aceasta este o verificare limitată la tipare. Backupul emite categorii de erori și tipuri de excepții. Fluxul USB din RipploMeshPlugin.kt:1121 scrie în logcat la cerere cu USB și ADB active. Cele două puncte Flutter din settings_view.dart folosesc privateDiagnostic. Filtrarea nu garantează anonimizarea textului arbitrar, deci tratează jurnalele ca date sensibile.

Manifestul sursă declară 29 de permisiuni, MainActivity exportată, furnizorul de fișiere intern și allowBackup=false. Referința ModuleDependencies folosește tools:node="remove". Verificarea manifestului și pachetului final în CI nu a găsit componentele de telefonie sau agendă interzise. Nu au fost schimbate permisiunile. Rămâne necesară validarea individuală a scopului fiecărei permisiuni pe dispozitiv.

### După importul unei copii de siguranță

Generează linkuri noi pentru invitațiile nefolosite. Importul nu revocă linkurile de pe telefonul original. Mesajele netrimise din copia importată rămân pentru reîncercare manuală. Verifică asocierea SimpleX și setările apelurilor înainte să continui pe noul dispozitiv. La o repornire obișnuită, Messenger păstrează asocierile și poate relua confirmările restante.

Dacă ecranul protejat pentru codul de recuperare nu poate fi activat, aplicația nu cere codul. Nu include codul în capturi sau rapoarte de diagnosticare.

## Apeluri locale și arhivă privată

Ramura ultra/group-calls este experimentală. Înainte de promovare sunt necesare probele HW12–HW14 și o revizuire independentă a acordului, schimbării participanților, criptării cadrelor, stocării cheilor și accesului după restaurare. Cheia fiecărei înregistrări este protejată de seiful existent al bazei de date. Autentificarea locală limitează accesul prin interfață. Cheia seifului poate face parte din backupul criptat al bazei de date, deși fișierele înregistrate sunt separate și nu fac parte din exportul normal. Protejează și backupul. Raportează incidentele doar cu date de test și fără fișiere media private.

Pentru apelurile de grup prin internet testați atât clienți cu TURN exclusiv cât și perechi care permit ruta directă. Verificați pe dispozitive separate că revocarea accesului, refuzul intrării unui membru, întârzierile de semnalizare, închiderea ferestrei PiP și schimbarea rețelei nu expun conținutul conversațiilor. Probele simulate nu confirmă traseul real al pachetelor ICE. Nu publicați SDP, chei, adrese, invitații sau înregistrări în rapoarte.

Înainte de distribuirea integrării [SimpleX prin Tor](docs/ULTRA_TOR.md), reverifică versiunea Tor Android, buletinele Tor și OpenSSL, licențele componentelor, hash-urile fixate și serviciul neexportat. Confirmă pe telefon că nu există conexiuni directe la releele SMP ori rezoluții DNS locale pentru acele relee când Maximum Privacy folosește Tor. Nu publica jurnale Tor brute.

Pentru Onion P2P și punți, nu include adrese onion, identificatori de sesiune, linii WebTunnel sau jurnale brute în rapoarte. Verifică separat IPtProxy, Lyrebird, Snowflake, WebTunnel și lista Orbot fixată înaintea distribuției. Confirmă pe telefon că la indisponibilitatea punților nu există o conexiune Tor fără punte și că adresele onion nu ajung la DNS.

Snowflake necesită acord separat pentru utilizarea WebRTC. Inspecția locală a linkurilor este euristică și nu accesează destinația. Parametrii necunoscuți, redirecționările la server și fișierele fără extensie pot să nu declanșeze avertismente. Deschiderea manuală a unui link poate expune IP-ul chiar în Maximum Privacy.

## Seif experimental

Nu include conținutul seifului sau PIN-ul în raportări. RestorePolicy exclude prefixul ultraVault/ la export și import. Verificarea Android a arhivei rămâne obligatorie înainte de publicare. [Acces și limite](docs/ULTRA_VAULT.md).

Verifică separat profilul SimpleX alternativ și profilul Messenger. Nu atribui profilului alternativ indicatori Signal. Înainte de distribuire verifică pe dispozitive fizice oprirea sesiunii, ferestrele, notificările și absența istoricului ascuns din arhive. Fișierele importate rămân și în locația originală.

### Deschidere în Secure Vault

Previzualizările nu lansează aplicații externe. Video folosește MediaDataSource în memorie. Pentru PDF se elimină numele fișierului privat înainte de a scrie datele în descriptorul folosit de PdfRenderer. Decodoarele platformei și memoria grafică procesează date clare. Curățarea bufferelor controlate de aplicație nu garantează eliminarea tuturor copiilor. Importul nu șterge originalul. Consultă [limitele profilului alternativ](docs/ULTRA_VAULT.md) și modelul de amenințări înainte de activarea alertelor sau apelurilor directe.

### Nostr experimental

[Transportul nativ](docs/ULTRA_PRIVATE_ROUTES.md) folosește rust-nostr 0.44.8 (MIT) și JNA 5.17.0. Verificarea APK-ului candidat controlează amprentele bibliotecilor ARM64. Secretele de transport sunt protejate local prin Android Keystore. Nu furniza chei private sau credențiale de releu. Validarea pe telefon și auditul independent rămân necesare.

### Session și Bramble în evaluare

Originea componentelor și adaptările sunt în BRAMBLE_NOTICE.md. SDK-ul Session a fost eliminat. Testele Session și notele despre rotația certificatelor de mai jos sunt exclusiv pentru laborator. Cheile de test apar numai în testele JVM. Nicio rută Session sau Briar nu este autorizată automat. Probele locale nu validează comportamentul JNI, certificatele serviciilor, persistența identităților sau interacțiunile cu firmware-ul telefonului.

Pentru Session, folosiți exclusiv amprente DER autentificate separat de conexiunea testată. Nu acceptați avertismentele de certificat și nu transmiteți coduri de asociere în rapoarte publice. Formatul Bramble 0.1 din Messenger necesită două instanțe Messenger. Consultați [limitele și activarea](docs/ULTRA_PRIVATE_ROUTES.md).

Testul Briar prin Tor folosește un link temporar. Nu îl publicați și nu îl includeți în rapoarte. Verificați linkurile separat. Testul nu stabilește o asociere durabilă cu o identitate Messenger. Pentru rotația TLS Session este necesar un document semnat de nodul selectat. Formatul experimental și procedura operatorului sunt descrise în [documentația rutelor](docs/ULTRA_PRIVATE_ROUTES.md).

Conversația Briar experimentală este separată de testul de handshake. Verificați linkurile printr-un canal independent înaintea schimbului. Un pseudonim semnat nu certifică identitatea civilă sau legătura cu un contact Messenger. Nu utilizați această integrare pentru date sensibile înainte de validarea cu un client Briar oficial și de auditul independent. Nu trimiteți linkurile, amprentele personale sau textele în rapoarte publice.

O conversație Briar compatibilă poate fi reluată după repornire. Adresa onion asociată poate fi recunoscută de contact. Opriți sincronizarea în profil pentru a suspenda reconectarea. Nu copiați manual fișierele de stare între dispozitive. O identitate neconcordantă trebuie verificată pe un canal independent.

Ofertele BSP dezvăluie contactului identificatorii mesajelor eligibile. Confirmați resincronizarea numai dacă acceptați ca partenerul să poată recupera și texte pe care le-a șters. Nu retrimiteți istoricul ca metodă de verificare a identității.

Mesajele temporare Briar se curăță local după recepție sau confirmare, inclusiv la următoarea încărcare a istoricului. Nu folosiți expirarea ca garanție împotriva copierii. Verificați sursa fișierelor înaintea exportului.

### Briar experimental
Grupurile acceptate din panoul Briar au propria identitate Bramble și propriile semnături. Indicatorii Signal ai conversației Messenger nu se aplică acestui flux. Fișierele mari necesită extensia bilaterală Messenger și se exportă numai manual. Compatibilitatea între APK-uri pe Tor rămâne de verificat. Limitele și pașii de test sunt în docs/ULTRA_PRIVATE_ROUTES.md.

### Exporturi private și actualizări

Threat Guard verifică local documentele încărcate în memorie înainte de exportul explicit din chat, panoul Briar și Secure Vault. Dacă avertismentul apare în timpul unei sesiuni private, autorizația se controlează din nou după confirmare. Verificarea numelui pentru transferuri directe mari și XFTP are acoperire redusă. Nu trimite fișiere, hash-uri sau URL-uri unui serviciu de reputație.

Pentru lansare rulează separat verificarea semnăturii din tool/verify_signed_update.py și validarea metadatelor din tool/check_update_assets.py. Acceptarea unei ciorne cu URL temporar nu validează linkul final sau instalarea. Folosește o copie descărcată independent pentru proba publică.
