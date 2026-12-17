# Messenger 0.66.40 pentru Android · MQTT după SimpleX

[APK Android de test](https://raw.githubusercontent.com/lwxifer10000/Messenger-/downloads/0.66.40/Messenger-v0.66.40.apk) · [SHA-256](https://raw.githubusercontent.com/lwxifer10000/Messenger-/downloads/0.66.40/SHA256SUMS-0.66.40.txt) · [Surse Messenger](https://github.com/lwxifer10000/Messenger-/tree/v0.66.40) · [Surse SimpleX Chat 7.1.7](https://github.com/simplex-chat/simplex-chat/tree/v7.1.7)

## Activare pe ambele telefoane

Deschide **Setări → Rețea → Date mobile de rezervă** pe Android ARM64.

- La prima activare, lasă bifată opțiunea **MQTT după SimpleX** dacă dorești și conexiunile publice de rezervă. Verifică termenii operatorilor înainte de confirmare. Pentru prima asociere, ține telefoanele conectate local și la internet.
- Dacă aveai deja SimpleX activ, pornește **MQTT după SimpleX** o singură dată pe fiecare telefon. Asocierile SimpleX existente se păstrează. Dacă foloseai deja și MQTT, noua ordine se aplică imediat pentru rutele comune.
- Opțiunea pregătește MQTT pentru contactele confirmate care au SimpleX activ. Messenger păstrează adresele introduse manual. Dacă ai dezactivat explicit MQTT pentru un contact în această versiune, îl poți reactiva în conversație, din **numele contactului → Configurează releele → MQTT**.
- Oprirea opțiunii globale închide conexiunile adăugate automat pentru aceste contacte. Configurările salvate separat, inclusiv cele pentru apeluri, se gestionează din profilul contactului.

## Ordinea pentru texte

1. Messenger încearcă rutele locale disponibile prin Wi-Fi și Bluetooth, apoi Meshtastic/LoRa când textul încape și există un radio conectat. Modul exclusiv radio oprește rutele prin internet.
2. Aplicația încearcă rutele SimpleX asociate. Dacă un releu refuză textul sau nu îl preia în aproximativ cinci secunde, poate încerca următoarea rută pregătită. Așteaptă **SimpleX · 2 rute asociate** pentru a avea o alternativă SMP. Pragul se aplică fiecărei încercări și timpul total poate fi mai lung.
3. Când SimpleX este indisponibil sau rutele lui eșuează, Messenger încearcă automat MQTT dacă destinatarul este online printr-un releu comun. Alege după timpul de răspuns și confirmările primite. Nu trebuie să trimiți mesajul din nou.
4. Dacă nicio rută nu livrează, mesajul rămâne în coada locală pentru reîncercare. **Preluat de releu** înseamnă că SimpleX poate păstra temporar textul criptat în așteptarea destinatarului. Lipsa confirmării de la un telefon offline nu declanșează imediat o copie prin MQTT. **Livrat** necesită confirmare de la destinatar.

## Conexiunile de rezervă și confidențialitatea

Pentru a putea primi mesaje chiar când SimpleX cade doar la expeditor, Messenger menține conexiuni MQTT pregătite pe ambele telefoane. Acestea pot genera trafic de conectare, asociere și verificare a prezenței inclusiv când discutați local. În modul automat, Messenger se conectează prin TLS la Mosquitto, EMQX și HiveMQ. Operatorii acestor servicii publice de test văd adresele IP, orele și volumul traficului. Conținutul rămâne criptat. Pot exista costuri de date mobile și consum suplimentar de baterie. Serviciile publice nu garantează disponibilitatea sau păstrarea mesajelor.

## Apeluri audio și video

Această actualizare schimbă rutarea textelor. Apelurile prin internet au nevoie de un releu MQTT comun și de opțiunea **Apeluri prin internet** activată la ambele capete. Pentru apeluri recomandăm un releu privat cu TLS. Activarea rezervei pentru texte nu pornește apelurile.

SimpleX Chat folosește WebRTC pentru audio și video. Serverele SMP de mesaje nu transportă fluxul media. Vezi [documentația SimpleX despre STUN și TURN](https://github.com/simplex-chat/simplex-chat/blob/v7.1.7/docs/WEBRTC.md). Messenger nu include încă această integrare pentru apeluri.

## Verificări și limite

Au trecut 900 de teste Flutter și 191 de teste JVM. Analiza Dart nu a găsit probleme.

Am folosit două instanțe Messenger, criptarea Signal din proiect, motorul SimpleX pe Linux, două servere SMP locale și MQTT simulat. După oprirea primului server, mesajul a trecut prin al doilea. După oprirea ambelor, următorul text a trecut prin MQTT și a apărut o singură dată în conversația destinatarului.

Rămân de verificat instalarea și comunicarea pe două telefoane fizice, cu operatori mobili, radio Meshtastic și servere publice. Dacă Android oprește Messenger, redeschide aplicația pentru sincronizare. Nu sunt necesare servicii Google.

APK-ul folosește aceeași cheie de test ca 0.66.39 și aceleași permisiuni Android. Fă o copie de siguranță înainte de instalare. Codul Flutter a fost recompilat. Modulul Kotlin și Java a rămas neschimbat. Pachetul păstrează componente precompilate din Ripplo 0.64.0 și biblioteca ARM64 din SimpleX Chat 7.1.7, AGPLv3. Înainte de compilare, rulează `bash tool/simplex/android.sh` pentru a descărca și verifica biblioteca. Testele standard rulează cu `flutter test`.
