# Verificări tehnice pentru Messenger 0.66.47

## Trecerea unui apel local la WebRTC

În 0.66.46, restabilirea conexiunii WebRTC necesita un apel pornit prin SimpleX. În 0.66.47, Messenger poate deschide canalul WebRTC și pentru un apel deja activ pe LAN, Wi-Fi Direct sau Wi-Fi Aware. [Ghid de configurare și probă](VERSIUNE-0.66.47.md)

- **Acordul ambelor persoane.** Setarea se păstrează pentru fiecare contact în stocarea criptată. Lipsa ei dintr-o configurație veche înseamnă dezactivare. Invitația locală și acceptarea trebuie să includă ambele indicatorul `wifiRtc`. Dacă lipsește la inițiere, activarea ulterioară nu autorizează transferul acelui apel. Asocierea pentru mesaje nu autorizează singură WebRTC.
- **Detectarea întreruperii.** Dacă legătura locală dispare și MQTT nu este pregătit pentru apeluri, Messenger așteaptă cel puțin două secunde de la ultimul pachet audio valid înainte de a iniția conectarea. Dacă Android păstrează o rută locală aparent validă, dar folosește deja date mobile, pragul este de patru secunde. Decizia se ia periodic. Celălalt telefon poate iniția negocierea chiar dacă ruta sa locală pare încă activă.
- **Reluarea.** Mesajele de control trec prin SimpleX și sunt procesate după decriptarea Signal și verificarea identității. Se verifică identificatorul apelului activ, rolul participantului și numărul încercării. Destinatarul inițial creează oferta WebRTC. Datele audio și video trec pe canalul nou după deschidere. Se păstrează cheia media, contoarele, ora începerii, setările microfonului și restricția TURN.
- **Camera.** Dacă dispare ruta între două cadre, aplicația poate suspenda transmisia înainte de următoarea verificare periodică. O cameră pornită poate rămâne activă în pauză. Închiderea apelului eliberează conexiunea, iar o cerere întârziată nu poate porni un apel nou.

## Ce am verificat

Cele opt scenarii din `test/internet_calls_test.dart` acoperă trecerea audio-video, o rută locală rămasă în lista ambelor telefoane, revenirea rapidă a Wi-Fi, închiderea înainte de negociere, dezactivarea de către fiecare participant, retragerea acordului și revenirea după o perioadă offline cu microfonul oprit și TURN obligatoriu. În interfață, am verificat comutatorul pe un ecran de 320 dp în ambele teme și respingerea unei configurații TURN invalide. Capturile din ghid provin din randări Flutter cu date simulate.

În proba locală de integrare, două instanțe Messenger au folosit Signal în procese JVM, două motoare SimpleX Chat 7.1.7 pe Linux, un server SMP pe 127.0.0.1 și două capete WebRTC aiortc. Am simulat rețeaua locală, pierderea vecinilor și activarea datelor mobile pe un singur telefon. Am verificat audio în ambele sensuri înainte și după transfer, cadre video în ambele sensuri pe WebRTC, continuitatea identificatorului și a duratei, o singură pornire a camerei apelantului, absența unei noi alerte și închiderea la distanță. Nu s-au deschis conexiuni MQTT în această probă.

## Limite

Vocea și cadrele au fost sintetice. Testul nu măsoară latența pe rețeaua unui operator și nu confirmă calitatea microfonului sau a camerei pe Android. Dispozitivele fizice, releele publice SimpleX, un server TURN extern, Wi-Fi Direct, Wi-Fi Aware și restricțiile Android în fundal rămân de verificat pe teren. Modul exclusiv TURN a fost testat prin simulare. Disponibilitatea unei rute WebRTC utilizabile condiționează revenirea apelului.

## Pachetul Android

Au trecut toate cele 974 de teste Flutter și 209 teste JVM. Analiza Dart pentru lib, test și tool/simplex nu a raportat probleme.

APK-ul 0.66.47 are codul 6647 și același certificat de test ca 0.66.46. Manifestul nu adaugă permisiuni. Cele 24 de resurse ale pictogramei au rămas identice. Am verificat prezența funcției noi în codul Flutter compilat pentru cele trei arhitecturi. Integrarea SimpleX pentru Android rămâne disponibilă pe ARM64.

Verificarea fișierelor DEX nu a identificat referințe la Google Play Services sau Firebase. La compilare, D8 a avertizat că biblioteca de referință Android nu conține unele superclase Java. Toate fișierele DEX rezultate sunt identice octet cu octet cu cele din 0.66.46. Pachetul păstrează resurse și biblioteci precompilate din Ripplo 0.64.0, SimpleX Chat 7.1.7 și WebRTC SDK 144.7559.15.

SHA-256 pentru APK

```text
8fea52f619265c6d8452bce8da45efdfccdafbd59736d32c92cb879272299380
```
