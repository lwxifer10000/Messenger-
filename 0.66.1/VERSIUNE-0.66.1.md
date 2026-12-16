# Messenger 0.66.1 · Schimbarea conexiunii în timpul conversației

[APK Android de test](https://raw.githubusercontent.com/lwxifer10000/Messenger-/downloads/0.66.1/Messenger-v0.66.1.apk) · [Sume SHA-256](https://raw.githubusercontent.com/lwxifer10000/Messenger-/downloads/0.66.1/SHA256SUMS-0.66.1.txt) · [Surse](https://github.com/lwxifer10000/Messenger-/tree/v0.66.1)

Dacă pleci de acasă și pierzi Wi-Fi-ul, Messenger reconectează releele configurate când Android trece pe date mobile. Nu trebuie să copiezi sau să retrimiți manual textul în curs. Într-o conversație individuală, eticheta de sub mesaj arată conexiunea aleasă pentru trimiterea confirmată, atunci când aplicația o poate identifica. Eticheta descrie legătura de pe telefonul tău. Nu arată rețeaua destinatarului sau fiecare retransmisie din mesh.

<img src="test/goldens/messenger-handover-dark.png" width="320" alt="Conversație simulată cu etichete de livrare prin Wi-Fi, date mobile, LoRa și Bluetooth">

## Cum activezi comunicarea la distanță

1. Instalați Messenger pe ambele telefoane și verificați identitatea contactului. În conversație, apăsați pe numele contactului și alegeți **Configurează releele**.
2. Activați cel puțin un releu comun MQTT cu TLS. Puteți folosi un server propriu. Opțiunea rămâne oprită implicit pentru fiecare contact. Dacă ați configurat deja releele în 0.66.0, aplicația păstrează setările la actualizare.
3. Verificați că apare **Contact disponibil prin internet**. Cu ambele aplicații deschise, trimiteți un mesaj de probă. Pentru proba de internet, țineți telefoanele în afara razei legăturilor directe. Dezactivați Wi-Fi pe unul dintre telefoane și așteptați ca Android să treacă pe date mobile. După reconectare, verificați livrarea și că mesajul apare o singură dată la destinatar.

Android alege rețeaua implicită. Messenger nu activează datele mobile, nu alege cartela SIM și nu trimite automat SMS-uri. Se pot aplica tarife de date sau de roaming. Dacă folosești un VPN, aplicația poate vedea doar conexiunea VPN. Schimbarea durează cât stabilirea noii conexiuni și verificarea contactului. Aplicația nu cere permisiuni Android noi și nu citește numele rețelei Wi-Fi pentru această funcție.

## Ce se întâmplă cu mesajele

| Situație | Comportament |
| --- | --- |
| Contactul este în apropiere | Messenger preferă legătura directă. Dacă se pierde în timpul trimiterii, aplicația verifică dacă același contact este disponibil prin altă legătură locală sau prin releele configurate. |
| Se schimbă rețeaua implicită Android | Aplicația închide conexiunile vechi și verifică din nou contactele pe noua rețea. Textele, răspunsurile și pozițiile punctuale pot folosi internetul. În grup, ruta se alege separat pentru fiecare membru. |
| Nicio rută nu confirmă livrarea | Mesajul rămâne pe telefonul expeditorului în **Mesaje în așteptare**. Pauza manuală se păstrează. Pentru livrare prin releu, cele două telefoane trebuie să fie conectate în același timp. Restricțiile Android privind activitatea în fundal pot întârzia livrarea. |
| Revine stația Meshtastic | După o perioadă de așteptare de 3,5 secunde, aplicația poate reîncerca automat un singur text eligibil din coadă, către un contact confirmat și văzut prin LoRa în ultimele 30 de minute, dacă lipsește o rută directă sau prin internet. |
| Revine contactul prin Wi-Fi sau Bluetooth | Aplicația poate relua mesajele și transferurile locale compatibile. Ruta directă are prioritate chiar dacă o confirmare anterioară a sosit prin stația radio. |

## Limite

- Limita unui pachet Messenger prin LoRa este de 16 fragmente a câte 225 de octeți. În cei 3.600 de octeți intră atât antetul, cât și datele criptate. Viteza, raza și restricțiile radio depind de stație și de configurație. O stație conectată nu garantează prezența contactului.
- Comutarea nu mută apeluri active, fișiere sau clipuri pe releele MQTT. [Documentele de până la 20 MiB](VERSIUNE-0.65.9.md) folosesc rutele locale compatibile. Funcțiile foto dedicate rețelei mesh rămân separate de retrimiterea automată a textelor.
- Releele sunt opționale. Operatorul unui releu poate vedea adrese IP, ore și volume de trafic. Configurarea releelor Messenger nu modifică setările MQTT ale stației. Citește [ghidul de confidențialitate și configurare](VERSIUNE-0.66.0.md). Această versiune nu folosește infrastructura SimpleX sau servicii Google.

## Verificări și instalare

Testele simulează schimbările de rețea, pierderea confirmării, revenirea legăturii Bluetooth și reconectarea stației. Testul de integrare folosește două instanțe ale aplicației cu identități simulate și un server Mosquitto local cu TLS. Poate fi rulat cu `bash tool/test_internet_relay.sh`. Verificarea pe două telefoane Android cu date mobile reale și stații Meshtastic rămâne de făcut.

APK-ul Android are codul 6601 și folosește aceeași cheie de test ca versiunea 0.66.0. Fă o copie de siguranță înainte de instalare. Codul Kotlin, Java și Flutter al aplicației este recompilat. Pachetul păstrează resurse și biblioteci precompilate din Ripplo 0.64.0. Compilarea integrală prin Gradle rămâne de verificat. Vezi [detaliile metodei de compilare](VERSIUNE-0.64.5.md).
