# Messenger 0.66.77 pentru Android 12+ ARM64

[Descarcă APK-ul de test](https://raw.githubusercontent.com/lwxifer10000/Messenger-/downloads/0.66.77/Messenger-v0.66.77-arm64-v8a.apk) · [Sume SHA-256](https://raw.githubusercontent.com/lwxifer10000/Messenger-/downloads/0.66.77/SHA256SUMS-0.66.77.txt) · [Verificări tehnice](AUDIT-0.66.77.md)

Versiune de test pentru telefoane și tablete Android 12 sau mai noi, cu procesor ARM64. Pachetul păstrează identificatorul și cheia de semnare din 0.66.76. Instalează peste versiunea anterioară, fără să dezinstalezi Messenger. Este recomandată o copie de siguranță criptată înainte de instalare.

**Înainte de actualizare**, salvează separat orice ciornă, copie de mesaj prin operator sau atașament MMS pe care vrei să îl păstrezi din vechiul modul. Instalarea și prima deschidere elimină definitiv aceste date private din Messenger. Mesajele din Android, agenda și copiile de siguranță externe rămân intacte. Dacă folosești încă o versiune veche ca aplicație SMS implicită, alege mai întâi alta în setările Android.

Messenger folosește acum fontul de sistem Android, cu dimensiuni și grosimi inspirate de Signal. Mesajele consecutive ale aceluiași expeditor se grupează vizual. Butoanele, câmpurile, panourile și meniurile au contururi mai discrete și păstrează culorile personalizate.

Cheile și identificatorii din indexul local sunt protejați la actualizare. Previzualizările externe pentru linkurile YouTube și TikTok sunt oprite implicit. Alegerile explicite anterioare se păstrează. Apelurile directe pot dezvălui adresa ta IP persoanei cu care vorbești. La configurarea unui releu TURN nou, Messenger selectează automat **Folosește doar TURN**.

[Conversație în tema închisă](docs/messenger-0.66.77-dark.png) · [Setări în tema deschisă](docs/messenger-0.66.77-light.png)

Capturile provin din interfața Flutter și conțin date fictive.

## Cum actualizezi

1. Deschide **Setări → Actualizări → Verifică acum**.
2. Apasă **Actualizează** sau **Instalează**. Dacă Android cere permisiunea de a instala aplicații din această sursă, acord-o aplicației Messenger și revino.
3. Confirmă instalarea în Android. În setări ar trebui să apară versiunea **0.66.77**.

## Confidențialitate și limite

- La prima pornire lasă aplicația să termine actualizarea bazei de date. Durata și spațiul temporar depind de mărimea istoricului. Pentru siguranță, păstrează o copie criptată recentă și codul de restaurare. Trecerea directă la o versiune anterioară cu baza deja migrată nu este compatibilă.
- Sunt eliminate datele vechi de trimitere prin operator, inclusiv preferințele, ciornele, arhiva MMS și copiile marcate ca expediate prin operator în conversații. Numerele scrise ca text în mesaje Messenger rămân. O copie de siguranță mai veche poate conține datele inițiale. Curățarea se reaplică la restaurarea unui profil vechi.
- Videoclipurile atașate își păstrează miniaturile locale. Activează **Setări → Securitate → Previzualizări video automate** dacă vrei să încarci automat miniaturi de la YouTube și TikTok. Deschiderea manuală a unui link poate transmite adresa ta IP furnizorului.
- SimpleX transmite mesajele și invitațiile. Pe internet, WebRTC direct și STUN pot dezvălui adresa ta IP interlocutorului și serviciului STUN. Pentru protecție față de interlocutor, în profilul contactului deschide **Apeluri WebRTC → Releu TURN opțional**, introdu datele unui furnizor, bifează **Folosește doar TURN**, testează și salvează. Preferă o adresă cu prefixul `turns:` pentru TLS.
- Aplicația nu include acces la un furnizor TURN. Releele și serviciile folosite pot vedea adresa sursă, orele și volumul traficului. Modul exclusiv TURN se aplică WebRTC prin internet. Conexiunile pe rețeaua locală folosesc în continuare adrese locale.

## Aspect

Interfața păstrează temele deschisă, închisă și AMOLED. Pentru chat se folosesc litere de 16 pixeli logici și rânduri de 22 la scara standard. Codurile rămân monospațiate. Fonturile se încarcă local. Pe dispozitive cu font de sistem personalizat, aspectul poate varia.
