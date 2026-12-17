# Audit tehnic Messenger 0.66.42

**Stare propusă pentru distribuție** — versiune de test pe dispozitive secundare. Pentru folosirea zilnică rămân de validat microfonul, camera, livrarea prin operator și funcționarea în fundal. Analiza acoperă sursele aplicației, teste automate și pachetul Android. Bibliotecile externe nu au trecut printr-un audit criptografic independent.

## Probleme identificate și măsuri

| Domeniu | Risc sau simptom | Modificare și verificare |
|---|---|---|
| Audio Wi-Fi | Ambii participanți au raportat lipsa sunetului. Captura putea rămâne activă fără mostre utile. Redarea putea porni cu o rezervă prea mică. | Sursă de microfon alternativă, supraveghere pentru lipsa datelor și zerouri digitale, recuperare a redării și semnalarea erorii. Test bidirecțional cu tonuri sintetice și Opus. Cauza exactă pe telefoanele raportate rămâne necunoscută. |
| Apeluri | Comenzi întârziate și schimbarea ieșirii în timpul reconectării | Identificator de sesiune, selectarea difuzorului și citirea rutei Android. Microfonul dezactivat rămâne oprit. Comenzile ferestrei mici sunt limitate la apelul curent. |
| Video | Întârzieri de prelucrare, cozi de cadre vechi și orientare greșită | Transmitere binară spre Flutter, copiere YUV optimizată și eliminarea cadrelor depășite. Rotație cu 180° pentru fiecare cameră. Oglindire locală opțională. Pragul LAN HD de 42 ms este o țintă de captură, nu o măsurătoare pe telefon. |
| Internet | Contactele asociate prin SimpleX nu puteau stabili un apel fără MQTT | Invitație semnalizată prin SMP și conexiune WebRTC după răspuns. Activare per contact. Modul TURN exclusiv nu revine automat la o legătură directă. Test local în ambele sensuri, fără MQTT. |
| Retragere mesaje | Retragerile puteau lipsi la revenirea online sau lăsa text în citate. În timpul testării o listă deja afișată a rămas în urmă la reîncărcarea istoricului. | Confirmare pentru retragere prin SimpleX, curățarea citatelor și sincronizarea listei afișate. Retestare cu MQTT și istoric reîncărcat. O copie externă sau un SMS trimis nu poate fi retras. |
| Blocarea aplicației | O modificare înapoi a ceasului putea prelungi intervalul de acces | Verificare la revenirea în aplicație și test pentru regresia ceasului. Controlul conținutului din Picture-in-Picture și al alertelor suprapuse. |
| SMS | Taxare accidentală, dubluri la repornire și expunerea locației | Consimțământ per contact și SIM. Se cere rolul SMS, accesul Android și o stare de rețea cunoscută. Doar text direct nou. Starea incertă este salvată înainte de apelul către Android. Fără retrimitere automată dacă răspunsul se pierde. Schimbarea numărului sau restaurarea copiei dezactivează acordul. |
| Fișiere | Citirea integrală în memorie și risc de depășire a unui întreg de 32 de biți | Transfer direct pe Android în blocuri de 60 KiB, fereastră de 12 blocuri, poziții pe 64 de biți. Test JVM cu 2.147.483.719 octeți generați, verificare SHA-256 la ambele capete și heap limitat la 384 MiB. Teste pentru bloc alterat, dimensiune declarată incorect și ultim bloc scurt. |
| Locație | Trimitere neintenționată sau folosirea unei poziții expirate | GPS la cerere, respingerea unei poziții anterioare cererii, verificarea coordonatelor și confirmarea utilizatorului. Teste cu GPS dezactivat, permisiune refuzată, expirare, anulare și rezultat întârziat. Meshtastic are avertisment separat. |
| Interfață | Butoane lipite, secțiuni mari și navigare SMS duplicată | Dimensiuni comune mai mici, spațiere între acțiuni, meniul „+” adaptabil și rânduri SMS în lista principală. Verificări vizuale pe teme deschisă și închisă, etichete românești și englezești. |

## Limite de securitate și confidențialitate

- În APK, copiile Android automate sunt dezactivate. Nu se solicită localizare în fundal. Receptoarele pentru livrarea SMS și MMS necesită permisiuni de sistem. Receptorul pentru comenzile de apel și furnizorii locali de fișiere sunt neexportați. Verificarea actualizării include certificatul de semnare.
- La transferul mare, cheia temporară este trimisă în mesajul criptat Signal. AES-GCM autentifică tipul, poziția și dimensiunea. Telefonul destinatar cere alegerea fișierului de ieșire. Ultima confirmare vine după închiderea fluxului. Fișierul salvat în afara aplicației ține de permisiunile destinației. Dacă procesul se închide forțat poate rămâne un fișier incomplet.
- Gazdele publice de transport pot observa metadate de conexiune. Apelurile directe folosesc STUN Cloudflare și pot dezvălui adresa IP interlocutorului. În rețele restrictive configurează TURN prin TLS. Disponibilitatea serviciilor publice nu este garantată.
- SMS și MMS folosesc infrastructura operatorului. SMS-urile sunt păstrate de Android. Istoricul MMS experimental se află separat de seiful Messenger. MMS-urile complexe pot pierde conținut. Serviciul RCS depinde de accesul la IMS. [API-ul Android](https://github.com/aosp-mirror/platform_frameworks_base/blob/master/telephony/java/android/telephony/ims/SipDelegateManager.java) cere acces de sistem și permisiunea PERFORM_IMS_SINGLE_REGISTRATION. Alegerea rolului SMS nu garantează accesul.
- Coordonatele trimise unui canal radio pot fi păstrate sau retransmise de stații. Deschiderea hărții transmite coordonatele aplicației de hărți selectate de utilizator.

## Verificări efectuate

Au trecut 933 de teste Flutter și 198 de teste JVM. Analiza Dart nu a găsit probleme. Am verificat semnătura APK-ului, cele 24 de resurse ale pictogramei și lista de permisiuni față de 0.66.41.

Proba de apel folosește un server SMP local, două instanțe SimpleX pe Linux, criptarea Signal pe JVM și două capete WebRTC de test. Testele folosesc conținut sintetic. Ele verifică transmiterea și decodarea, fără a evalua acustica telefonului sau calitatea semnalului mobil. Nu s-au trimis SMS-uri și MMS-uri prin operator.

## Verificări rămase pe echipamente

1. **Două telefoane Android actualizate** — încearcă un apel în ambele sensuri prin Wi-Fi. Verifică primele secunde, microfonul oprit și repornit, casca, difuzorul, un dispozitiv Bluetooth, reapelarea și revenirea din fereastra mică.
2. **Cameră** — filmează un text și mișcă telefonul pe ambele axe. Verifică separat previzualizarea, imaginea primită, ambele camere, schimbarea orientării și un apel de zece minute. Măsoară cadrele și temperatura.
3. **Internet mobil** — testează două rețele diferite, întâi direct, apoi cu un server TURN propriu. Verifică asocierea în ambele ordine, refuzul apelului, blocarea ecranului și revenirea din fundal.
4. **Fișiere** — compară SHA-256 înainte și după un transfer real de peste 2 GB. Repetă cu puțin spațiu, anulare și pierderea Wi-Fi. Verifică să nu treacă pe date mobile sau Bluetooth. Încearcă și un fișier mai mic prin Bluetooth.
5. **SMS și MMS** — pe un SIM de test verifică refuzul rolului, alegerea SIM-ului, costul pe segmente, confirmările operatorului, revocarea accesului și recepția MMS. Verifică din nou conversația SMS după un rezultat incert.
6. **Meshtastic** — pe stații reale verifică asocierea, un mesaj, miniatura mesh și precizia poziției după confirmare. Testează și GPS-ul fără internet.

Păstrează o copie de siguranță înainte de instalare. Pentru distribuție stabilă sunt importante și o compilare completă reproductibilă pe un mediu Android configurat și administrarea separată a cheii de producție.
