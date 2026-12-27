# Mesagerie directă fără server

Versiunea de test 0.66.180. Ambele telefoane au nevoie de versiunea cu P2P direct.

## Conectarea prin internet

1. Schimbați codurile de contact și verificați identitatea pe ambele telefoane.
2. Deschide profilul contactului și caută **P2P direct**. Alege adresa pe care celălalt telefon o poate accesa. Messenger copiază invitația pentru acest contact.
3. Trimite codul printr-un canal privat. Pe celălalt telefon, deschide profilul expeditorului, lipește codul și apasă **Conectează direct**. Codul este valabil cinci minute, pentru o singură conexiune.
4. Menține telefoanele conectate. Poți pregăti încă o legătură pentru același contact. La închiderea aplicației de către Android, după pierderea sesiunii sau schimbarea adresei poate fi necesară o invitație nouă.

Interlocutorul poate vedea adresa ta IP. Cel puțin unul dintre telefoane trebuie să accepte conexiuni TCP de la celălalt. O adresă privată Wi-Fi funcționează de obicei doar în rețeaua locală. CGNAT, izolarea clienților, filtrele operatorului sau un firewall pot împiedica accesul.

## Trimiterea

Messenger încearcă întâi Wi-Fi, apoi datele mobile, Bluetooth și la final LoRa printr-o stație Meshtastic conectată. Pentru internet folosește sesiunile P2P active. Android decide ce interfețe sunt accesibile. Motorul nu pornește datele mobile, nu deschide porturi pe router și nu înlocuiește restricțiile locale pentru radio. Un mesaj fără o cale disponibilă rămâne în coada locală criptată.

LoRa acceptă numai mesaje compatibile care încap în limita radio de 3.600 de octeți după criptare și împachetare. Atașamentele obișnuite folosesc transferul pe fragmente și verificarea salvării. Apelurile și transferul documentelor mari prin flux separat nu beneficiază de conexiunea P2P TCP pentru mesaje.

## Compatibilitate

Selectorul celor trei profiluri de securitate a fost eliminat. La migrare se păstrează restricțiile de confidențialitate ale vechiului profil maxim. Rutele vechi nu sunt conectate la aplicația Android. Istoricul poate păstra denumirea unei rute folosite în trecut. Nu există o cutie poștală pe server pentru un destinatar offline.
