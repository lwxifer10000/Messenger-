# Messenger 0.66.67 pentru Android 12+ ARM64

[Descarcă APK-ul de test](https://raw.githubusercontent.com/lwxifer10000/Messenger-/downloads/0.66.67/Messenger-v0.66.67-arm64-v8a.apk) · [Sume SHA-256](https://raw.githubusercontent.com/lwxifer10000/Messenger-/downloads/0.66.67/SHA256SUMS-0.66.67.txt) · [Verificări tehnice](AUDIT-0.66.67.md)

Salvează o copie criptată a conversațiilor și instalează actualizarea pe ambele dispozitive peste 0.66.66. Cheia de test rămâne aceeași.

## Cum urmărești calitatea apelului

Profilul video rămâne 720p, cu până la 60 FPS pe camere compatibile. Messenger preferă codarea hardware și permite până la 8 Mbit/s pentru imagine. Consumul de date poate crește. Vocea are prioritate când conexiunea încetinește.

În dreapta sus apar conexiunea și două valori. Săgeata în jos arată câte cadre de la interlocutor sunt afișate pe secundă. Săgeata în sus arată câte cadre trimite WebRTC pe secundă. La pornirea camerei poate apărea „–” câteva secunde, până când există o măsurătoare.

Atinge indicatorul pentru a vedea codecul, viteza video la trimitere, dimensiunile fluxurilor TX și RX și plafonul de FPS, când sunt disponibile. Pentru a compara Wi-Fi cu datele mobile, verifică valorile după 20 de secunde de apel, în aceeași lumină, cu aceeași cameră. Un plafon de 60 FPS indică limita selectată. Lumina slabă, temperatura telefonului, procesorul și viteza de încărcare pot reduce ritmul efectiv.

SimpleX livrează invitația prin internet. WebRTC transportă vocea și imaginea criptate. Conexiunile directe pot dezvălui IP-ul contactului, iar serviciul STUN Cloudflare vede IP-ul public când este folosit. Setările pentru STUN, TURN și continuarea apelului prin internet rămân în profilul contactului.

## Diagnosticare și relee

Deschide **Setări → Diagnosticare conexiuni** pentru starea SimpleX, informațiile Meshtastic, legăturile locale și mesajele în așteptare din conversațiile încărcate. Butonul de reîmprospătare citește starea stației. Messenger reia automat conectarea la relee când se schimbă rețeaua. Poți interveni manual dacă încercarea a eșuat și ai internet.

[Temă întunecată](test/goldens/messenger-diagnostic67-dark.png) · [Temă deschisă](test/goldens/messenger-diagnostic67-light.png)

## Linkuri și redare în chat

La deschiderea conversației, Messenger afișează o fișă generată local din adresă. Atinge **Încarcă previzualizarea** pentru a solicita titlul, descrierea și imaginea disponibile prin HTTPS. Site-ul și furnizorul imaginii pot vedea adresa ta IP. Evită încărcarea dacă nu ai încredere în expeditor.

Pentru un clip YouTube sau TikTok recunoscut, atinge fișa sau linkul. Redarea folosește playerul oficial în Android WebView și necesită internet. Dacă încorporarea e blocată, încearcă **Pagina video** în aceeași fereastră. Unele clipuri sunt private, au restricții de vârstă sau de regiune ori cer autentificare. Linkurile obișnuite se deschid în aplicația aleasă de Android.

[Exemple de linkuri cu date de test](test/goldens/messenger-links67-dark.png)

## Videoclipuri de până la 2 GB

1. În chatul individual apasă **+ → Video** și selectează un clip. **+ → Galerie** rămâne disponibil pentru poze și videoclipuri.
2. La transferul în flux, verifică numele, mărimea și, dacă este disponibilă, miniatura. Atinge miniatura pentru redare înainte de trimitere. Confirmă cu butonul de trimitere.
3. Destinatarul acceptă și alege locul de salvare. Menține ambele dispozitive conectate până la confirmare. După salvare, destinatarul poate reda clipurile compatibile direct din fișa transferului.

Limita este de 2 000 000 000 de octeți pe element din galerie. Fișierele mari trec pe rând printr-o legătură directă compatibilă sau prin WebRTC. Pe internet, transferul consumă date pe ambele dispozitive și unele rețele pot necesita TURN. Pentru fișierele mici trimise local se păstrează previzualizarea din conversație.

În grupuri rămâne limita de 20 MiB. LoRa folosește opțiunea separată de imagini miniaturale. **+ → Fișier** permite în continuare fișiere peste 2 GB pe o legătură Wi-Fi directă.
