# Apeluri de grup prin internet

Stare experimentală. Această etapă extinde [apelurile locale](ULTRA_GROUP_CALLS.md) pe aceeași bază de cod Android, fără modificarea bazei de date sau a versiunii instalate.

## Utilizare

1. Într-un grup obișnuit, alege apelul audio sau video și selectează Internet. Fiecare pereche are nevoie de contacte Messenger acceptate, asociere SimpleX funcțională și apeluri WebRTC permise. Toți trebuie să folosească implementarea nouă. Nu există detectare sigură a capabilităților unei versiuni vechi.
2. Selectează doi sau trei invitați. Intrarea implică activarea microfonului. Camera invitaților rămâne oprită până la o acțiune explicită. Conexiunile directe pot dezvălui adresa IP participanților. Configurarea TURN exclusiv necesită un server compatibil pe fiecare legătură.
3. Într-un apel stabil cu trei persoane, inițiatorul poate selecta **Adaugă participant**. Ceilalți doi aprobă sau refuză persoana propusă înainte de invitație. Fereastra de aprobare este de 30 s. Dacă propunerea este respinsă, apelul inițial continuă și inițiatorul poate încerca din nou. Invitatul trebuie să accepte separat. Nu se transmite istoricul media. Funcția este disponibilă și în apelul local.
4. Adăugarea și înregistrarea se exclud reciproc. După intrarea celei de-a patra persoane, o înregistrare nouă necesită acordul tuturor celor patru. Refacerea unei conexiuni oprește înregistrarea când clientul detectează întreruperea. Un acord precedent nu repornește înregistrarea.
5. În timpul apelului folosește butonul Picture-in-Picture pentru fereastra Android. Afișează participanții la distanță, cu comenzi pentru microfon și închidere. Întoarcerea la ecranul normal păstrează apelul. Închiderea ferestrei încheie participarea. Nu se intră în PiP în timpul unei cereri sau înregistrări. În PiP, cererile de admitere și de înregistrare sunt refuzate automat. Simpla trecere în fundal în afara PiP nu menține apelul de grup.

## Traseu și recuperare

- SimpleX transportă mesajele Signal gcNet1. Messenger verifică identitatea și asocierea contactului în messenger_internet.dart înainte de predarea controlului către GroupCalls. SDP este validat și asociat apelului, grupului, listei și reviziei perechii. Semnalizarea de grup nu folosește sesiunea unică a apelului individual.
- Pentru patru participanți sunt șase perechi WebRTC și maximum trei conexiuni pe telefon. RtcBridge separă aceste sesiuni de probe, apeluri individuale și transferuri. Media criptată circulă prin canale de date WebRTC neordonate fără retransmisii, cu Opus și JPEG de rezoluție mică. Nu există server de conferință. Traficul crește cu fiecare membru.
- Ordinea inițială stabilește o singură parte care generează oferta pentru fiecare pereche. Un canal închis sau inactiv în ciuda stării deschise declanșează o nouă negociere pentru acea pereche. Clientul ignoră răspunsurile expirate și callbackurile legăturilor înlocuite. Păstrează sesiunea aplicației, cheile, contoarele, microfonul și starea camerei. Nu există comutare automată între un apel exclusiv local și unul prin internet.
- Verificările periodice sunt la 2 s. Un canal deschis de cel puțin 9 s fără cadre valide de cel puțin 8 s este suspect. Reîncercările eșuate au întârzieri progresive până la 10 s, cu fereastră separată pentru negocierea în curs. Valorile sunt praguri de implementare. Durata reală depinde de SMP, ICE și rețea. După aproximativ 65 s fără cadre valide de la un participant conectat prin internet, sesiunea poate fi închisă. Stabilirea inițială are o limită de 40 s.
- Limita rămâne patru locuri. Implementarea poate extinde lista de la trei la patru. Nu reciclează automat un loc după extindere, plecare sau eliminare. Pentru schimbări ulterioare de componență ori reintrare după închidere este necesar un apel nou. Rețeaua poate întârzia actualizarea listei. Nu există suport pentru apeluri de grup mari, SFU, PiP automat la apăsarea Home sau trezire după terminarea procesului.

## Verificări reproductibile

Cu Flutter 3.50.1, executați în proiect

```sh
flutter pub get --enforce-lockfile
flutter analyze --no-pub
TZ=Europe/Warsaw flutter test --no-pub test/group_calls_test.dart test/group_internet_test.dart test/views/group_call_test.dart test/i18n_test.dart
```

Testarea suplimentară de laborator folosește un SMP de test pe 127.0.0.1, biblioteca nativă Linux SimpleX și dependențele ei din LD_LIBRARY_PATH, libopus.so.0, Node și @roamhq/wrtc 0.10.0 instalat separat pentru laborator. Configurați TEST_SMP_FILE cu calea fișierului care conține adresa privată de test și TEST_SIMPLEX_LIB cu calea bibliotecii. Configurați NODE_PATH spre directorul node_modules al laboratorului. Nu furnizați date de producție. Nu activați variabilele XFTP ale altor teste.

```sh
TEST_GROUP_SMP=1 TEST_GROUP_WEBRTC=1 flutter test --no-pub -r expanded test/group_internet_test.dart
```

- Testul standard folosește cutii poștale și legături simulate. În modul de laborator sunt pornite patru instanțe Core în același proces Flutter, cu baze temporare și motoare SimpleX native. După asociere se dezactivează transportul local simulat. Un proces Node local creează perechi WebRTC reale cu canal de date negociat, id 0, neordonat, fără retransmisii și fără servere ICE externe. Procesul acceptă numai descrieri SDP produse de el. Acest adaptor este exclusiv pentru teste și nu este necesar pe telefon.
- Cele două scenarii, audio și video, verifică refuzul înainte de trimiterea invitației, aprobarea ulterioară și conectarea a patru persoane. Laboratorul cere cel puțin 12 descrieri SDP distincte. Un semnal Opus sintetic de la al patrulea participant este comparat și decodat la ceilalți trei. Se verifică imaginea JPEG la destinație, oprirea camerei, pierderea unei conexiuni, continuitatea pe altă pereche, recuperarea audio și păstrarea stării microfonului. În scenariul video se simulează suplimentar un canal deschis care nu mai livrează date. Întreruperile și schimbarea rețelei Android sunt injectate de test.
- Testul de canal Flutter verifică izolarea a trei identificatori și transmiterea opțiunii TURN exclusiv. Testele widget verifică intrarea în PiP, refuzul unei comenzi cu identificator vechi, microfonul și revenirea. Metodele Android sunt simulate aici.
- Aceste probe nu validează implementarea Signal nativă Android, camerele, difuzoarele, PiP în sistem, traversarea NAT, un TURN real, transferul între operatori ori calitatea în timp real. Captura video este în continuare JPEG cu frecvență redusă. Consultați [HW15–HW17](ULTRA_DEVICE_MATRIX.md) înainte de distribuire.

## Rezultate

- [GitHub Actions pentru 9c5e170](https://github.com/lwxifer10000/Messenger-/actions/runs/51039104007) a trecut cu analiza fără probleme, 1.282 de teste Flutter, 23 de teste de stres și 9 teste Python. [Compilarea Android ARM64](https://github.com/lwxifer10000/Messenger-/actions/runs/51039103920) și testele JVM au trecut. APK-ul de verificare are 87,4 MB, fără semnare de distribuție.
- Pe aceeași sursă de producție au trecut 71 de teste locale de regresie. Adaptorul suplimentar ccda7a1 a fost verificat local prin analiză, 21 de teste standard și trei rulări de laborator cu SimpleX, WebRTC și Opus native. Fiecare rulare a inclus ambele scenarii media și testul simulat al canalului Flutter. Suitele se suprapun.
- Nu au fost testate telefoane fizice sau emulatoare. Nu s-a emis o actualizare semnată.
