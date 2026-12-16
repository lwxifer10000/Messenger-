# Messenger 0.66.0 · Internet prin Wi-Fi și date mobile

[APK Android de test](https://raw.githubusercontent.com/lwxifer10000/Messenger-/downloads/0.66.0/Messenger-v0.66.0.apk) · [Sume SHA-256](https://raw.githubusercontent.com/lwxifer10000/Messenger-/downloads/0.66.0/SHA256SUMS-0.66.0.txt) · [Cod sursă](https://github.com/lwxifer10000/Messenger-/tree/v0.66.0)

Acum poți trimite mesaje text, răspunsuri și poziții punctuale unui contact aflat în afara razei Bluetooth, prin conexiunea la internet a telefonului. Opțiunea este oprită implicit pentru fiecare contact. Poți continua să folosești exclusiv legăturile locale și Meshtastic.

<img src="test/goldens/messenger-relays-dark.png" width="320" alt="Configurarea releelor în română pentru un contact de test, înainte de activare">

## Prima conversație prin internet

1. Instalați versiunea 0.66.0 pe ambele telefoane. Adăugați-vă reciproc în Messenger și verificați identitatea prin codul QR sau numărul de siguranță.
2. Deschideți conversația și apăsați pe numele contactului. În **Internet · Wi-Fi și date mobile**, alegeți **Configurează releele**.
3. Introduceți cel puțin o adresă identică pe ambele telefoane, inclusiv portul. Pentru o probă cu date fictive, **Completează cu releul de test** introduce `test.mosquitto.org:8886`. Această acțiune doar completează câmpul. [Serviciul public de test Mosquitto](https://test.mosquitto.org/) poate fi indisponibil și nu oferă garanții de confidențialitate pentru metadate.
4. Apăsați **Activează pentru acest contact** pe fiecare telefon. **Releu conectat** arată că serverul a răspuns. **Contact disponibil prin internet** apare după ce Messenger a primit și răspunsul criptat al celuilalt telefon.
5. Pentru probă, țineți ambele aplicații deschise, cu telefoanele în rețele diferite și în afara razei directe. Trimiteți un mesaj fără date personale. În conversația individuală apare **Livrat prin internet** după confirmarea salvării pe celălalt telefon.
6. Pentru a opri comunicarea prin internet cu acest contact, folosește **Dezactivează și uită releele**. Ștergerea contactului elimină și aceste setări. După restaurarea unei copii de siguranță trebuie să le configurezi din nou.

## Rute și mesaje în așteptare

- Când Messenger detectează o legătură directă locală, aceasta are prioritate. Android alege conexiunea IP disponibilă, inclusiv datele mobile. Un schimb de rețea poate întrerupe temporar conexiunea. Aplicația reîncearcă automat cu intervale progresive. Schimbarea fără întreruperi între rețele și alegerea unei anumite cartele SIM nu fac parte din această versiune.
- Poți alege două relee independente pentru fiecare contact. Aplicația se conectează la ambele. Dacă primul nu confirmă livrarea, încearcă a doua rută disponibilă. Mesajele din grupurile deja create folosesc rutele configurate cu fiecare membru. Un membru fără rută disponibilă rămâne în așteptare.
- Dacă unul dintre telefoane este offline, mesajul rămâne în [coada locală de trimitere](VERSIUNE-0.65.7.md) a expeditorului. Releul nu este o cutie poștală permanentă. Telefoanele trebuie să fie conectate în același timp pentru livrare. Închiderea forțată a aplicației sau restricțiile Android pot întârzia reluarea. O pauză manuală se păstrează.
- Retragerea unui mesaj poate circula și prin releu. Ea nu poate șterge copiile făcute de destinatar în afara aplicației.
- Apelurile, fișierele, fotografiile și mesajele vocale își păstrează rutele anterioare. Limita de [20 MiB pentru documente](VERSIUNE-0.65.9.md) se aplică legăturilor locale compatibile. Messenger nu conectează automat stația Meshtastic la internet și nu modifică setările MQTT ale stației.

## Alegerea unui releu și confidențialitatea

Nu există un server Messenger obligatoriu. Fiecare pereche își alege propriile relee, iar ruta prin internet depinde de disponibilitatea cel puțin unuia dintre ele. Se folosește MQTT 3.1.1 prin TLS, protocol diferit de SMP folosit de SimpleX. Releele oficiale SimpleX nu sunt compatibile cu această implementare.

Poți folosi un server FOSS [Eclipse Mosquitto](https://mosquitto.org/man/mosquitto-conf-5.html) accesibil ambelor telefoane. Clientul folosește MQTT direct peste TCP cu certificat TLS valid pentru gazdă, sesiune curată și QoS 0. Portul implicit este 8883. Sunt acceptate nume DNS și adrese IPv4. Nu sunt acceptate parolele, certificatele de client sau WebSocket. Pentru uz privat, limitează accesul la server printr-o rețea privată sau VPN și restricționează permisiunile la subiectele `msg1/+`. Evită expunerea unui server anonim fără restricții pe internet.

Fiecare mesaj folosește criptarea Signal existentă în aplicația Android. Aplicația protejează suplimentar pachetele releului, inclusiv confirmările și verificările prezenței, prin AES-GCM. Fiecare pereche are subiecte MQTT opace, diferite pentru fiecare sens și releu. Clientul nu cere păstrarea mesajelor pe releu. Operatorul poate totuși înregistra traficul criptat, adresele IP, subiectele, volumele, orele și corelațiile dintre conexiuni. Datele mobile pot genera costuri. Protocolul nou nu a trecut printr-un audit independent de securitate.

## Verificări și instalare

Testele Flutter acoperă indisponibilitatea primului releu, confirmarea pierdută, duplicatele, datele modificate, grupurile, pauza, repornirea și dezactivarea. Testul de integrare rulează cu două instanțe de test și Mosquitto 2.0.21 local, pe TLS, inclusiv refuzul unui certificat neacceptat. Se poate reproduce cu Flutter, OpenSSL și Mosquitto instalate, din rădăcina proiectului, prin `bash tool/test_internet_relay.sh`. Testele de transport folosesc o implementare Signal simulată. Testele JVM verifică separat derivarea pe ambele dispozitive și criptarea cu libsignal.

APK-ul Android are codul 6600 și aceeași cheie de test ca 0.65.9. Fă o copie de siguranță înainte de instalare. Codul Kotlin, Java și Flutter este recompilat. Pachetul păstrează resurse și biblioteci precompilate din Ripplo 0.64.0. [Detalii despre compilare](VERSIUNE-0.64.5.md). Compilarea integrală prin Gradle și proba pe două telefoane fizice cu operatori mobili rămân de verificat.
