# Messenger 0.66.78 pentru Android 12+ ARM64

[Descarcă APK-ul de test](https://raw.githubusercontent.com/lwxifer10000/Messenger-/downloads/0.66.78/Messenger-v0.66.78-arm64-v8a.apk) · [Sume SHA-256](https://raw.githubusercontent.com/lwxifer10000/Messenger-/downloads/0.66.78/SHA256SUMS-0.66.78.txt) · [Verificări tehnice](AUDIT-0.66.78.md)

Versiune de test pentru telefoane și tablete Android 12 sau mai noi, cu procesor ARM64. Pachetul păstrează identificatorul și cheia de semnare din 0.66.77. Instalează peste versiunea anterioară, fără să dezinstalezi Messenger. Este recomandată o copie de siguranță criptată înainte de instalare.

## Grupuri și conversații

În chatul de grup, fiecare mesaj primit arată numele expeditorului. Fiecare dintre cei cel mult 20 de membri are o culoare distinctă. Culorile din chat și din lista membrilor corespund. Dacă două persoane au același nume, lângă nume apar ultimele șase caractere ale identificatorului Messenger.

Apasă **⋮** sau numele grupului ca să deschizi meniul. Poți căuta mesaje, fixa sau arhiva conversația și alege notificările. **Conținut partajat** listează mesajele cu atașamente sau linkuri. Atinge un rezultat ca să sari la mesajul original. Pentru o mențiune, atinge numele unui membru sau **Menționează pe toată lumea**. În grupurile de anunțuri, numai creatorul poate scrie.

La crearea grupului vezi participanții selectați și câte locuri s-au ocupat, inclusiv al tău. Meniurile pentru fișiere și locație explică opțiunile înainte de a alege. Deschiderea meniului de locație nu citește automat coordonatele sau clipboardul.

[Conversația de grup](docs/messenger-0.66.78-chat.png) · [Meniul grupului](docs/messenger-0.66.78-group.png) · [Grup nou](docs/messenger-0.66.78-newgroup.png) · [Fișiere](docs/messenger-0.66.78-fileRoute.png) · [Locație](docs/messenger-0.66.78-location.png) · [Căutare](docs/messenger-0.66.78-search.png) · [Profil](docs/messenger-0.66.78-profile.png)

Capturile provin din [ecranele Flutter](tool/preview_controls_test.dart) în română, cu tema AMOLED, accent coral și date fictive.

## Pornire și confidențialitate

Messenger citește în paralel mai multe setări locale și verifică existența atașamentelor fără a le încărca integral. La restaurare, istoricul rămâne acoperit până la verificarea setărilor profilului restaurat. O autentificare începută în profilul anterior nu poate debloca profilul nou.

**Dacă vii de la o versiune anterioară 0.66.77**, salvează separat ciornele și copiile SMS și MMS pe care dorești să le păstrezi din vechiul modul. Migrarea elimină definitiv aceste date private din Messenger. Mesajele din aplicația SMS a telefonului rămân intacte.

## Cum actualizezi

1. Deschide **Setări → Actualizări → Verifică acum**.
2. Apasă **Actualizează** sau **Instalează**. Dacă Android cere permisiunea de a instala aplicații din această sursă, acord-o aplicației Messenger și revino.
3. Confirmă instalarea în Android. În setări ar trebui să apară versiunea **0.66.78**.

## Confidențialitate și limite

- La prima pornire lasă aplicația să termine actualizarea bazei de date. Durata și spațiul temporar depind de mărimea istoricului. Pentru siguranță, păstrează o copie criptată recentă și codul de restaurare. Trecerea directă la o versiune anterioară cu baza deja migrată nu este compatibilă.
- Sunt eliminate datele vechi de trimitere prin operator, inclusiv preferințele, ciornele, arhiva MMS și copiile marcate ca expediate prin operator în conversații. Numerele scrise ca text în mesaje Messenger rămân. O copie de siguranță mai veche poate conține datele inițiale. Curățarea se reaplică la restaurarea unui profil vechi.
- Videoclipurile atașate își păstrează miniaturile locale. Activează **Setări → Securitate → Previzualizări video automate** dacă vrei să încarci automat miniaturi de la YouTube și TikTok. Deschiderea manuală a unui link poate transmite adresa ta IP furnizorului.
- SimpleX transmite mesajele și invitațiile. Pe internet, WebRTC direct și STUN pot dezvălui adresa ta IP interlocutorului și serviciului STUN. Pentru protecție față de interlocutor, în profilul contactului deschide **Apeluri WebRTC → Releu TURN opțional**, introdu datele unui furnizor, bifează **Folosește doar TURN**, testează și salvează. Preferă o adresă cu prefixul `turns:` pentru TLS.
- Aplicația nu include acces la un furnizor TURN. Releele și serviciile folosite pot vedea adresa sursă, orele și volumul traficului. Modul exclusiv TURN se aplică WebRTC prin internet. Conexiunile pe rețeaua locală folosesc în continuare adrese locale.

## Aspect

Interfața păstrează temele deschisă, închisă și AMOLED. Pentru chat se folosesc litere de 16 pixeli logici și rânduri de 22 la scara standard. Codurile rămân monospațiate. Fonturile se încarcă local. Pe dispozitive cu font de sistem personalizat, aspectul poate varia.
