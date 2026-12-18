# Messenger 0.66.83 pentru Android 12+ ARM64

[Descarcă APK-ul de test](https://raw.githubusercontent.com/lwxifer10000/Messenger-/downloads/0.66.83/Messenger-v0.66.83-arm64-v8a.apk) · [Sume SHA-256](https://raw.githubusercontent.com/lwxifer10000/Messenger-/downloads/0.66.83/SHA256SUMS-0.66.83.txt) · [Verificări tehnice](AUDIT-0.66.83.md)

Versiune de test pentru telefoane și tablete Android 12 sau mai noi, cu procesor ARM64. Pachetul păstrează identificatorul și cheia de semnare din 0.66.82. Instalează peste versiunea anterioară, fără să dezinstalezi Messenger. Este recomandată o copie de siguranță criptată înainte de instalare.

## Ce se schimbă în 0.66.83

- **Emoji în chat.** La un mesaj format dintr-un singur emoji, ora și bifele au un rând separat dedesubt. Emojiul își păstrează proporțiile inclusiv cu ora în format AM/PM și cu textul mărit.
- **Caută persoane → Radar sau Busolă → Bluetooth.** Poți selecta un utilizator Messenger vizibil cu o conexiune Bluetooth directă activă. Cercul animat arată distanța estimată din semnal. Pereții, buzunarele și modelul telefonului pot schimba mult estimarea. Dacă Android nu furnizează o măsurătoare recentă, distanța rămâne indisponibilă.
- **Direcția.** În modul Bluetooth, acul indică nordul magnetic când senzorul este disponibil. Pentru a merge către un prieten, selectează conversația cu punctul GPS primit și apasă **Pornește busola**. Verifică data punctului. Dacă prietenul se deplasează, trebuie să trimită din nou poziția. Trimiterea se face numai după confirmare.
- **Localizare.** Radarul, chatul și harta LoRa ignoră răspunsurile GPS întârziate după anulare. Am corectat oprirea cererilor în fundal. Bluetooth estimează distanța fără să ceară coordonatele GPS.
- **YouTube și TikTok.** Dacă oprești sunetul înainte de încărcarea clipului, playerul ține cont de alegerea ta la pornire. Un link care se încarcă târziu nu mai deschide playerul peste blocarea aplicației.

[Emoji și bife](docs/messenger-0.66.83-symbols.png) · [Radar Bluetooth](docs/messenger-0.66.83-bluetoothRadar.png) · [Busolă Bluetooth](docs/messenger-0.66.83-bluetoothCompass.png) · [Radar GPS](docs/messenger-0.66.83-radar.png) · [Busolă GPS](docs/messenger-0.66.83-compass.png)

[Blocare RO](docs/messenger-0.66.83-lockPrompt.png) · [Blocare EN](docs/messenger-0.66.83-lockEnglish.png) · [Deblocare](docs/messenger-0.66.83-lock.png) · [Persoane](docs/messenger-0.66.83-people.png) · [Radar](docs/messenger-0.66.83-radar.png) · [Busolă](docs/messenger-0.66.83-compass.png) · [Emoji](docs/messenger-0.66.83-emoji.png) · [Personaje](docs/messenger-0.66.83-characters.png) · [Distribuire](docs/messenger-0.66.83-tiktok.png)

Imaginile sunt randări ale interfeței Flutter cu date de test și valori simulate pentru GPS, busolă și Bluetooth.

## Ce înseamnă o singură bifă

„Preluat de releu · se așteaptă livrarea” înseamnă că SimpleX a primit mesajul criptat. Telefonul destinatarului poate fi offline sau confirmarea se poate întoarce cu întârziere. Denumirea rețelei de sus indică legătura disponibilă acum. Pentru contactele asociate, Messenger încearcă mai întâi SimpleX.

Cu 0.66.81 sau mai nou pe ambele telefoane, Messenger poate cere și printr-o conexiune locală directă confirmarea unui mesaj text acceptat de releu. Cererea criptată conține identificatorul mesajului. Destinatarul confirmă numai după ce verifică mesajul salvat. Nu trebuie să deschidă conversația. Dacă unul dintre telefoane are o versiune veche, confirmările prin SimpleX funcționează în continuare.

[Pictogramă](public/icon_android.png) · [Revocare](docs/messenger-0.66.83-revoke.png) · [Meniu conversații](docs/messenger-0.66.83-chatMenu.png) · [Paletă](docs/messenger-0.66.83-appearance.png)

## Cum adaugi un prieten prin SimpleX

1. Actualizați ambele telefoane la **0.66.83**. Fiecare telefon are nevoie de acces la internet. Puteți folosi date mobile sau rețele Wi-Fi diferite, cu Bluetooth oprit.
2. În **Conversații**, apasă pictograma QR și alege **Codul meu → Invită un prieten**. La prima folosire, citește condițiile furnizorilor SimpleX și confirmă dacă ești de acord.
3. Trimite **în privat** mesajul complet. Invitația este pentru o singură persoană și expiră în 48 de ore. Oricine primește linkul îl poate folosi primul.
4. Pe celălalt telefon deschide invitația în Messenger sau copiază tot mesajul în **Adaugă un contact → Lipește linkul**. Verifică numele și identificatorul, apoi apasă **Adaugă** și confirmă folosirea SimpleX dacă apare solicitarea.
5. Lasă Messenger să se conecteze pe ambele telefoane până se încheie asocierea. Pentru probă, trimite un mesaj și așteaptă confirmarea livrării. Contactul rămâne **Neverificat**. Compară identitățile prin QR când vă întâlniți.

Generează o invitație nouă pentru fiecare persoană. Codurile din versiunile vechi și opțiunea **Invitație locală** păstrează schimbul local de date de contact. **Trimite linkul de instalare** distribuie pagina descărcărilor, fără codul personal.

## Acțiuni la apăsare lungă

- **Pe un mesaj** poți reacționa rapid, alege alte emoji, răspunde, copia text, redirecționa, selecta mai multe mesaje, consulta detaliile, fixa sau șterge. Apasă din nou aceeași reacție pentru a o retrage. Fixarea este locală. Clienții mai vechi pot afișa reacțiile ca răspunsuri cu emoji.
- **Șterge pentru mine** elimină mesajul de pe dispozitiv. Pentru propriile mesaje există separat opțiunea **Retrage**. Redirecționarea este disponibilă pentru text și atașamentele mici stocate în conversație. Transferurile externe sau fișierele indisponibile nu pot fi redirecționate direct.
- **Pe o conversație** poți marca drept citit sau necitit, fixa, opri notificările, selecta mai multe conversații, arhiva sau șterge. Un marcaj manual de necitit nu anulează confirmările deja trimise. Dosarele și conversațiile fixate se păstrează pe acest dispozitiv.

## Aspect și setări

Sunt disponibile **20 de culori de accent** și un selector personalizat. Dimensiunea textului urmează Android. Pictogramele, chenarele și comenzile din setări au fost actualizate, inclusiv istoricul radio, starea conexiunii, alertele Meshtastic și harta offline. Lista dispozitivelor conectate se găsește în **Setări → Rețea → Diagnosticare conexiuni**.

[Invitație](docs/messenger-0.66.83-invite.png) · [Lipește linkul](docs/messenger-0.66.83-paste.png) · [Mesaj](docs/messenger-0.66.83-actions.png) · [Conversații](docs/messenger-0.66.83-chatMenu.png) · [Culori](docs/messenger-0.66.83-appearance.png) · [Rețea](docs/messenger-0.66.83-network.png)

[Conexiune radio](docs/messenger-0.66.83-radioHealth.png) · [Alerte](docs/messenger-0.66.83-raTitle.png) · [Istoric](docs/messenger-0.66.83-archiveTitle.png) · [Hartă](docs/messenger-0.66.83-atlasTitle.png)

Capturile sunt randări ale interfeței Flutter în română, cu profiluri fictive.

## Restaurare și confidențialitate

Copiile noi păstrează identitatea și istoricul criptat. Sesiunile active de mesagerie, asocierile locale SimpleX și parolele TURN sunt excluse. La restaurare, Messenger verifică identitatea și reface sesiunile individual. Dacă refacerea eșuează, contactul respectiv rămâne în așteptare și aplicația reîncearcă.

**După o restaurare**, refă asocierile SimpleX și verifică setările de apel. Dacă ai configurat anterior apelurile unui contact, acestea rămân dezactivate până le configurezi din nou. O actualizare obișnuită peste versiunea anterioară păstrează asocierile și setările.

Când Messenger se blochează, închide redarea și încearcă să elimine copiile temporare decriptate audio și video. La pornire curăță și fișierele temporare rămase de la cameră și de la afișarea fotografiilor.

**Dacă vii de la o versiune anterioară 0.66.77**, salvează separat ciornele și copiile SMS și MMS pe care dorești să le păstrezi din vechiul modul. Migrarea elimină definitiv aceste date private din Messenger. Mesajele din aplicația SMS a telefonului rămân intacte.

## Cum actualizezi

1. Deschide **Setări → Actualizări → Verifică acum**.
2. Apasă **Actualizează** sau **Instalează**. Dacă Android cere permisiunea de a instala aplicații din această sursă, acord-o aplicației Messenger și revino.
3. Confirmă instalarea în Android. În setări ar trebui să apară versiunea **0.66.83**.

## Confidențialitate și limite

- La prima pornire lasă aplicația să termine actualizarea bazei de date. Durata și spațiul temporar depind de mărimea istoricului. Pentru siguranță, păstrează o copie criptată recentă și codul de restaurare. Trecerea directă la o versiune anterioară cu baza deja migrată nu este compatibilă.
- Sunt eliminate datele vechi de trimitere prin operator, inclusiv preferințele, ciornele, arhiva MMS și copiile marcate ca expediate prin operator în conversații. Numerele scrise ca text în mesaje Messenger rămân. O copie de siguranță mai veche poate conține datele inițiale. Curățarea se reaplică la restaurarea unui profil vechi.
- Videoclipurile atașate își păstrează miniaturile locale. Activează **Setări → Securitate → Previzualizări video automate** dacă vrei să încarci automat miniaturi de la YouTube și TikTok. Deschiderea manuală a unui link poate transmite adresa ta IP furnizorului.
- SimpleX transmite mesajele și invitațiile. Pe internet, WebRTC direct și STUN pot dezvălui adresa ta IP interlocutorului și serviciului STUN. Pentru protecție față de interlocutor, în profilul contactului deschide **Apeluri WebRTC → Releu TURN opțional**, introdu datele unui furnizor, bifează **Folosește doar TURN**, testează și salvează. Preferă o adresă cu prefixul `turns:` pentru TLS.
- Aplicația nu include acces la un furnizor TURN. Releele și serviciile folosite pot vedea adresa sursă, orele și volumul traficului. Modul exclusiv TURN se aplică WebRTC prin internet. Conexiunile pe rețeaua locală folosesc în continuare adrese locale.

## Aspect

Interfața păstrează temele deschisă, închisă și AMOLED. Pentru chat se folosesc litere de 16 pixeli logici și rânduri de 22 la scara standard. Codurile rămân monospațiate. Fonturile se încarcă local. Pe dispozitive cu font de sistem personalizat, aspectul poate varia.
