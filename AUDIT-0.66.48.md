# Verificări tehnice pentru Messenger 0.66.48

## Ce se schimbă în timpul unui apel

În 0.66.47, Messenger putea restabili WebRTC într-un apel activ prin SimpleX, iar alegerea MQTT după eșecul WebRTC necesita un apel nou. În 0.66.48, cele două telefoane pot conveni din momentul invitației să continue conversația prin MQTT dacă legătura WebRTC nu își revine.

**Condiții.** Ambele telefoane trebuie să accepte funcția în invitația și răspunsul criptate și să permită apeluri prin MQTT pentru acel contact. Indicatorul `mqttResume` lipsește dacă este configurat modul exclusiv TURN. Disponibilitatea rutei MQTT pentru apeluri și permisiunile contactului sunt verificate din nou la transfer. Dacă primul canal WebRTC nu a fost stabilit, se păstrează opțiunea de reîncercare manuală.

**Detectare.** După întrerupere, Messenger încearcă să restabilească WebRTC. Poate solicita transferul începând de la cinci secunde de la ultimul pachet audio valid când canalul este deconectat, sau opt secunde când acesta încă apare conectat. Verificarea este periodică. Timpii nu reprezintă o garanție de reconectare.

**Confirmare.** Comanda `switchMqtt` este criptată prin Signal și trimisă pe sesiunea MQTT autentificată. Se verifică identitatea contactului, identificatorul apelului activ și ora mesajului. Destinatarul validează cererea înainte de confirmare. Dacă se pierde confirmarea, un pachet audio MQTT valid, decriptat cu cheia apelului și având un număr de secvență nou, poate confirma transferul. Cererea se poate repeta după cel puțin patru secunde. Repetarea ei nu inițiază un apel nou.

**Continuitate.** Transferul închide canalul WebRTC și păstrează motorul audio, cheile, contoarele, starea microfonului și durata. Camera activă poate rămâne deschisă în pauză. La revenirea sunetului, transmisia video poate reîncepe cu o calitate redusă și se adaptează ulterior la rețea. Comenzile de transfer și cadrele media nu sunt păstrate în istoricul de chat. În timpul transferului, închiderea poate ajunge la interlocutor și prin MQTT dacă ruta SimpleX cade.

## Verificări

Cele șapte scenarii noi din `test/internet_calls_test.dart` acoperă trecerea audio-video, recuperarea WebRTC înaintea transferului, modul exclusiv TURN, un interlocutor care nu confirmă funcția, dezactivarea MQTT în apel, pierderea confirmării și închiderea înainte de confirmare când SimpleX nu mai livrează. Testele interfeței verifică mesajul de reconectare într-un apel audio și video la lățimea de 320 dp și accesibilitatea în Picture-in-Picture la 170 dp. Capturile din [ghid](VERSIUNE-0.66.48.md) sunt randări Flutter cu date simulate.

Am conectat local două instanțe Messenger cu Signal în procese JVM, două motoare SimpleX Chat 7.1.7 pe Linux, un server SMP, două capete WebRTC aiortc și Mosquitto 2.0.21 prin TLS. Am întrerupt WebRTC și am simulat eșecul renegocierii. Am verificat audio și video sintetice în ambele sensuri înainte și după transfer, menținerea microfonului oprit până la reactivare, o singură alertă, o singură pornire a fiecărei camere, păstrarea identificatorului și a orei de început, lipsa mesajelor în coada de expediere și închiderea la distanță.

## Limite

Proba folosește servere locale. Nu am măsurat latența unei rețele mobile reale sau calitatea audio-video pe dispozitive fizice. Camerele, microfoanele, evenimentele de rețea și restricția TURN au fost simulate. Disponibilitatea releelor publice, tranzițiile între operatori și rularea în fundal pe Android rămân de verificat. Operatorul MQTT poate observa metadatele conexiunilor. Datele mobile pot fi taxate.

## Pachetul Android

Au trecut toate cele 981 de teste Flutter și 209 teste JVM. Analiza Dart pentru lib, test și tool/simplex nu a raportat probleme. Cele 24 de resurse ale pictogramei au rămas identice.

Pachetul 0.66.48 are codul 6648 și același certificat de test ca 0.66.47. Nu s-au adăugat permisiuni. Am verificat prezența funcției noi în codul Flutter compilat pentru cele trei arhitecturi. Integrarea SimpleX pentru Android rămâne disponibilă pe ARM64.

Verificarea fișierelor DEX nu a identificat referințe la Google Play Services sau Firebase. La compilare, D8 a avertizat că biblioteca de referință Android nu conține unele superclase Java. Toate fișierele DEX rezultate sunt identice octet cu octet cu cele din 0.66.47. Pachetul păstrează resurse și biblioteci precompilate din Ripplo 0.64.0, SimpleX Chat 7.1.7 și WebRTC SDK 144.7559.15.

SHA-256 pentru APK

```text
eeb855304661c97fbe8606fb6217f048ec8a01fa3e2bd16ff2105931925a1fba
```
