# Messenger 0.66.64 pentru Android 12+ ARM64

[APK de test](https://raw.githubusercontent.com/lwxifer10000/Messenger-/downloads/0.66.64/Messenger-v0.66.64-arm64-v8a.apk) · [SHA-256](https://raw.githubusercontent.com/lwxifer10000/Messenger-/downloads/0.66.64/SHA256SUMS-0.66.64.txt) · [Verificări tehnice](AUDIT-0.66.64.md)

Salvează o copie criptată a conversațiilor și actualizează **ambele telefoane** peste 0.66.63. Pachetul păstrează cheia de test și asocierile SimpleX.

## Pe același Wi-Fi

Începe apelul audio și atinge camera când vrei să pornești video. Android poate solicita permisiunea camerei. Dacă negocierea video se întrerupe, poți apăsa din nou camera în același apel. Cealaltă persoană decide separat când își activează camera. Profilul rămâne HD 720p la maximum 30 FPS. Apelurile locale nu folosesc STUN sau TURN.

## Pe date mobile sau între rețele diferite

Verifică **Relee SimpleX** și **Apeluri WebRTC** în profilul contactului, pe ambele dispozitive. Pentru încercarea directă lasă activ **STUN public · Cloudflare**. În urma acceptării, telefoanele actualizate pot relua o dată negocierea ICE fără să sune din nou.

Dacă telefonul sună, invitația a ajuns prin SimpleX. Pentru audio și video, WebRTC trebuie să găsească o rută. Pe unele rețele mobile, adresele partajate și filtrarea traficului pot împiedica legătura directă. STUN singur nu poate retransmite apelul.

## Configurarea unui releu extern

1. Obține date de acces pentru client de la un furnizor TURN. De exemplu, [ExpressTURN](https://www.expressturn.com/) prezintă un plan gratuit cu UDP și TCP pe portul 3478, cu înregistrare. Disponibilitatea, porturile și limitele depind de furnizor. Nu este necesar un server propriu.
2. Deschide profilul contactului, alege **Apeluri WebRTC** și activează **Releu TURN opțional**.
3. Introdu adresa comunicată de furnizor. Pentru TURN prin TLS folosește formatul `turns:relay.example.org:5349`. O adresă simplă de tip `relay.example.org:5349` păstrează TLS. Pentru un furnizor care oferă UDP și TCP pe portul 3478 folosește formatul `turn:relay.example.org:3478`. Înlocuiește domeniul și portul din exemple cu cele primite.
4. Introdu utilizatorul și parola TURN. Apasă **Testează releul TURN**. Confirmarea indică obținerea unei adrese de la releu, fără să apeleze contactul și fără să pornească microfonul sau camera.
5. Salvează și repetă verificarea pe celălalt telefon cu datele autorizate pentru acel dispozitiv. Lasă **Folosește doar TURN** dezactivat pentru selecție automată între conexiunea directă și releu. Dacă alegi modul exclusiv, eșecul releului oprește conectarea prin internet.

Folosește TLS dacă furnizorul îl oferă. Cu prefixul `turn:`, legătura de control cu releul folosește UDP sau TCP fără TLS. Vocea și imaginea rămân criptate prin DTLS-SRTP. Furnizorul poate vedea IP-ul și volumul traficului. STUN dezvăluie IP-ul public serviciului de descoperire, iar conexiunea directă îl poate dezvălui interlocutorului.

Datele de acces se păstrează în baza de date criptată. Nu introduce chei de administrare și nu trimite parole în conversații sau capturi de ecran. APK-ul nu conține un cont TURN. Testul de alocare nu garantează stabilirea sau calitatea unui apel între două dispozitive.
