# Messenger 0.66.33 · Apeluri audio și video prin internet mobil

[APK Android de test](https://raw.githubusercontent.com/lwxifer10000/Messenger-/downloads/0.66.33/Messenger-v0.66.33.apk) · [Sume SHA-256](https://raw.githubusercontent.com/lwxifer10000/Messenger-/downloads/0.66.33/SHA256SUMS-0.66.33.txt) · [Cod sursă](https://github.com/lwxifer10000/Messenger-/tree/v0.66.33)

Poți apela un contact care se află în altă rețea, inclusiv atunci când unul sau ambele telefoane folosesc date mobile. Pentru apelurile individuale, ambele persoane trebuie să aleagă un releu comun și să activeze separat apelurile prin internet. Setările anterioare pentru mesaje rămân valabile, cu apelurile prin internet oprite.

## Primul apel pe date mobile

1. Instalați 0.66.33 pe ambele telefoane. Verificați identitatea contactului prin codul QR sau numărul de siguranță. Lăsați ambele aplicații deschise în prim-plan.
2. În conversație, apăsați pe numele contactului și apoi pe **Configurează releele**. Dacă aveți deja un releu comun pentru mesaje, treceți la pasul următor. Altfel, completați aceeași adresă și același port pe ambele telefoane și apăsați **Activează pentru acest contact**.
3. Porniți **Apeluri prin internet** pe fiecare telefon. Așteptați **Apeluri prin internet disponibile**. Dacă apare **Se așteaptă celălalt telefon**, verificați conexiunile, ora telefoanelor, adresa, portul și comutatorul de pe celălalt dispozitiv. Modul **Doar LoRa** oprește traficul prin relee.
4. Pentru a testa datele mobile, opriți Wi-Fi pe unul dintre telefoane și așteptați reconectarea. Apăsați butonul de apel din conversație. După răspuns, fiecare persoană poate porni propria cameră. Verificați dacă pe telefonul cu Wi-Fi oprit apare **date mobile**. Dacă Android semnalează alt tip de conexiune, cum ar fi un VPN, poate apărea **Internet**.

<p>
<img src="https://raw.githubusercontent.com/lwxifer10000/Messenger-/v0.66.33/docs/internet-0.66.33.png" width="260" alt="Activarea apelurilor prin internet pentru un contact">
<img src="https://raw.githubusercontent.com/lwxifer10000/Messenger-/v0.66.33/docs/mobile-0.66.33.png" width="260" alt="Apel prin date mobile cu modul Economic activ">
</p>

Capturile folosesc date simulate. Adresa relay.example.org din imagine este fictivă.

## Calitate și schimbarea rețelei

| Conexiune | Imagine trimisă |
| --- | --- |
| Internet prin releu, Economic | Până la 320 × 240, 5 cadre/s |
| Internet prin releu, Automat | Până la 640 × 480, 10 cadre/s |
| Wi-Fi local, Automat | Până la 720p, 15 cadre/s |
| Bluetooth | Doar voce |
| Meshtastic / LoRa | Fără apeluri |

La trecerea pe releu sau pe date mobile, Messenger selectează **Economic**. Apasă butonul de calitate din dreapta sus pentru **Automat**. Schimbarea afectează imaginea trimisă de tine. Rezoluția și frecvența efective depind de cameră, formatul imaginii, telefon și rețea. Datele mobile pot genera costuri.

Messenger preferă Wi-Fi local, apoi internetul activat de ambele persoane, apoi Bluetooth. Dacă Wi-Fi cade, aplicația încearcă să continue apelul printr-o rută disponibilă. După ce a primit sunet, închide apelul dacă nu mai primește audio timp de 15 secunde. Dacă se oprește camera, o poți reporni manual după stabilizarea conexiunii. Pot apărea pauze. Primirea apelurilor în fundal sau cu ecranul blocat nu este garantată.

## Releu și confidențialitate

Nu există un server Messenger obligatoriu sau un releu privat inclus. Puteți folosi propriul server [Eclipse Mosquitto](https://mosquitto.org/) accesibil ambelor telefoane. Este necesar MQTT 3.1.1 prin TCP cu TLS și certificat recunoscut de telefoane. Introduceți numele gazdei și portul TLS (implicit 8883), fără URL, utilizator sau parolă. Puteți adăuga și un al doilea releu comun. Schimbarea listei dezactivează apelurile prin internet pentru acel contact până la reactivare.

Restricționați accesul la releul propriu, de exemplu prin VPN. Clientul folosește acces MQTT fără parolă. Evitați expunerea unui server anonim deschis pe internet. Releul public de demonstrație pentru mesaje nu este recomandat pentru apeluri. Releele SimpleX folosesc un protocol diferit. Vezi [detaliile de configurare](https://github.com/lwxifer10000/Messenger-/blob/v0.66.33/VERSIUNE-0.66.0.md).

Semnalizarea folosește identitatea Signal a contactului. Fluxurile audio și video sunt criptate între telefoane cu AES-GCM. Messenger exclude pachetele apelului din coada de mesaje offline și nu solicită păstrarea lor pe server. Operatorul releului poate vedea adresele IP, orele și volumul traficului și poate înregistra pachetele criptate. Implementarea nu a fost auditată independent.

## Verificări

Au trecut 856 de teste Flutter și 183 de teste JVM. Analiza Dart nu a găsit probleme.

Am testat două instanțe Messenger cu un releu Mosquitto local prin TLS, audio simulat, cadre JPEG de test și o implementare Signal simulată. Am verificat transmiterea în ambele sensuri și reconectarea. Testele acoperă și acordul ambelor persoane, refuzul apelului, pachetele modificate sau repetate, releul de rezervă și schimbarea simulată a rețelei. Pentru a reproduce testele de transport, folosește Flutter, OpenSSL și Mosquitto și rulează `bash tool/test_internet_relay.sh` după instalarea dependențelor.

Rămân de verificat pe două telefoane fizice apelurile prin operatori mobili, sincronizarea imaginii cu vocea, întârzierea, stabilitatea la schimbarea rețelei și consumul de baterie și de date.

## Instalare

APK-ul Android are codul 6633 și aceeași cheie de test ca 0.66.32. Fă o copie de siguranță înainte de actualizare. Dezinstalarea șterge datele locale.

Actualizarea nu adaugă permisiuni sau servicii Google. Codul Kotlin, Java și Flutter este recompilat. Pachetul păstrează resurse și biblioteci precompilate din Ripplo 0.64.0. Compilarea integrală prin Gradle rămâne de verificat. Vezi [metoda de compilare](https://github.com/lwxifer10000/Messenger-/blob/v0.66.33/VERSIUNE-0.64.5.md).
