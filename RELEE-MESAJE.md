# Livrare automată prin internet · 0.66.181 de test

Ambele telefoane trebuie să ruleze versiunea cu relee. Pentru contactele deja verificate reciproc, aplicația pornește semnalizarea la conectarea la internet. Pentru un contact nou, ambele persoane trebuie să accepte contactul și să verifice identitatea. Nu se introduc adrese, chei sau servere. Invitația TCP de la **P2P direct** rămâne opțională.

În profilul contactului, **Releu criptat** indică dacă celălalt telefon a răspuns la verificarea criptată. Dacă se poate livra prin Wi-Fi local sau prin conexiunea P2P deja stabilită, aplicația încearcă acea cale înaintea releului. La eșecul livrării mesajului text încearcă și al doilea releu disponibil, apoi rutele locale Bluetooth și Meshtastic compatibile. Modul exclusiv radio oprește conexiunile la relee.

## Ce se transmite

- Două conexiuni MQTT 3.1.1 prin WebSocket cu TLS, partajate între contacte, către broker.emqx.io și broker.hivemq.com. Fără conturi, parole sau FCM.
- Cele două telefoane derivă separat identificatorii de canal și cheile din asocierea existentă. Identificatorii sunt diferiți pe sens și furnizor. Semnalizarea folosește provocări aleatoare și pachete autentificate AES-GCM. Mesajele din interior rămân criptate prin Signal.
- Brokerii publici sunt pentru testare. Operatorii văd adrese IP, identificatori de canal pseudonimi stabili, orele și dimensiunea traficului. Observatorii pot corela activitatea. Releele nu oferă anonimat, livrare garantată sau garanții de ștergere. Folosește date de test.
- Aplicația nu cere stocare la broker. Folosește sesiuni curate, QoS 0 și mesaje fără retenție. Confirmarea vine de la dispozitivul destinatar după salvare. Un mesaj nelivrat rămâne în coada locală. Ambele aplicații trebuie să fie active simultan pentru a face schimb de mesaje. Android poate suspenda conexiunile în fundal.
- Pentru grupuri se folosește o legătură cu fiecare membru verificat. Nu se publică un canal comun cu membrii grupului. Transferurile pe fragmente folosesc verificarea existentă a stocării. Apelurile și transferul separat al documentelor mari nu folosesc aceste relee.

## Verificări reproductibile

Rulează `flutter test test/direct_delivery_test.dart test/mqtt_relay_test.dart` pentru verificarea semnalizării, erorilor, retransmiterilor și deduplicării cu un server de test local.

Pentru testul suplimentar cu un broker MQTT real, pornește un broker local cu WebSocket pe loopback și rulează `flutter test --dart-define=LOCAL_MQTT_PORT=18637 test/direct_delivery_test.dart --plain-name MQTT:` cu portul local corespunzător. Testul creează două instanțe cu identități sintetice. În acest test codec-ul Signal Android este înlocuit cu un codec de test.

Verifică pe două telefoane Android cu versiuni identice, date sintetice și rețele diferite. Cu Bluetooth oprit și fără invitație TCP, testează Wi-Fi către date mobile și invers. Verifică mesajele în ambele sensuri, o întrerupere, revenirea din Doze și absența duplicatelor. Verifică separat cazul unui contact neverificat, modul radio și schimbarea identității.

## Interpretarea confirmărilor

Pentru mesajele text, eticheta „Livrare confirmată prin EMQX” sau „Livrare confirmată prin HiveMQ” arată conexiunea prin care expeditorul a primit confirmarea autentificată a salvării. Aceasta poate diferi de ultima rută încercată. La grupuri, aplicația păstrează informația separat pentru fiecare destinatar. Confirmarea nu dovedește citirea și nu identifică tehnologia radio a telefonului.

Cu LOCAL_MQTT_PORT, testele rulează separat pentru fiecare configurație de releu. Conexiunile sunt redirecționate exclusiv către 127.0.0.1, iar al doilea furnizor este simulat ca inaccesibil. Numele furnizorilor din aceste teste reprezintă configurațiile aplicației. Nu constituie dovezi ale unor livrări prin serviciile publice. Schimbările Wi-Fi și date mobile sunt evenimente sintetice, fără modem fizic.
