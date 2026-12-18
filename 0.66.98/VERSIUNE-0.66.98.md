# Messenger 0.66.98 · Confidențialitate și securitate

Android 12 sau mai nou · ARM64 · Versiune de test · Cod 6698

[APK](https://raw.githubusercontent.com/lwxifer10000/Messenger-/downloads/0.66.98/Messenger-v0.66.98-arm64-v8a.apk) · [Verificări tehnice](https://github.com/lwxifer10000/Messenger-/blob/v0.66.98/AUDIT-0.66.98.md) · [Sume de control](https://raw.githubusercontent.com/lwxifer10000/Messenger-/downloads/0.66.98/SHA256SUMS-0.66.98.txt)

## Instalare peste 0.66.97

Înaintea instalării, păstrează o copie criptată a conversațiilor și codul de recuperare în locuri separate. În **Setări → Actualizări → Verifică acum** selectează actualizarea și confirmă instalarea în Android. Pachetul folosește același certificat. Păstrează aplicația instalată și datele ei.

**Pentru versiuni anterioare 0.66.77**, salvează separat ciornele și copiile SMS și MMS pe care dorești să le păstrezi din vechiul modul. Migrarea elimină definitiv aceste date private din Messenger. Mesajele din aplicația SMS a telefonului rămân intacte.

## Ce se schimbă

- **Fotografii și clipuri.** Galeria elimină locația și alte metadate din formatele compatibile. Dacă procesarea eșuează, trimiterea se oprește. Opțiunea Fișier permite trimiterea originalului după avertisment.
- **Notificări și vizibilitate.** Mesajele sunt mascate implicit. Profilul rămâne ascuns până când îl faci vizibil timp de 10 minute. Poți opri separat conexiunile locale.
- **Apeluri și linkuri.** Aplicația cere acordul înaintea primului apel direct prin internet și înainte de încărcarea clipurilor YouTube sau TikTok. Ascunderea IP-ului în apeluri necesită un releu TURN cu TLS configurat pentru fiecare contact.
- **Acces local.** Poți activa blocarea imediată. Restaurarea cere autentificarea telefonului. Diagnosticul maschează adresele, iar copiile sensibile din clipboard expiră când Android permite.

[Setări în tema închisă](https://github.com/lwxifer10000/Messenger-/blob/v0.66.98/docs/Messenger-0.66.98-RO-dark.png) · [Tema deschisă](https://github.com/lwxifer10000/Messenger-/blob/v0.66.98/docs/Messenger-0.66.98-RO-light.png)

Randări Flutter cu date de test. Setările sunt disponibile în română și engleză.

## Cum alegi nivelul de confidențialitate

| Control | Ce face |
|---|---|
| Profil → Arată profilul timp de 10 minute | Activarea temporară permite descoperirea. Ascunderea numelui lasă conexiunile locale active. |
| Oprește conexiunile locale | Oprește anunțurile și transporturile locale Bluetooth, Wi-Fi și LoRa din motorul mesh. Mesageria prin SimpleX poate folosi în continuare internetul. |
| Livrare locală doar directă | Limitează raza offline și evită trimiterea prin relee mesh intermediare. Dezactivează căutarea în mesh. |
| Ascunde IP-ul în apeluri | Mai întâi configurează în profilul contactului un server de încredere cu adresa turns:server:port, utilizator, parolă și opțiunea de folosire exclusivă a releului. În lipsa unei configurații compatibile sau a conexiunii cu releul, apelurile WebRTC și transferurile directe prin internet sunt oprite. |
| Arată fișierele recente | Implicit este oprit. Dacă ai oferit anterior acces complet la fotografii, poți revoca permisiunea în Android. |
| Confirmă videoclipurile externe | Activ implicit. Suspendă miniaturile automate și cere acord înainte de accesarea serviciului. |
| Blocare imediată | Opțiune disponibilă când blocarea aplicației este activă. Altfel, blocarea obișnuită păstrează perioada de grație de 30 de secunde. |

**Adresa IP.** La un apel direct, contactul poate afla IP-ul, iar serviciul STUN îl poate vedea la interogare. Opțiunea cu TURN este facultativă. Releul vede adresa ta și volumul traficului. Furnizorii de conținut pot vedea IP-ul și clipul accesat. Verificarea actualizărilor contactează GitHub.

**Fotografii și clipuri.** Eliminarea metadatelor se aplică la trimiterea prin Galerie. Datele deja primite sau vizibile în imagine, text, sunet și cadrele video rămân accesibile. Procesarea poate schimba rezoluția, formatul și dimensiunea. Un clip mare necesită spațiu local pentru copia temporară. Partajarea originalului ca fișier poate divulga locația.

**Cheia verde.** Indică starea sesiunii locale cu persoana respectivă, iar în grup reflectă sesiunile telefonului tău cu fiecare dintre ceilalți membri. Compară separat codul de verificare cu persoana. Indicatorul nu certifică relațiile dintre ceilalți membri sau apelurile.

**Copiere și restaurare.** Android poate amâna ștergerea clipboardului până la revenirea în aplicație. Alte aplicații care au citit deja textul pot păstra copii. Păstrează codul de 30 de cifre separat de fișierul de backup. După restaurare, lasă sesiunile să se refacă înainte să verifici din nou indicatorul verde.

## SHA-256

    941798aeeff0a03d785487fb9e86f2c8226cd1a1cf5503d026267793e71dd7b8  Messenger-v0.66.98-arm64-v8a.apk
