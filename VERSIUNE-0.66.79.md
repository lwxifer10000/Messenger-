# Messenger 0.66.79 pentru Android 12+ ARM64

[Descarcă APK-ul de test](https://raw.githubusercontent.com/lwxifer10000/Messenger-/downloads/0.66.79/Messenger-v0.66.79-arm64-v8a.apk) · [Sume SHA-256](https://raw.githubusercontent.com/lwxifer10000/Messenger-/downloads/0.66.79/SHA256SUMS-0.66.79.txt) · [Verificări tehnice](AUDIT-0.66.79.md)

Versiune de test pentru telefoane și tablete Android 12 sau mai noi, cu procesor ARM64. Pachetul păstrează identificatorul și cheia de semnare din 0.66.78. Instalează peste versiunea anterioară, fără să dezinstalezi Messenger. Este recomandată o copie de siguranță criptată înainte de instalare.

## Cum adaugi un prieten

1. Actualizați ambele telefoane la **0.66.79**. Pe primul, deschide pictograma QR din **Conversații**, apoi **Codul meu → Invită un prieten**. Trimite invitația în privat.
2. Pe al doilea, deschide invitația cu Messenger. Dacă aplicația prin care ai primit mesajul nu recunoaște linkul, copiază mesajul întreg, inclusiv codul lung care începe cu `messenger-mesh://add/`. În Messenger, deschide **Adaugă un contact → Lipește linkul → Lipește**.
3. Verifică numele și identificatorul afișate, apoi apasă **Adaugă**. Linkul transmis la distanță lasă contactul **Neverificat**. Compară identitățile prin QR când vă întâlniți. Pentru o probă, conectați telefoanele la aceeași rețea locală și trimiteți un mesaj în ambele sensuri.

**Trimite linkul de instalare** distribuie separat pagina versiunilor Messenger de pe GitHub, fără codul personal. Acea adresă nu poate adăuga un contact. Invitațiile Ripplo primite anterior se pot lipi în continuare, fără deschiderea paginii vechi. Când sunteți alături, puteți scana direct codul QR animat.

## Setări și apeluri

- În **Setări → Aspect → Dimensiunea textului** poți alege 100%, 110%, 125% sau 140%. Se păstrează și mărimea stabilită în Android. Pictogramele principale sunt mai mari.
- **Retransmitere în fundal** apare imediat sub **Mesagerie prin SimpleX**, înaintea vecinilor conectați.
- Secțiunea **LoRa** afișează starea, eroarea și următoarea încercare la un loc. Scurtăturile Meshtastic folosesc două coloane când există spațiu. Acțiunile de chat, canale și noduri apar când stația este conectată.
- Setările **Apeluri WebRTC** grupează STUN, TURN și trecerea pe date mobile. Dezactivarea și ștergerea opțiunilor salvate pentru un contact cer confirmare.

[Invitație](docs/messenger-0.66.79-invite.png) · [Lipește linkul](docs/messenger-0.66.79-paste.png) · [Profil](docs/messenger-0.66.79-profile.png) · [Text la 125%](docs/messenger-0.66.79-appearance.png) · [Rețea și LoRa](docs/messenger-0.66.79-network.png) · [WebRTC](docs/messenger-0.66.79-webrtc.png)

Capturile provin din [interfața Flutter](tool/preview_rtc_settings_test.dart), cu temă AMOLED, accent coral și date fictive.

## Restaurare și confidențialitate

Copiile noi păstrează identitatea și istoricul criptat. Sesiunile active de mesagerie, asocierile locale SimpleX și parolele TURN sunt excluse. La restaurare, Messenger verifică identitatea și reface sesiunile individual. Dacă refacerea eșuează, contactul respectiv rămâne în așteptare și aplicația reîncearcă.

**După o restaurare**, refă asocierile SimpleX și verifică setările de apel. Dacă ai configurat anterior apelurile unui contact, acestea rămân dezactivate până le configurezi din nou. O actualizare obișnuită peste versiunea anterioară păstrează asocierile și setările.

Când Messenger se blochează, închide redarea și încearcă să elimine copiile temporare decriptate audio și video. La pornire curăță și fișierele temporare rămase de la cameră și de la afișarea fotografiilor.

**Dacă vii de la o versiune anterioară 0.66.77**, salvează separat ciornele și copiile SMS și MMS pe care dorești să le păstrezi din vechiul modul. Migrarea elimină definitiv aceste date private din Messenger. Mesajele din aplicația SMS a telefonului rămân intacte.

## Cum actualizezi

1. Deschide **Setări → Actualizări → Verifică acum**.
2. Apasă **Actualizează** sau **Instalează**. Dacă Android cere permisiunea de a instala aplicații din această sursă, acord-o aplicației Messenger și revino.
3. Confirmă instalarea în Android. În setări ar trebui să apară versiunea **0.66.79**.

## Confidențialitate și limite

- La prima pornire lasă aplicația să termine actualizarea bazei de date. Durata și spațiul temporar depind de mărimea istoricului. Pentru siguranță, păstrează o copie criptată recentă și codul de restaurare. Trecerea directă la o versiune anterioară cu baza deja migrată nu este compatibilă.
- Sunt eliminate datele vechi de trimitere prin operator, inclusiv preferințele, ciornele, arhiva MMS și copiile marcate ca expediate prin operator în conversații. Numerele scrise ca text în mesaje Messenger rămân. O copie de siguranță mai veche poate conține datele inițiale. Curățarea se reaplică la restaurarea unui profil vechi.
- Videoclipurile atașate își păstrează miniaturile locale. Activează **Setări → Securitate → Previzualizări video automate** dacă vrei să încarci automat miniaturi de la YouTube și TikTok. Deschiderea manuală a unui link poate transmite adresa ta IP furnizorului.
- SimpleX transmite mesajele și invitațiile. Pe internet, WebRTC direct și STUN pot dezvălui adresa ta IP interlocutorului și serviciului STUN. Pentru protecție față de interlocutor, în profilul contactului deschide **Apeluri WebRTC → Releu TURN opțional**, introdu datele unui furnizor, bifează **Folosește doar TURN**, testează și salvează. Preferă o adresă cu prefixul `turns:` pentru TLS.
- Aplicația nu include acces la un furnizor TURN. Releele și serviciile folosite pot vedea adresa sursă, orele și volumul traficului. Modul exclusiv TURN se aplică WebRTC prin internet. Conexiunile pe rețeaua locală folosesc în continuare adrese locale.

## Aspect

Interfața păstrează temele deschisă, închisă și AMOLED. Pentru chat se folosesc litere de 16 pixeli logici și rânduri de 22 la scara standard. Codurile rămân monospațiate. Fonturile se încarcă local. Pe dispozitive cu font de sistem personalizat, aspectul poate varia.
