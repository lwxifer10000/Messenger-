# Messenger 0.66.39 pentru Android · Relee automate

[APK Android de test](https://raw.githubusercontent.com/lwxifer10000/Messenger-/downloads/0.66.39/Messenger-v0.66.39.apk) · [SHA-256](https://raw.githubusercontent.com/lwxifer10000/Messenger-/downloads/0.66.39/SHA256SUMS-0.66.39.txt) · [Surse Messenger](https://github.com/lwxifer10000/Messenger-/tree/v0.66.39) · [Surse SimpleX Chat 7.1.7](https://github.com/simplex-chat/simplex-chat/tree/v7.1.7)

## Cum activezi releele

1. Fă o copie de siguranță și actualizează Messenger pe ambele telefoane. Deschide conversația, apasă pe numele contactului și alege **Configurează releele**.
2. Deschide **MQTT → Releu automat** pe ambele telefoane. Apasă **Activează MQTT** sau **Salvează**. Vei vedea **Releu preferat** când Messenger găsește contactul online printr-un releu. Modul automat înlocuiește lista manuală pentru acest contact. Dacă foloseai apeluri prin internet, verifică din nou comutatorul lor după schimbarea listei.
3. Pentru SimpleX, pe Android ARM64, păstrează activată opțiunea **Relee SimpleX**. Asocierile valide din 0.66.38 se păstrează. La prima asociere, activați opțiunea pe ambele telefoane când puteți comunica local și aveți internet. Citiți termenii operatorilor înainte de acceptare. Opțiunea generală este în **Setări → Rețea → Date mobile de rezervă**.
4. Așteaptă **SimpleX · 2 rute asociate** înainte să testezi căderea unui server. Messenger pregătește a doua rută prin prima, inclusiv de la distanță. Numărul arată asocierile, fără să garanteze că serverele sunt online. Dacă singura rută cade înaintea pregătirii celei de rezervă, mesajul poate rămâne în așteptare.

<p>
<img src="https://raw.githubusercontent.com/lwxifer10000/Messenger-/v0.66.39/docs/relay-settings-0.66.39.png" width="300" alt="Activarea releelor SimpleX și MQTT">
<img src="https://raw.githubusercontent.com/lwxifer10000/Messenger-/v0.66.39/docs/relays-0.66.39.png" width="300" alt="Releul preferat în profilul contactului">
</p>

Capturile folosesc date simulate. Releul preferat poate fi diferit pentru fiecare contact și rețea.

## Pot comunica două telefoane cu opțiuni diferite?

| Configurație | Texte prin internet | Apeluri audio și video prin internet |
|---|---|---|
| Unul doar MQTT, celălalt doar SimpleX | Nu | Nu |
| Ambele au o rută SimpleX asociată între ele | Da | SimpleX nu transportă apeluri |
| Ambele au un releu MQTT comun și sunt online | Da | Da, cu opțiunea activată pe ambele |
| Ambele au MQTT și SimpleX, cu rute comune | Da, cu rezervă pentru texte | Prin MQTT, cu opțiunea activată pe ambele |

Contează ruta disponibilă pe ambele telefoane. Ele pot afișa relee preferate diferite și totuși să comunice printr-unul comun. Messenger nu transferă mesaje între servere MQTT și SimpleX. Pentru apeluri stabile recomandăm același releu MQTT privat cu TLS și activarea opțiunii **Apeluri prin internet** pe ambele telefoane.

## Cum alege Messenger ruta pentru texte

Messenger încearcă întâi Wi-Fi local, Bluetooth și Meshtastic când sunt disponibile și textul încape. Confirmarea radio poate dura până la un minut. Android alege conexiunea la internet, inclusiv 4G sau 5G. Modul exclusiv radio oprește rutele prin internet.

- **MQTT automat** se conectează prin TLS la [Mosquitto](https://test.mosquitto.org/) pe portul 8886, [EMQX](https://www.emqx.com/en/mqtt/public-mqtt5-broker) și [HiveMQ](https://broker.hivemq.com/) pe 8883. Aplicația compară rutele pe care a identificat contactul prin autentificare. Folosește timpii de răspuns și confirmările recente. Dacă o conexiune cade sau confirmarea întârzie peste trei secunde când există alternative, încearcă următoarea rută. Scade temporar prioritatea rutelor care au eșuat.
- **SimpleX** preia textul dacă destinatarul lipsește de pe MQTT automat sau încercările MQTT eșuează. Poate funcționa și separat. În configurația implicită, Messenger poate crea rute prin toate cele 14 servere SMP de stocare eligibile din SimpleX Chat 7.1.7. Aplicația urmărește să mențină două rute pentru contact, pe servere diferite. Alege între rutele asociate pe baza confirmărilor. Trimite un singur exemplar la început. La o eroare sau dacă releul întârzie să preia textul circa cinci secunde, poate reîncerca pe ruta de rezervă. Destinatarul recunoaște mesajele repetate după identificator.
- **Dacă destinatarul e offline**, SMP poate păstra temporar textul criptat. „Preluat de releu” înseamnă că serverul a acceptat mesajul. „Livrat” prin SimpleX apare după confirmarea salvării de către Messenger pe telefonul destinatarului. Dacă expeditorul e offline, mesajul așteaptă în coada locală. Redeschide aplicația pentru sincronizare dacă Android a închis procesul.

Messenger reconectează releele la schimbarea rețelei. În prim-plan, verifică evenimentele SimpleX la 180 ms, față de două secunde anterior. În fundal păstrează intervalul de două secunde cât timp rulează.

## Limite și confidențialitate

Serviciile MQTT publice sunt pentru teste și pot deveni indisponibile. Modul automat este opțional și deschide conexiuni la toate trei. Poți păstra configurarea manuală pentru un releu privat. Operatorii pot vedea adresa IP, momentele conectării și volumul traficului. Conținutul rămâne criptat. Sincronizarea poate consuma date și baterie. Păstrarea pe servere este limitată. Aplicația nu garantează livrarea dacă datele expiră sau sunt pierdute.

SimpleX transportă aici texte. Fișierele, fotografiile și apelurile își păstrează rutele anterioare. Apelurile prin internet au activare separată. Nu ai nevoie de altă aplicație sau de servicii Google.

## Verificări

Au trecut 893 de teste Flutter și 191 de teste JVM. Analiza Dart nu a găsit probleme.

- Am folosit două instanțe Messenger, biblioteca nativă SimpleX pe Linux și două servere SMP locale. După oprirea primului server, textul trimis a apărut o singură dată la destinatar și a primit confirmarea.
- Într-o probă separată cu un server local și câte cinci texte, timpul median până la afișare a scăzut de la 1,93 s la 0,12 s prin reducerea intervalului de verificare. Rezultatul descrie doar această probă.
- Am simulat trei relee MQTT, pierderea confirmărilor pe primele două și alegerea celui de-al treilea la mesajul următor. Testele pe telefoane fizice, cu operatori mobili și cu releele publice rămân de făcut.

APK-ul folosește aceeași cheie de test ca 0.66.38 și aceleași permisiuni Android. Codul Flutter a fost recompilat. Modulul Kotlin și Java a rămas neschimbat. Pachetul păstrează componente precompilate din Ripplo 0.64.0 și biblioteca ARM64 din SimpleX Chat 7.1.7, AGPLv3. Înainte de compilare, rulează `bash tool/simplex/android.sh` pentru a descărca și verifica biblioteca. Testele standard rulează cu `flutter test`.
